//
//  URLNormalizer.swift
//  WebExtractor
//

import Foundation

public enum URLNormalizer: Sendable {

	private static let trackingQueryPrefixes = [
		"utm_",
		"hsa_",
		"pk_",
		"mtm_",
		"vero_"
	]

	private static let trackingQueryKeys: Set<String> = [
		"fbclid",
		"gclid",
		"dclid",
		"gbraid",
		"wbraid",
		"msclkid",
		"mc_cid",
		"mc_eid",
		"spm",
		"ref",
		"ref_src",
		"ref_url",
		"igshid",
		"si",
		"_hsenc",
		"_hsmi",
		"mkt_tok",
		"yclid",
		"s",
		"t",
		"feature",
		"share_id"
	]

	/// Normalizes a URL by lowercasing scheme/host, stripping default ports, fragments, and common tracking parameters.
	public static func normalize(_ url: URL) -> URL {
		guard var components = URLComponents(url: url, resolvingAgainstBaseURL: true) else {
			return url
		}

		if let scheme = components.scheme?.lowercased() {
			components.scheme = scheme
			if (scheme == "http" && components.port == 80) || (scheme == "https" && components.port == 443) {
				components.port = nil
			}
		}

		if let host = components.host?.lowercased() {
			components.host = host
		}

		components.fragment = nil

		if let queryItems = components.queryItems {
			let filtered = queryItems.filter { item in
				let key = item.name.lowercased()
				if trackingQueryKeys.contains(key) {
					return false
				}
				return !trackingQueryPrefixes.contains(where: { key.hasPrefix($0) })
			}
			components.queryItems = filtered.isEmpty ? nil : filtered.sorted { $0.name < $1.name }
		}

		// Trim redundant trailing slash on non-root paths.
		if components.path.count > 1 && components.path.hasSuffix("/") {
			components.path.removeLast()
		}

		return components.url ?? url
	}

	/// Deterministic canonical key for deduplicating saved links across devices.
	public static func canonicalKey(for url: URL) -> String {
		normalize(url).absoluteString
	}
}
