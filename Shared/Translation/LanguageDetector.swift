//
//  LanguageDetector.swift
//  Rillink
//
//  On-device dominant language detection using NaturalLanguage so Apple Translation
//  receives an explicit source language and same-language articles can be skipped.
//

import Foundation
import NaturalLanguage

struct LanguageDetectionResult: Equatable, Sendable {
	let languageCode: String
	let localeLanguage: Locale.Language
	let confidence: Double
}

enum LanguageDetector {

	/// Detects the dominant language of an article from title + sample body segments.
	nonisolated static func detectLanguage(from segments: [TranslatableSegment]) -> LanguageDetectionResult? {
		var sample = ""
		sample.reserveCapacity(2400)
		for segment in segments {
			let text = segment.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
			guard !text.isEmpty else {
				continue
			}
			if !sample.isEmpty {
				sample.append("\n")
			}
			sample.append(text)
			if sample.count >= 2200 {
				break
			}
		}
		return detectLanguage(in: sample)
	}

	nonisolated static func detectLanguage(in text: String) -> LanguageDetectionResult? {
		let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
		guard trimmed.count >= 8 else {
			return nil
		}

		let recognizer = NLLanguageRecognizer()
		recognizer.processString(String(trimmed.prefix(2400)))
		let hypotheses = recognizer.languageHypotheses(withMaximum: 3)

		guard let best = hypotheses.max(by: { $0.value < $1.value }),
			  best.key != .undetermined,
			  best.value >= 0.45 else {
			return nil
		}

		let normalizedCode = normalizeNLLanguage(best.key)
		return LanguageDetectionResult(
			languageCode: normalizedCode,
			localeLanguage: Locale.Language(identifier: normalizedCode),
			confidence: best.value
		)
	}

	/// Compares detected source language against target language code.
	/// Distinguishes zh-Hans vs zh-Hant while normalizing regional variants like en-US == en.
	nonisolated static func isSameLanguage(detectedCode: String, targetCode: String) -> Bool {
		let src = canonicalComparableCode(detectedCode)
		let dst = canonicalComparableCode(targetCode)
		return src == dst
	}

	nonisolated static func normalizeNLLanguage(_ language: NLLanguage) -> String {
		switch language {
		case .simplifiedChinese:
			return "zh-Hans"
		case .traditionalChinese:
			return "zh-Hant"
		default:
			let raw = language.rawValue
			let lower = raw.lowercased()
			if lower == "zh-hans" || lower == "zh_cn" || lower == "zh-cn" {
				return "zh-Hans"
			}
			if lower == "zh-hant" || lower == "zh_tw" || lower == "zh-tw" || lower == "zh-hk" {
				return "zh-Hant"
			}
			return raw
		}
	}

	private nonisolated static func canonicalComparableCode(_ raw: String) -> String {
		let lower = raw.lowercased().replacingOccurrences(of: "_", with: "-")
		if lower.hasPrefix("zh") {
			if lower.contains("hant") || lower.contains("tw") || lower.contains("hk") || lower.contains("mo") {
				return "zh-hant"
			}
			return "zh-hans"
		}
		return lower.split(separator: "-").first.map(String.init) ?? lower
	}
}
