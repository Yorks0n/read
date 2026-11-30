// Here we are making iframes responsive.  Particularly useful for inline Youtube videos.
function wrapFrames() {
	document.querySelectorAll("iframe").forEach(element => {
		if (getComputedStyle(element).display === "none") {
			return;
		}
		if (parseInt(element.height) > 0) {
			preserveAspectRatioOfFixedSizeFrame(element);
			return;
		}
		var wrapper = document.createElement("div");
		wrapper.classList.add("iframeWrap");
		element.parentNode.insertBefore(wrapper, element);
		wrapper.appendChild(element);
	});
}

// Optimole lazy-loading leaves src as about:blank, with the real URL in data-opt-src.
// <https://github.com/Ranchero-Software/NetNewsWire/issues/5545>
function loadLazyIframes() {
	document.querySelectorAll("iframe[data-opt-src]").forEach(element => {
		const src = element.getAttribute("src");
		const lazySrc = element.getAttribute("data-opt-src");
		if ((!src || src === "about:blank") && /^https?:\/\//i.test(lazySrc)) {
			element.src = lazySrc;
		}
	});
}

// The stylesheet clamps iframes to the article width with max-width: 100%,
// which leaves an attribute-sized iframe with its full height — distorted,
// and a huge blank box when the embed fails to load. Let the height follow
// the width instead.
function preserveAspectRatioOfFixedSizeFrame(element) {
	const numeric = /^[1-9]\d*$/;
	const width = element.getAttribute("width");
	const height = element.getAttribute("height");
	if (!numeric.test(width) || !numeric.test(height) || element.style.height) {
		return;
	}
	element.style.aspectRatio = width + " / " + height;
	element.style.height = "auto";
}

// Strip out color and font styling

function stripStylesFromElement(element, propertiesToStrip) {
	for (name of propertiesToStrip) {
		element.style.removeProperty(name);
	}
}

// Parse rgb()/rgba()/#hex color strings into [r, g, b] in 0...255.
function parseCSSColor(colorStr) {
	if (!colorStr) {
		return null;
	}
	const s = colorStr.trim().toLowerCase();
	if (s === "transparent" || s === "inherit" || s === "initial" || s === "currentcolor" || s === "none") {
		return null;
	}
	const rgbMatch = s.match(/^rgba?\(\s*([\d.]+)\s*,\s*([\d.]+)\s*,\s*([\d.]+)(?:\s*,\s*([\d.]+))?\s*\)$/);
	if (rgbMatch) {
		const alpha = rgbMatch[4] !== undefined ? parseFloat(rgbMatch[4]) : 1;
		if (alpha < 0.05) {
			return null;
		}
		return [parseFloat(rgbMatch[1]), parseFloat(rgbMatch[2]), parseFloat(rgbMatch[3])];
	}
	const hexMatch = s.match(/^#([0-9a-f]{3}|[0-9a-f]{6})$/);
	if (hexMatch) {
		let h = hexMatch[1];
		if (h.length === 3) {
			h = h[0] + h[0] + h[1] + h[1] + h[2] + h[2];
		}
		return [parseInt(h.slice(0, 2), 16), parseInt(h.slice(2, 4), 16), parseInt(h.slice(4, 6), 16)];
	}
	return null;
}

function relativeLuminance(rgb) {
	return (0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2]) / 255;
}

function colorSaturation(rgb) {
	const max = Math.max(rgb[0], rgb[1], rgb[2]);
	const min = Math.min(rgb[0], rgb[1], rgb[2]);
	return max === 0 ? 0 : (max - min) / max;
}

