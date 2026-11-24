// swift-tools-version:6.2
import PackageDescription

let package = Package(
	name: "EmailImporter",
	platforms: [.macOS(.v15), .iOS(.v18)],
	products: [
		.library(
			name: "EmailImporter",
			type: .dynamic,
			targets: ["EmailImporter"]
		)
	],
	dependencies: [
		.package(path: "../Articles"),
		.package(path: "../RSParser")
	],
	targets: [
		.target(
			name: "EmailImporter",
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
			name: "EmailImporterTests",
			dependencies: ["EmailImporter"],
			swiftSettings: [.swiftLanguageMode(.v6)]
		)
	]
)
