#!/bin/bash
set -euo pipefail

# Archives and uploads Rillink for iOS and/or macOS to App Store Connect (TestFlight).
#
# Usage:
#   ./buildscripts/upload-testflight.sh [ios|macos|all] [--archive-only|--upload-only]
#
# Authentication:
#   Uses your Apple ID signed into Xcode via -allowProvisioningUpdates by default.
#   Or pass App Store Connect API Key environment variables:
#     ASC_KEY_PATH=/path/to/AuthKey_XXXXXX.p8 ASC_KEY_ID=XXXXXX ASC_ISSUER_ID=xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx

cd "$(dirname "$0")/.."

PLATFORM="${1:-all}"
ARCHIVE_ONLY=0
UPLOAD_ONLY=0
for arg in "$@"; do
	if [ "$arg" = "--archive-only" ]; then
		ARCHIVE_ONLY=1
	elif [ "$arg" = "--upload-only" ]; then
		UPLOAD_ONLY=1
	fi
done

PROJECT_PATH="NetNewsWire.xcodeproj"
ARCHIVE_DIR="$(pwd)/build/testflight"
mkdir -p "$ARCHIVE_DIR"

AUTH_ARGS=(-allowProvisioningUpdates)
if [ -n "${ASC_KEY_PATH:-}" ] && [ -n "${ASC_KEY_ID:-}" ] && [ -n "${ASC_ISSUER_ID:-}" ]; then
	AUTH_ARGS=(
		-allowProvisioningUpdates
		-authenticationKeyPath "$ASC_KEY_PATH"
		-authenticationKeyID "$ASC_KEY_ID"
		-authenticationKeyIssuerID "$ASC_ISSUER_ID"
	)
fi

build_and_upload() {
	local label="$1"
	local scheme="$2"
	local destination="$3"
	local archive_path="$ARCHIVE_DIR/Rillink-${label}.xcarchive"
	local export_path="$ARCHIVE_DIR/Export-${label}"
	local export_options="$ARCHIVE_DIR/ExportOptions-${label}.plist"

	if [ "$UPLOAD_ONLY" -eq 0 ]; then
		rm -rf "$archive_path" "$export_path"

		echo "🛠 Archiving Rillink (${label})..."
		xcodebuild \
			-project "$PROJECT_PATH" \
			-scheme "$scheme" \
			-configuration Release \
			-destination "$destination" \
			-archivePath "$archive_path" \
			"${AUTH_ARGS[@]}" \
			archive

		echo "✅ Archived ${label} -> ${archive_path}"
	else
		rm -rf "$export_path"
		if [ ! -d "$archive_path" ]; then
			echo "❌ Archive not found: $archive_path" >&2
			exit 1
		fi
	fi

	local team_id
	team_id="$(/usr/libexec/PlistBuddy -c "Print :ApplicationProperties:Team" "$archive_path/Info.plist")"
	echo "ℹ️  Team: ${team_id}"

	if [ "$ARCHIVE_ONLY" -eq 1 ]; then
		return 0
	fi

	cat > "$export_options" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>app-store-connect</string>
	<key>destination</key>
	<string>upload</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>teamID</key>
	<string>${team_id}</string>
	<key>uploadSymbols</key>
	<true/>
	<key>manageAppVersionAndBuildNumber</key>
	<false/>
</dict>
</plist>
EOF

	echo "🚀 Uploading Rillink (${label}) to App Store Connect / TestFlight..."
	xcodebuild \
		-exportArchive \
		-archivePath "$archive_path" \
		-exportPath "$export_path" \
		-exportOptionsPlist "$export_options" \
		"${AUTH_ARGS[@]}"

	echo "✅ Uploaded Rillink (${label}) to App Store Connect!"
}

case "$PLATFORM" in
	ios)
		build_and_upload "iOS" "NetNewsWire-iOS" "generic/platform=iOS"
		;;
	macos)
		build_and_upload "macOS" "NetNewsWire" "generic/platform=macOS"
		;;
	all)
		build_and_upload "macOS" "NetNewsWire" "generic/platform=macOS"
		build_and_upload "iOS" "NetNewsWire-iOS" "generic/platform=iOS"
		;;
	*)
		echo "Usage: $0 [ios|macos|all] [--archive-only]" >&2
		exit 1
		;;
esac