// Preserve author layout, card backgrounds, and semantic accent colors while keeping
// articles legible in both Light Mode and Dark Mode.
function stripStyles() {
	const body = document.getElementsByTagName("body")[0];
	if (!body) {
		return;
	}
	// Remove external stylesheets that could break layout, but keep safe inline styles.
	body.querySelectorAll("link[rel=stylesheet]").forEach(element => element.remove());

	const isDarkMode = window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches;

	body.querySelectorAll("[style]").forEach(element => {
		const isIframe = element.tagName === "IFRAME";
		// Always remove layout-breaking positioning/clipping properties.
		stripStylesFromElement(element, isIframe
			? ["max-width", "max-height", "position"]
			: ["max-width", "max-height", "position", "aspect-ratio"]);

		// Let reader typography controls (Text Size, Line Height, Typeface) apply to
		// article prose instead of being locked by inline styles (e.g. WeChat / newsletters / saved pages).
		if (element.closest && element.closest(".articleBody, .article-body")
			&& !element.closest("pre, code, kbd, samp, svg, math, .newsfoot-footnote-popover")) {
			const tag = element.tagName;
			const preserveInlineTypography = tag === "PRE" || tag === "CODE" || tag === "KBD" || tag === "SAMP"
				|| tag === "SUB" || tag === "SUP" || tag === "SMALL" || tag === "FIGCAPTION"
				|| tag === "SVG" || tag === "MATH";
			if (!preserveInlineTypography) {
				stripStylesFromElement(element, ["font-size", "line-height", "font-family"]);
			}
		}

		// Un-hide WeChat / JS-revealed content containers.
		if (element.style.visibility === "hidden") {
			element.style.removeProperty("visibility");
		}
		if (element.style.opacity === "0") {
			element.style.removeProperty("opacity");
		}
		if (element.tagName === "IMG") {
			const h = (element.style.height || "").trim();
			if (h === "0" || h === "0px") {
				element.style.removeProperty("height");
			}
		}

		// Prevent fixed pixel widths wider than the reading column from overflowing.
		if (element.style.width && /^\d+(?:\.\d+)?px$/i.test(element.style.width.trim())) {
			const px = parseFloat(element.style.width);
			if (px > 320 && element.tagName !== "IMG") {
				element.style.removeProperty("width");
			}
		}
		if (element.style.minWidth && /^\d+(?:\.\d+)?px$/i.test(element.style.minWidth.trim())) {
			if (parseFloat(element.style.minWidth) > 320) {
				element.style.removeProperty("min-width");
			}
		}

		// In Dark Mode, adapt light-only backgrounds and near-black text while preserving
		// colored accents (e.g. green callouts, blue links, muted captions).
		if (isDarkMode) {
			const bgColor = parseCSSColor(element.style.backgroundColor);
			if (bgColor && relativeLuminance(bgColor) > 0.72) {
				element.style.backgroundColor = "rgba(255, 255, 255, 0.06)";
			}

			const fgColor = parseCSSColor(element.style.color);
			if (fgColor) {
				const lum = relativeLuminance(fgColor);
				const sat = colorSaturation(fgColor);
				if (lum < 0.28 && sat < 0.25) {
					// Dark gray / black body text -> inherit light dark-mode text color.
					element.style.removeProperty("color");
				} else if (lum < 0.42 && sat >= 0.25) {
					// Dark colored accent (e.g. deep emerald green) -> gently brighten for dark background.
					const lift = c => Math.min(255, Math.round(c + (255 - c) * 0.35));
					element.style.color = `rgb(${lift(fgColor[0])}, ${lift(fgColor[1])}, ${lift(fgColor[2])})`;
				}
			}

			const borderColor = parseCSSColor(element.style.borderColor);
			if (borderColor && relativeLuminance(borderColor) > 0.72) {
				element.style.borderColor = "rgba(255, 255, 255, 0.14)";
			}
		}
	});
}

// Constrain the height of iframes whose heights are defined relative to the document body to be at most
// 50% of the viewport width.
function constrainBodyRelativeIframes() {
	let iframes = document.getElementsByTagName("iframe");

	for (iframe of iframes) {
		// The article body container is positioned, so it — not document.body —
		// is the offsetParent for iframes with no positioned ancestor in the content.
		const offsetParent = iframe.offsetParent;
		if (offsetParent === document.body || (offsetParent && (offsetParent.classList.contains("articleBody") || offsetParent.classList.contains("article-body")))) {
			let heightAttribute = iframe.style.height;

			if (/%|vw|vh$/i.test(heightAttribute)) {
				iframe.classList.add("nnw-constrained");
			}
		}
	}
}

// An image served from the timeline’s copy falls back to its original URL when the copy can’t be loaded.
// Registered at document start, and capturing, since error events don’t bubble.
document.addEventListener("error", event => {
	const element = event.target;
	if (element instanceof HTMLImageElement && element.hasAttribute("data-nnw-src")) {
		const originalSrc = element.getAttribute("data-nnw-src");
		element.removeAttribute("data-nnw-src");
		element.src = originalSrc;
	}
}, true);

