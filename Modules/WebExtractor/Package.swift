// swift-tools-version:6.2
import PackageDescription

let package = Package(
	name: "WebExtractor",
	platforms: [.macOS(.v15), .iOS(.v18)],
	products: [
		.library(
			name: "WebExtractor",
			type: .dynamic,
			targets: ["WebExtractor"]
		)
	],
	dependencies: [
		.package(path: "../Articles"),
		.package(path: "../RSParser")
	],
	targets: [
		.target(
			name: "WebExtractor",
			dependencies: [
				"Articles",
				"RSParser"
			],
			swiftSettings: [
				.enableUpcomingFeature("NonisolatedNonsendingByDefault"),
				.enableUpcomingFeature("InferIsolatedConformances"),
				.unsafeFlags(["-warnings-as-errors"])
			]
		),
		.testTarget(
			name: "WebExtractorTests",
			dependencies: ["WebExtractor"],
			swiftSettings: [.swiftLanguageMode(.v6)]
		)
	]
)
