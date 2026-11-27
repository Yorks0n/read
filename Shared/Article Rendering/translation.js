//
//  translation.js
//  Rillink
//
//  Injected in WKContentWorld.defaultClient so Reader Page Translation works
//  even when article content JavaScript is disabled.
//  Features:
//  - Leaf block extraction (RSS, Newsletters, Digest cards) skipping code/media
//  - IntersectionObserver viewport-priority reporting
//  - Zero-CLS same-frame scroll anchoring for progressive injection & mode switches
//  - Allowlisted safe inline markup reconstruction (zero innerHTML on translated text)
//

(function () {
	"use strict";

	if (window.RillinkTranslation) {
		return;
	}

	const SKIP_TAGS = new Set([
		"PRE", "CODE", "KBD", "SAMP", "SCRIPT", "STYLE", "NOSCRIPT",
		"SVG", "MATH", "IFRAME", "VIDEO", "AUDIO", "CANVAS", "FORM",
		"INPUT", "TEXTAREA", "SELECT", "BUTTON", "OBJECT", "EMBED"
	]);

	const BLOCK_TAGS = new Set([
		"P", "H1", "H2", "H3", "H4", "H5", "H6",
		"LI", "BLOCKQUOTE", "FIGCAPTION", "DT", "DD",
		"TH", "TD", "DIV", "ARTICLE", "SECTION"
	]);

	const LEAF_CANDIDATE_TAGS = new Set([
		"P", "H1", "H2", "H3", "H4", "H5", "H6",
		"LI", "BLOCKQUOTE", "FIGCAPTION", "DT", "DD",
		"TH", "TD", "DIV"
	]);

	const MEDIA_SELECTOR = "img, picture, video, audio, iframe, figure, svg, canvas";

	const state = {
		extracted: false,
		segments: [],
		tokenStore: Object.create(null), // txId -> { tokenKey: { tag, href, text, nodeClone } }
		allowBreaksStore: Object.create(null), // txId -> boolean (true only if source had <br> or pre-line/pre-wrap)
		translatedSet: new Set(),
		observer: null,
		visibleSet: new Set(),
		lookaheadSet: new Set(),
		reportTimer: null,
		pendingApplyQueue: [],
		applyScheduled: false
	};

	function isMeaningfulText(str) {
		if (!str) {
			return false;
		}
		const trimmed = str.replace(/\s+/g, " ").trim();
		if (trimmed.length < 2) {
			return false;
		}
		// Must contain at least one letter or CJK ideograph/kana/hangul.
		if (!/[\p{L}\u4E00-\u9FFF\u3040-\u30FF\uAC00-\uD7AF]/u.test(trimmed)) {
			return false;
		}
		// Skip standalone URLs or emails.
		if (/^(?:https?:\/\/|mailto:|www\.)\S+$/i.test(trimmed)) {
			return false;
		}
		return true;
	}

	function shouldSkipElement(el) {
		if (!el || el.nodeType !== Node.ELEMENT_NODE) {
			return true;
		}
		if (SKIP_TAGS.has(el.tagName)) {
			return true;
		}
		if (el.id === "rillinkUpNextCard") {
			return true;
		}
		if (
			el.classList.contains("newsfoot-footnote-popover") ||
			el.classList.contains("rillink-tx-target") ||
			el.classList.contains("rillink-tx-target-inline") ||
			el.classList.contains("rillink-tx-title-sub") ||
			el.classList.contains("rillinkUpNext")
		) {
			return true;
		}
		const style = window.getComputedStyle(el);
		if (style.display === "none" || style.visibility === "hidden") {
			return true;
		}
		return false;
	}

	function hasTranslatableBlockDescendant(el) {
		for (const child of el.children) {
			if (shouldSkipElement(child)) {
				continue;
			}
			if (BLOCK_TAGS.has(child.tagName)) {
				if (isMeaningfulText(child.innerText || child.textContent || "")) {
					return true;
				}
			}
			if (hasTranslatableBlockDescendant(child)) {
				return true;
			}
		}
		return false;
	}

	function serializeInlineContent(rootEl, txId) {
		const tokens = Object.create(null);
		const tokenSpecs = Object.create(null);
		let linkIndex = 0;
		let boldIndex = 0;
		let italicIndex = 0;
		let codeIndex = 0;
		let footnoteIndex = 0;
		let sawExplicitBreak = false;

		const ws = window.getComputedStyle(rootEl).whiteSpace || "normal";
		const preservesTextNewlines = ws === "pre" || ws === "pre-wrap" || ws === "pre-line";

		function normalizeTextNodeValue(raw) {
			if (!raw) {
				return "";
			}
			if (preservesTextNewlines) {
				if (raw.indexOf("\n") !== -1) {
					sawExplicitBreak = true;
				}
				return raw.replace(/\r\n?/g, "\n").replace(/[ \t]+/g, " ");
			}
			// Per HTML whitespace rules, raw newlines inside normal prose (e.g. 80-col Markdown wrap)
			// collapse to a single space rather than producing hard line breaks.
			return raw.replace(/[\r\n\t ]+/g, " ");
		}

		function walk(node, plainOnly) {
			if (node.nodeType === Node.TEXT_NODE) {
				return normalizeTextNodeValue(node.nodeValue);
			}
			if (node.nodeType !== Node.ELEMENT_NODE) {
				return "";
			}
			const tag = node.tagName;
			if (tag === "BR") {
				sawExplicitBreak = true;
				return "\n";
			}
			if (
				tag === "IMG" || tag === "PICTURE" || tag === "VIDEO" ||
				tag === "AUDIO" || tag === "IFRAME" || tag === "SVG" ||
				tag === "SCRIPT" || tag === "STYLE"
			) {
				return "";
			}
			if (tag === "CODE" || tag === "KBD" || tag === "SAMP") {
				const rawCode = (node.textContent || "").replace(/[\r\n\t ]+/g, " ");
				if (!rawCode) {
					return "";
				}
				if (plainOnly) {
					return rawCode;
				}
				const key = "c" + codeIndex++;
				tokens[key] = { tag: "code", text: rawCode };
				tokenSpecs[key] = { tag: "code", href: null, text: rawCode, className: null, elementID: null };
				return "<" + key + "/>";
			}
			if (tag === "SUP" && (node.querySelector("a.footnote") || (node.id && node.id.startsWith("fn")))) {
				if (plainOnly) {
					return "";
				}
				const key = "f" + footnoteIndex++;
				tokens[key] = { tag: "sup", nodeClone: node.cloneNode(true) };
				tokenSpecs[key] = { tag: "sup", href: null, text: node.textContent || "", className: node.className || null, elementID: node.id || null };
				return "<" + key + "/>";
			}
			if (tag === "A" && node.hasAttribute("href")) {
				if (node.classList.contains("footnote")) {
					if (plainOnly) {
						return "";
					}
					const key = "f" + footnoteIndex++;
					tokens[key] = { tag: "sup", nodeClone: node.cloneNode(true) };
					tokenSpecs[key] = { tag: "sup", href: node.href, text: node.textContent || "", className: node.className || null, elementID: node.id || null };
					return "<" + key + "/>";
				}
				let inner = "";
				for (const child of node.childNodes) {
					inner += walk(child, plainOnly);
				}
				const trimmedInner = inner.trim();
				if (!trimmedInner) {
					return "";
				}
				if (plainOnly) {
					return inner;
				}
				const key = "a" + linkIndex++;
				const href = node.href || node.getAttribute("href") || "";
				tokens[key] = { tag: "a", href: href };
				tokenSpecs[key] = { tag: "a", href: href, text: null, className: null, elementID: null };
				return "<" + key + ">" + inner + "</" + key + ">";
			}
			if (tag === "STRONG" || tag === "B") {
				let inner = "";
				for (const child of node.childNodes) {
					inner += walk(child, plainOnly);
				}
				if (!inner.trim()) {
					return "";
				}
				if (plainOnly) {
					return inner;
				}
				const key = "b" + boldIndex++;
				tokens[key] = { tag: "strong" };
				tokenSpecs[key] = { tag: "strong", href: null, text: null, className: null, elementID: null };
				return "<" + key + ">" + inner + "</" + key + ">";
			}
			if (tag === "EM" || tag === "I") {
				let inner = "";
				for (const child of node.childNodes) {
					inner += walk(child, plainOnly);
				}
				if (!inner.trim()) {
					return "";
				}
				if (plainOnly) {
					return inner;
				}
				const key = "i" + italicIndex++;
				tokens[key] = { tag: "em" };
				tokenSpecs[key] = { tag: "em", href: null, text: null, className: null, elementID: null };
				return "<" + key + ">" + inner + "</" + key + ">";
			}

			let out = "";
			for (const child of node.childNodes) {
				out += walk(child, plainOnly);
			}
			return out;
		}

		const markedRaw = walk(rootEl, false)
			.replace(/[ \t]*\n[ \t]*/g, "\n")
			.replace(/[ \t]{2,}/g, " ")
			.replace(/\n{3,}/g, "\n\n")
			.trim();
		const plainRaw = walk(rootEl, true)
			.replace(/[ \t]*\n[ \t]*/g, "\n")
			.replace(/[ \t]{2,}/g, " ")
			.replace(/\n{3,}/g, "\n\n")
			.trim();

		state.tokenStore[txId] = tokens;
		state.allowBreaksStore[txId] = sawExplicitBreak;
		return {
			plainText: plainRaw,
			markedText: markedRaw || plainRaw,
			inlineTokens: tokenSpecs
		};
	}

	function wrapNonMediaChildrenIfNeeded(el) {
		if (el.dataset.rillinkTxWrapped === "1") {
			return;
		}
		const hasMedia = el.querySelector(MEDIA_SELECTOR) !== null;
		const isInlineHost = el.tagName === "LI" || el.tagName === "TD" || el.tagName === "TH";
		if (!hasMedia && !isInlineHost) {
			return;
		}
		el.dataset.rillinkTxWrapped = "1";
		if (hasMedia) {
			el.dataset.rillinkTxHasMedia = "1";
		}
		if (isInlineHost) {
			el.dataset.rillinkTxInlineHost = "1";
		}

		// Wrap non-media inline/text runs in <span class="rillink-tx-src-run"> so
		// Translated mode hides source text without ever hiding embedded images/media.
		const children = Array.from(el.childNodes);
		let runSpan = null;
		for (const child of children) {
			const isMediaNode = child.nodeType === Node.ELEMENT_NODE && (
				child.matches(MEDIA_SELECTOR) ||
				child.querySelector(MEDIA_SELECTOR) !== null ||
				child.tagName === "UL" || child.tagName === "OL"
			);
			if (isMediaNode) {
				runSpan = null;
				continue;
			}
			if (child.nodeType === Node.TEXT_NODE && !child.nodeValue.trim() && !runSpan) {
				continue;
			}
			if (!runSpan) {
				runSpan = document.createElement("span");
				runSpan.className = "rillink-tx-src-run";
				el.insertBefore(runSpan, child);
			}
			runSpan.appendChild(child);
		}
	}

	function collectTranslatableElements(container, results) {
		for (const child of container.children) {
			if (shouldSkipElement(child)) {
				continue;
			}
			if (LEAF_CANDIDATE_TAGS.has(child.tagName)) {
				if (hasTranslatableBlockDescendant(child)) {
					collectTranslatableElements(child, results);
				} else {
					const text = (child.innerText || child.textContent || "").trim();
					if (isMeaningfulText(text)) {
						results.push(child);
					}
				}
			} else if (BLOCK_TAGS.has(child.tagName) || child.children.length > 0) {
				collectTranslatableElements(child, results);
			}
		}
	}

	function isInCurrentViewport(el) {
		const rect = el.getBoundingClientRect();
		return rect.bottom >= 0 && rect.top <= window.innerHeight;
	}

	function isInLookaheadRange(el) {
		const rect = el.getBoundingClientRect();
		return rect.bottom >= -600 && rect.top <= window.innerHeight + 1200;
	}

	function scheduleVisibilityReport() {
		if (state.reportTimer) {
			clearTimeout(state.reportTimer);
		}
		state.reportTimer = setTimeout(() => {
			state.reportTimer = null;
			postVisibilityUpdate();
		}, 120);
	}

	function postVisibilityUpdate() {
		if (!window.webkit || !window.webkit.messageHandlers || !window.webkit.messageHandlers.translationVisibleBlocks) {
			return;
		}
		const visible = [];
		const lookahead = [];
		for (const seg of state.segments) {
			if (state.translatedSet.has(seg.id)) {
				continue;
			}
			if (state.visibleSet.has(seg.id)) {
				visible.push(seg.id);
			} else if (state.lookaheadSet.has(seg.id)) {
				lookahead.push(seg.id);
			}
		}
		if (visible.length === 0 && lookahead.length === 0) {
			return;
		}
		window.webkit.messageHandlers.translationVisibleBlocks.postMessage({
			visible: visible,
			lookahead: lookahead
		});
	}

	function setupIntersectionObserver() {
		if (state.observer) {
			state.observer.disconnect();
			state.observer = null;
		}
		state.visibleSet.clear();
		state.lookaheadSet.clear();

		const observedEls = document.querySelectorAll("[data-rillink-tx-id]");
		if (observedEls.length === 0 || typeof IntersectionObserver !== "function") {
			return;
		}

		// Observe generous lookahead margin; distinguish strict viewport vs lookahead on callback.
		state.observer = new IntersectionObserver((entries) => {
			let changed = false;
			for (const entry of entries) {
				const txId = entry.target.dataset.rillinkTxId;
				if (!txId) {
					continue;
				}
				if (entry.isIntersecting) {
					const rect = entry.boundingClientRect;
					const inView = rect.bottom >= 0 && rect.top <= window.innerHeight;
					if (inView) {
						if (!state.visibleSet.has(txId)) {
							state.visibleSet.add(txId);
							state.lookaheadSet.delete(txId);
							changed = true;
						}
					} else {
						state.visibleSet.delete(txId);
						if (!state.lookaheadSet.has(txId)) {
							state.lookaheadSet.add(txId);
							changed = true;
						}
					}
				} else {
					if (state.visibleSet.delete(txId) || state.lookaheadSet.delete(txId)) {
						changed = true;
					}
				}
			}
			if (changed) {
				scheduleVisibilityReport();
			}
		}, {
			root: null,
			rootMargin: "600px 0px 1200px 0px",
			threshold: 0
		});

		observedEls.forEach((el) => state.observer.observe(el));
	}

	function extractBlocks() {
		if (state.extracted && state.segments.length > 0) {
			const visibleIDs = [];
			const lookaheadIDs = [];
			for (const seg of state.segments) {
				const el = document.querySelector(`[data-rillink-tx-id="${seg.id}"]`);
				if (!el) {
					continue;
				}
				if (isInCurrentViewport(el)) {
					visibleIDs.push(seg.id);
				} else if (isInLookaheadRange(el)) {
					lookaheadIDs.push(seg.id);
				}
			}
			return JSON.stringify({
				segments: state.segments,
				visibleIDs: visibleIDs,
				lookaheadIDs: lookaheadIDs
			});
		}

		state.segments = [];
		state.tokenStore = Object.create(null);
		state.allowBreaksStore = Object.create(null);

		// 1. Extract article title (Bilingual order: original main title on top, translated subtitle underneath)
		const titleHeading = document.querySelector(".articleTitle h1");
		if (titleHeading && !shouldSkipElement(titleHeading)) {
			const titleText = (titleHeading.textContent || titleHeading.innerText || "").replace(/[\r\n\t ]+/g, " ").trim();
			if (isMeaningfulText(titleText)) {
				const txId = "tx-title";
				titleHeading.dataset.rillinkTxId = txId;
				titleHeading.dataset.rillinkTxRole = "source";
				state.segments.push({
					id: txId,
					plainText: titleText,
					markedText: titleText,
					isTitle: true,
					inlineTokens: {}
				});
			}
		}

		// 2. Extract body blocks
		const bodyContainer =
			document.getElementById("bodyContainer") ||
			document.querySelector(".articleBody") ||
			document.querySelector(".article-body");

		const blockElements = [];
		if (bodyContainer) {
			collectTranslatableElements(bodyContainer, blockElements);
		}

		let idx = 0;
		for (const el of blockElements) {
			const txId = "tx-" + idx++;
			const serialized = serializeInlineContent(el, txId);
			if (!isMeaningfulText(serialized.plainText)) {
				continue;
			}
			el.dataset.rillinkTxId = txId;
			el.dataset.rillinkTxRole = "source";
			wrapNonMediaChildrenIfNeeded(el);
			state.segments.push({
				id: txId,
				plainText: serialized.plainText,
				markedText: serialized.markedText,
				isTitle: false,
				inlineTokens: serialized.inlineTokens
			});
		}

		state.extracted = true;
		setupIntersectionObserver();

		const visibleIDs = [];
		const lookaheadIDs = [];
		for (const seg of state.segments) {
			const el = document.querySelector(`[data-rillink-tx-id="${seg.id}"]`);
			if (!el) {
				continue;
			}
			if (isInCurrentViewport(el)) {
				visibleIDs.push(seg.id);
				state.visibleSet.add(seg.id);
			} else if (isInLookaheadRange(el)) {
				lookaheadIDs.push(seg.id);
				state.lookaheadSet.add(seg.id);
			}
		}

		return JSON.stringify({
			segments: state.segments,
			visibleIDs: visibleIDs,
			lookaheadIDs: lookaheadIDs
		});
	}

	// MARK: - Zero-CLS Viewport Anchor

	function captureViewportAnchor() {
		// Find the first visible translatable block (or target) intersecting the upper viewport.
		const candidates = document.querySelectorAll("[data-rillink-tx-id], [data-rillink-tx-for]");
		let bestEl = null;
		let bestTxId = null;
		let bestTop = Infinity;

		for (const el of candidates) {
			const rect = el.getBoundingClientRect();
			if (rect.height <= 0 || rect.width <= 0) {
				continue;
			}
			if (rect.bottom > 12 && rect.top < window.innerHeight) {
				if (rect.top < bestTop) {
					bestTop = rect.top;
					bestEl = el;
					bestTxId = el.dataset.rillinkTxId || el.dataset.rillinkTxFor || null;
				}
				if (rect.top >= 0) {
					break;
				}
			}
		}

		if (!bestEl) {
			return null;
		}
		const rect = bestEl.getBoundingClientRect();
		const fraction = rect.height > 0 ? Math.min(Math.max(-rect.top / rect.height, 0), 1) : 0;
		return {
			element: bestEl,
			txId: bestTxId,
			top: rect.top,
			fraction: fraction
		};
	}

	function resolveAnchorElement(anchor) {
		if (!anchor) {
			return null;
		}
		if (anchor.element && anchor.element.isConnected) {
			const rect = anchor.element.getBoundingClientRect();
			if (rect.height > 0) {
				return anchor.element;
			}
		}
		if (anchor.txId) {
			const target = document.querySelector(`[data-rillink-tx-for="${anchor.txId}"]`);
			if (target && target.getBoundingClientRect().height > 0) {
				return target;
			}
			const source = document.querySelector(`[data-rillink-tx-id="${anchor.txId}"]`);
			if (source && source.getBoundingClientRect().height > 0) {
				return source;
			}
		}
		return null;
	}

	function restoreViewportAnchor(anchor, preserveFraction) {
		const el = resolveAnchorElement(anchor);
		if (!el) {
			return;
		}
		const rect = el.getBoundingClientRect();
		let delta = 0;
		if (preserveFraction && anchor.top < 0 && rect.height > 0) {
			const targetTop = -anchor.fraction * rect.height;
			delta = rect.top - targetTop;
		} else {
			delta = rect.top - anchor.top;
		}
		if (Math.abs(delta) > 0.5) {
			window.scrollBy(0, delta);
		}
	}

	// MARK: - Safe Allowlisted Markup Reconstruction (Zero innerHTML)

	function collapseStrayNewlines(text) {
		// Remove single newlines in normal prose; avoid inserting spaces between CJK characters.
		return text
			.replace(/\r\n?/g, "\n")
			.replace(/([\u4E00-\u9FFF\u3040-\u30FF\uAC00-\uD7AF。，、；：！？）】》」』])\s*\n\s*(?=[\u4E00-\u9FFF\u3040-\u30FF\uAC00-\uD7AF（【《「『])/g, "$1")
			.replace(/\s*\n\s*/g, " ");
	}

	function appendSafeTextWithNewlines(parent, text, allowLineBreaks) {
		if (!text) {
			return;
		}
		if (!allowLineBreaks) {
			parent.appendChild(document.createTextNode(collapseStrayNewlines(text)));
			return;
		}
		const parts = text.replace(/\r\n?/g, "\n").split("\n");
		for (let i = 0; i < parts.length; i++) {
			if (i > 0) {
				parent.appendChild(document.createElement("br"));
			}
			if (parts[i]) {
				parent.appendChild(document.createTextNode(parts[i]));
			}
		}
	}

	function renderSafeContent(targetEl, translatedText, txId, useMarkup) {
		while (targetEl.firstChild) {
			targetEl.removeChild(targetEl.firstChild);
		}

		const allowLineBreaks = !!state.allowBreaksStore[txId];
		const tokens = state.tokenStore[txId];
		if (!useMarkup || !tokens || Object.keys(tokens).length === 0) {
			appendSafeTextWithNewlines(targetEl, translatedText, allowLineBreaks);
			return;
		}

		const tokenRegex = /<([a-z]\d+)\s*\/>|<([a-z]\d+)>([\s\S]*?)<\/\2>/g;
		let lastIndex = 0;
		let match;

		while ((match = tokenRegex.exec(translatedText)) !== null) {
			if (match.index > lastIndex) {
				appendSafeTextWithNewlines(targetEl, translatedText.slice(lastIndex, match.index), allowLineBreaks);
			}

			const selfKey = match[1];
			const pairKey = match[2];
			const innerText = match[3];

			if (selfKey && tokens[selfKey]) {
				const spec = tokens[selfKey];
				if (spec.tag === "code") {
					const codeEl = document.createElement("code");
					codeEl.textContent = spec.text || "";
					targetEl.appendChild(codeEl);
				} else if (spec.tag === "sup" && spec.nodeClone) {
					targetEl.appendChild(spec.nodeClone.cloneNode(true));
				}
			} else if (pairKey && tokens[pairKey]) {
				const spec = tokens[pairKey];
				if (spec.tag === "a") {
					const aEl = document.createElement("a");
					if (spec.href && /^(?:https?:|mailto:|#)/i.test(spec.href)) {
						aEl.setAttribute("href", spec.href);
					}
					renderSafeContent(aEl, innerText, txId, true);
					targetEl.appendChild(aEl);
				} else if (spec.tag === "strong" || spec.tag === "em") {
					const inlineEl = document.createElement(spec.tag);
					renderSafeContent(inlineEl, innerText, txId, true);
					targetEl.appendChild(inlineEl);
				} else {
					appendSafeTextWithNewlines(targetEl, innerText, allowLineBreaks);
				}
			} else {
				// Unknown tag: treat inner text as safe literal text
				appendSafeTextWithNewlines(targetEl, innerText !== undefined ? innerText : "", allowLineBreaks);
			}

			lastIndex = tokenRegex.lastIndex;
		}

		if (lastIndex < translatedText.length) {
			appendSafeTextWithNewlines(targetEl, translatedText.slice(lastIndex), allowLineBreaks);
		}
	}

	// MARK: - DOM Application (Batched inside rAF with Zero-CLS Compensation)

	function applySingleItem(item, targetLang) {
		const sourceEl = document.querySelector(`[data-rillink-tx-id="${item.id}"]`);
		if (!sourceEl) {
			return;
		}

		sourceEl.classList.remove("rillink-tx-pending");
		sourceEl.dataset.rillinkTxReady = "1";
		state.translatedSet.add(item.id);
		state.visibleSet.delete(item.id);
		state.lookaheadSet.delete(item.id);

		// Title block: original main title on top, translated subtitle underneath.
		if (item.id === "tx-title") {
			let subEl = document.querySelector('.rillink-tx-title-sub[data-rillink-tx-for="tx-title"]');
			if (!subEl) {
				subEl = document.createElement("div");
				subEl.className = "rillink-tx-title-sub";
				subEl.dataset.rillinkTxFor = "tx-title";
				const originalLink = sourceEl.querySelector("a[href]");
				if (originalLink) {
					const a = document.createElement("a");
					a.setAttribute("href", originalLink.getAttribute("href"));
					subEl.appendChild(a);
				}
				sourceEl.parentNode.insertBefore(subEl, sourceEl.nextSibling);
			}
			if (targetLang) {
				subEl.setAttribute("lang", targetLang);
			}
			const linkContainer = subEl.querySelector("a") || subEl;
			linkContainer.textContent = item.text;
			subEl.classList.add("rillink-tx-revealed");
			return;
		}

		const isInlineHost = sourceEl.dataset.rillinkTxInlineHost === "1" || sourceEl.dataset.rillinkTxHasMedia === "1";

		if (isInlineHost) {
			let targetSpan = sourceEl.querySelector(`.rillink-tx-target-inline[data-rillink-tx-for="${item.id}"]`);
			if (!targetSpan) {
				targetSpan = document.createElement("span");
				targetSpan.className = "rillink-tx-target-inline";
				targetSpan.dataset.rillinkTxFor = item.id;
				// Insert before any nested sub-list inside <li> so sub-lists stay below translation
				const nestedList = sourceEl.querySelector(":scope > ul, :scope > ol");
				if (nestedList) {
					sourceEl.insertBefore(targetSpan, nestedList);
				} else {
					sourceEl.appendChild(targetSpan);
				}
			}
			if (targetLang) {
				targetSpan.setAttribute("lang", targetLang);
			}
			renderSafeContent(targetSpan, item.text, item.id, !!item.useMarkup);
			targetSpan.classList.add("rillink-tx-revealed");
			return;
		}

		// Standard block sibling (p, h1-h6, figcaption, blockquote, div, dt, dd)
		let targetEl = sourceEl.nextElementSibling;
		if (!targetEl || targetEl.dataset.rillinkTxFor !== item.id) {
			const tagName = /^H[1-6]$|^FIGCAPTION$|^BLOCKQUOTE$|^DT$|^DD$|^DIV$/.test(sourceEl.tagName)
				? sourceEl.tagName.toLowerCase()
				: "p";
			targetEl = document.createElement(tagName);
			targetEl.className = "rillink-tx-target";
			targetEl.dataset.rillinkTxFor = item.id;
			if (sourceEl.className) {
				// Preserve Digest card structural classes safely without duplicating source hooks
				for (const cls of sourceEl.classList) {
					if (cls === "t" || cls === "r" || cls === "n" || cls === "v") {
						targetEl.classList.add(cls);
					}
				}
			}
			sourceEl.parentNode.insertBefore(targetEl, sourceEl.nextSibling);
		}
		if (targetLang) {
			targetEl.setAttribute("lang", targetLang);
		}
		renderSafeContent(targetEl, item.text, item.id, !!item.useMarkup);
		targetEl.classList.add("rillink-tx-revealed");
	}

	function flushApplyQueue() {
		state.applyScheduled = false;
		if (state.pendingApplyQueue.length === 0) {
			return;
		}
		const batch = state.pendingApplyQueue.splice(0, state.pendingApplyQueue.length);
		const anchor = captureViewportAnchor();

		for (const entry of batch) {
			applySingleItem(entry.item, entry.targetLang);
		}

		// Synchronous same-frame scroll compensation: prevents layout shift when blocks
		// above the current reading anchor expand or change height.
		restoreViewportAnchor(anchor, false);
	}

	function applyTranslations(items, targetLang) {
		if (!Array.isArray(items) || items.length === 0) {
			return;
		}
		for (const item of items) {
			state.pendingApplyQueue.push({ item: item, targetLang: targetLang });
		}
		if (!state.applyScheduled) {
			state.applyScheduled = true;
			requestAnimationFrame(flushApplyQueue);
		}
	}

	function setMode(mode, style, targetLang) {
		const root = document.documentElement;
		if (!root) {
			return;
		}
		const anchor = captureViewportAnchor();
		root.dataset.rillinkTxMode = mode || "original";
		if (style) {
			root.dataset.rillinkTxStyle = style;
		}
		if (targetLang) {
			root.dataset.rillinkTxLang = targetLang;
		}
		restoreViewportAnchor(anchor, true);
		requestAnimationFrame(() => {
			restoreViewportAnchor(anchor, true);
		});
	}

	function setPendingBlocks(ids) {
		document.querySelectorAll(".rillink-tx-pending").forEach((el) => {
			el.classList.remove("rillink-tx-pending");
		});
		if (!Array.isArray(ids)) {
			return;
		}
		for (const id of ids) {
			const el = document.querySelector(`[data-rillink-tx-id="${id}"]`);
			if (el && el.dataset.rillinkTxReady !== "1") {
				el.classList.add("rillink-tx-pending");
			}
		}
	}

	function clearPendingBlocks() {
		document.querySelectorAll(".rillink-tx-pending").forEach((el) => {
			el.classList.remove("rillink-tx-pending");
		});
	}

	function reset() {
		if (state.observer) {
			state.observer.disconnect();
			state.observer = null;
		}
		if (state.reportTimer) {
			clearTimeout(state.reportTimer);
			state.reportTimer = null;
		}
		state.extracted = false;
		state.segments = [];
		state.tokenStore = Object.create(null);
		state.allowBreaksStore = Object.create(null);
		state.translatedSet.clear();
		state.visibleSet.clear();
		state.lookaheadSet.clear();
		state.pendingApplyQueue = [];
		state.applyScheduled = false;

		document.querySelectorAll(".rillink-tx-target, .rillink-tx-target-inline, .rillink-tx-title-sub").forEach((el) => {
			el.remove();
		});
		document.querySelectorAll("[data-rillink-tx-id]").forEach((el) => {
			delete el.dataset.rillinkTxId;
			delete el.dataset.rillinkTxRole;
			delete el.dataset.rillinkTxReady;
			el.classList.remove("rillink-tx-pending");
		});
		if (document.documentElement) {
			document.documentElement.dataset.rillinkTxMode = "original";
		}
	}

	window.RillinkTranslation = {
		extractBlocks: extractBlocks,
		applyTranslations: applyTranslations,
		setMode: setMode,
		setPendingBlocks: setPendingBlocks,
		clearPendingBlocks: clearPendingBlocks,
		reset: reset
	};
})();