// Convert all Feedbin proxy images and lazy-loaded images (e.g. WeChat data-src) to be used as src,
// otherwise change image locations to be absolute if not already.
function convertImgSrc() {
	document.querySelectorAll("img").forEach(element => {
		if (element.hasAttribute("data-canonical-src")) {
			element.src = element.getAttribute("data-canonical-src");
			return;
		}
		if (element.hasAttribute("data-nnw-src")) {
			return;
		}

		const rawSrc = (element.getAttribute("src") || "").trim();
		const lazySrc = (
			element.getAttribute("data-src") ||
			element.getAttribute("data-original") ||
			element.getAttribute("data-lazy-src") ||
			element.getAttribute("data-actualsrc") ||
			element.getAttribute("data-original-src") ||
			""
		).trim();

		const lowerSrc = rawSrc.toLowerCase();
		const lowerLazy = lazySrc.toLowerCase();
		const isPlaceholderSrc = !rawSrc
			|| lowerSrc.startsWith("data:")
			|| lowerSrc.startsWith("about:")
			|| lowerSrc.startsWith("javascript:")
			|| lowerSrc.includes("placeholder")
			|| lowerSrc.includes("spacer")
			|| lowerSrc.includes("blank.gif")
			|| lowerSrc.includes("grey.gif")
			|| lowerSrc.includes("res.wx.qq.com");
		const isWeChatLazy = lowerLazy.includes("mmbiz.qpic.cn") || lowerLazy.includes("mmbiz.qlogo.cn");

		if (lazySrc && (isPlaceholderSrc || (isWeChatLazy && rawSrc !== lazySrc))) {
			let normalized = lazySrc;
			if (/^\/\/mmbiz\.(?:qpic|qlogo)\.cn\//i.test(normalized)) {
				normalized = "https:" + normalized;
			} else if (/^http:\/\/mmbiz\.(?:qpic|qlogo)\.cn\//i.test(normalized)) {
				normalized = "https://" + normalized.slice(7);
			}
			if (/tp=wxpic/i.test(normalized)) {
				normalized = normalized.replace(/tp=wxpic/ig, "tp=webp");
			}
			if (!element.hasAttribute("referrerpolicy")) {
				element.setAttribute("referrerpolicy", "no-referrer");
			}
			element.removeAttribute("srcset");
			try {
				element.src = new URL(normalized, document.baseURI).href;
			} catch {
				element.src = normalized;
			}
		} else if (rawSrc && !/^[a-z]+\:\/\//i.test(rawSrc) && !lowerSrc.startsWith("data:")) {
			try {
				element.src = new URL(rawSrc, document.baseURI).href;
			} catch {
				// Leave invalid src untouched.
			}
		}
	});
}

// Wrap tables in an overflow-x: auto; div
function wrapTables() {
	var tables = document.querySelectorAll("div.articleBody table");

	for (table of tables) {
		var wrapper = document.createElement("div");
		wrapper.className = "nnw-overflow";
		table.parentNode.insertBefore(wrapper, table);
		wrapper.appendChild(table);

		// A negative side margin — usually from the site's own page layout —
		// would put part of the table where the wrapper can't scroll to it.
		if (parseFloat(getComputedStyle(table).marginLeft) < 0) {
			table.style.marginLeft = "0";
		}
		if (parseFloat(getComputedStyle(table).marginRight) < 0) {
			table.style.marginRight = "0";
		}
	}
}

// Add the playsinline attribute to any HTML5 videos that don"t have it.
// Without this attribute videos may autoplay and take over the whole screen
// on an iphone when viewing an article.
function inlineVideos() {
	document.querySelectorAll("video").forEach(element => {
		element.setAttribute("playsinline", true);
		if (!element.classList.contains("nnwAnimatedGIF")) {
			element.setAttribute("controls", true);
			element.removeAttribute("autoplay");
		}
	});
}

