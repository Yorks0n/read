function scrollDetection() {
	window.onscroll = function(event) {
		var scrollY = window.scrollY || 0;
		var maxScroll = Math.max(0, document.documentElement.scrollHeight - window.innerHeight);
		var progress = maxScroll > 0 ? Math.min(1, Math.max(0, scrollY / maxScroll)) : 0;
		window.webkit.messageHandlers.windowDidScroll.postMessage({ y: scrollY, progress: progress });
	}
}

var rillinkTypographyLiveTimer = null;

function applyRillinkTypography(fontStack, sizePx, lineHeight, measureEm, animated) {
	var root = document.documentElement;
	if (!root) {
		return;
	}
	if (animated) {
		root.classList.add('rillink-typography-live');
		if (rillinkTypographyLiveTimer) {
			clearTimeout(rillinkTypographyLiveTimer);
		}
		rillinkTypographyLiveTimer = setTimeout(function() {
			root.classList.remove('rillink-typography-live');
			rillinkTypographyLiveTimer = null;
		}, 400);
	}
	root.style.setProperty('--rillink-font', fontStack);
	root.style.setProperty('--rillink-size', sizePx + 'px');
	root.style.setProperty('--rillink-lh', String(lineHeight));
	root.style.setProperty('--rillink-measure', String(measureEm));
	root.style.setProperty('--line-length', String(measureEm));
}

function rillinkFind(query, backwards) {
	if (!query || query.length === 0) {
		var sel = window.getSelection();
		if (sel) { sel.removeAllRanges(); }
		return false;
	}
	return window.find(query, false, !!backwards, true, false, false, false);
}

function linkHover() {
	window.onmouseover = function(event) {
		var closestAnchor = event.target.closest('a')
		if (closestAnchor) {
			window.webkit.messageHandlers.mouseDidEnter.postMessage(closestAnchor.href);
		}
	}
	window.onmouseout = function(event) {
		var closestAnchor = event.target.closest('a')
		if (closestAnchor) {
			window.webkit.messageHandlers.mouseDidExit.postMessage(closestAnchor.href);
		}
	}
}

// The selection as an HTML fragment — links, bold, and so on included.
function selectedHTML() {
	var selection = window.getSelection();
	var container = document.createElement("div");
	for (var i = 0; i < selection.rangeCount; i++) {
		container.appendChild(selection.getRangeAt(i).cloneContents());
	}
	// Relative URLs would break outside this page.
	container.querySelectorAll("a[href]").forEach(function(anchor) {
		anchor.setAttribute("href", anchor.href);
	});
	// Images served from the timeline’s copy would break outside this page.
	container.querySelectorAll("img[data-nnw-src]").forEach(function(image) {
		image.setAttribute("src", image.getAttribute("data-nnw-src"));
		image.removeAttribute("data-nnw-src");
	});
	// A single-paragraph selection doesn't need its <p> wrapper.
	if (container.childNodes.length === 1 && container.firstChild.nodeName === "P") {
		return container.firstChild.innerHTML;
	}
	return container.innerHTML;
}

function postRenderProcessing() {
	scrollDetection();
	linkHover();
}