// Remove some children (currently just spans) from pre elements to work around a strange clipping issue
var ElementUnwrapper = {
	unwrapSelector: "span",
	unwrapElement: function (element) {
		var parent = element.parentNode;
		var children = Array.from(element.childNodes);

		for (child of children) {
			parent.insertBefore(child, element);
		}

		parent.removeChild(element);
	},
	// `elements` can be a selector string, an element, or a list of elements
	unwrapAppropriateChildren: function (elements) {
		if (typeof elements[Symbol.iterator] !== 'function')
			elements = [elements];
		else if (typeof elements === "string")
			elements = document.querySelectorAll(elements);

		for (element of elements) {
			for (unwrap of element.querySelectorAll(this.unwrapSelector)) {
				this.unwrapElement(unwrap);
			}

			element.normalize()
		}
	}
};

function flattenPreElements() {
	ElementUnwrapper.unwrapAppropriateChildren("div.articleBody td > pre");
}

function reloadArticleImage(imageSrc) {
	var image = document.getElementById("nnwImageIcon");
	image.src = imageSrc + "?" + new Date().getTime();
}

function stopMediaPlayback() {
	document.querySelectorAll("iframe").forEach(element => {
		var iframeSrc = element.src;
		element.src = iframeSrc;
	});

	// We pause all videos that have controls.  Video without controls shouldn't
	// have sound and are actually converted gifs.  Basically if the user can't
	// start the video again, don't stop it.
	document.querySelectorAll("video, audio").forEach(element => {
		if (element.hasAttribute("controls")) {
			element.pause();
		}
	});
}

// The element at the top of the viewport, how far through it the viewport top is,
// and any remaining distance. A scroll offset alone means nothing once the article
// reflows at a different width.
let scrollAnchorElement = null;
let scrollAnchorFraction = 0;
let scrollAnchorOffset = 0;

const scrollAnchorSampleSpacing = 16;

// False for a container hit in the gap between blocks: it has element children
// and only whitespace text of its own.
function isScrollAnchorCandidate(element) {
	if (element.children.length === 0) {
		return true;
	}
	for (const node of element.childNodes) {
		if (node.nodeType === Node.TEXT_NODE && node.textContent.trim() !== "") {
			return true;
		}
	}
	return false;
}

function findScrollAnchorElement() {
	const x = window.innerWidth / 2;
	const maximumSampleDepth = window.innerHeight / 4;
	let firstHit = null;
	for (let y = 1; y <= maximumSampleDepth; y += scrollAnchorSampleSpacing) {
		const element = document.elementFromPoint(x, y);
		if (!element) {
			continue;
		}
		if (isScrollAnchorCandidate(element)) {
			return element;
		}
		if (!firstHit) {
			firstHit = element;
		}
	}
	return firstHit;
}

function recordScrollAnchor() {
	scrollAnchorElement = findScrollAnchorElement();
	if (!scrollAnchorElement) {
		return;
	}
	const rect = scrollAnchorElement.getBoundingClientRect();
	scrollAnchorFraction = rect.height > 0 ? Math.min(Math.max(-rect.top / rect.height, 0), 1) : 0;
	scrollAnchorOffset = -(rect.top + scrollAnchorFraction * rect.height);
}

// Scrolls back to the same place in the recorded element after a reflow.
function restoreScrollAnchor() {
	if (!scrollAnchorElement || !scrollAnchorElement.isConnected) {
		return;
	}
	const rect = scrollAnchorElement.getBoundingClientRect();
	window.scrollTo(0, window.scrollY + rect.top + scrollAnchorFraction * rect.height + scrollAnchorOffset);
}

function error() {
	document.body.innerHTML = "error";
}

// Takes into account absoluting of URLs.
function isLocalFootnote(target) {
	return (target.hash.startsWith("#fn") || target.hash.startsWith("#footnote")) && target.href.indexOf(document.baseURI) === 0;
}

function styleLocalFootnotes() {
	// Multimarkdown-style: <sup><a href="#fn…">. Substack-style: a bare
	// <a id="footnote-anchor-N" href="#footnote-N"> with no <sup> wrapper.
	for (elem of document.querySelectorAll("sup > a[href*='#fn'], sup > div > a[href*='#fn'], a[id^='footnote-anchor-']")) {
		if (isLocalFootnote(elem)) {
			elem.classList.add("footnote");
		}
	}
}

// convert <img alt="📰" src="[...]" class="wp-smiley"> to a text node containing 📰
// Tailwind size classes like w-[22px] and h-[22px] encode an SVG icon's intended size.
// The site stylesheet that implements them is stripped, so apply the sizes directly —
// otherwise an SVG with no width and height renders at full column width.
function sizeTailwindSVGs() {
	document.querySelectorAll("div.articleBody svg").forEach(svg => {
		const classAttribute = svg.getAttribute("class") || "";
		const width = classAttribute.match(/(?:^|\s)w-\[([\d.]+(?:px|em|rem))\]/);
		if (width) {
			svg.style.width = width[1];
		}
		const height = classAttribute.match(/(?:^|\s)h-\[([\d.]+(?:px|em|rem))\]/);
		if (height) {
			svg.style.height = height[1];
		}
	});
}

function removeWpSmiley() {
	for (const img of document.querySelectorAll("img.wp-smiley[alt]")) {
		 img.parentNode.replaceChild(document.createTextNode(img.alt), img);
	}
}

// <https://github.com/Ranchero-Software/NetNewsWire/issues/3501>
function removeInstapaperIgnoreElements() {
	document.querySelectorAll(".instapaper_ignore").forEach(element => element.remove());
}

// Estimate reading time for mixed CJK + Latin text and display quietly in the metadata row.
function populateReadingTime() {
	const target = document.getElementById("nnwReadingTime");
	const bodyEl = document.getElementById("bodyContainer");
	if (!target || !bodyEl) {
		return;
	}
	const text = (bodyEl.innerText || bodyEl.textContent || "").trim();
	if (text.length < 120) {
		target.textContent = "";
		return;
	}
	const cjkMatches = text.match(/[\u4E00-\u9FFF\u3040-\u30FF\uAC00-\uD7AF]/g) || [];
	const nonCJK = text.replace(/[\u4E00-\u9FFF\u3040-\u30FF\uAC00-\uD7AF]/g, " ");
	const latinWords = nonCJK.split(/\s+/).filter(w => w.length > 0).length;
	const minutes = Math.max(1, Math.round(cjkMatches.length / 400 + latinWords / 220));
	target.textContent = cjkMatches.length > latinWords ? `约 ${minutes} 分钟阅读` : `${minutes} min read`;
}

// Smoothly reveal images that are still loading over the network without flickering cached images.
function setupSmoothImageReveal() {
	if (window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches) {
		return;
	}
	document.querySelectorAll(".articleBody img:not(.nnw-nozoom), .nnw-primary-image img, .nnw-enclosure img").forEach(img => {
		if (img.complete && img.naturalWidth > 0) {
			return;
		}
		img.classList.add("nnw-img-reveal", "nnw-img-pending");
		let revealed = false;
		const reveal = () => {
			if (revealed) {
				return;
			}
			revealed = true;
			requestAnimationFrame(() => {
				img.classList.remove("nnw-img-pending");
			});
		};
		img.addEventListener("load", reveal, { once: true });
		img.addEventListener("error", reveal, { once: true });
		// Safety fallback so slow or stalled images never stay invisible.
		setTimeout(reveal, 2500);
	});
}

// Live-update article text size class in place without reloading the whole page.
function setArticleTextSizeClass(newClass) {
	const bodyEl = document.getElementById("bodyContainer");
	if (!bodyEl) {
		return false;
	}
	recordScrollAnchor();
	const sizeClasses = ["smallText", "mediumText", "largeText", "xlargeText", "xxlargeText"];
	sizeClasses.forEach(cls => bodyEl.classList.remove(cls));
	if (newClass) {
		bodyEl.classList.add(newClass);
	}
	requestAnimationFrame(() => {
		restoreScrollAnchor();
	});
	return true;
}

function processPage() {
	// stripStyles must run first — wrapFrames sets aspect-ratio on fixed-size iframes, which stripStyles would remove.
	stripStyles();
	loadLazyIframes();
	wrapFrames();
	wrapTables();
	inlineVideos();
	sizeTailwindSVGs();
	constrainBodyRelativeIframes();
	convertImgSrc();
	setupSmoothImageReveal();
	flattenPreElements();
	styleLocalFootnotes();
	removeWpSmiley()
	removeInstapaperIgnoreElements();
	populateReadingTime();
	postRenderProcessing();
}

document.addEventListener("DOMContentLoaded", function(event) {
	processPage();
})
