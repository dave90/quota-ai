#!/bin/sh
set -eu

quota_usage() {
    printf '%s\n' 'Usage: sh scripts/build-widget.sh TEAM_ID' \
        'Use the 10-character Apple Developer Team ID for your Apple Development certificate.'
}

if [ "$#" -eq 1 ] && [ "$1" = '--help' ]; then
    quota_usage
    exit 0
fi

if [ "$#" -ne 1 ]; then
    quota_usage >&2
    exit 2
fi

quota_team=$1
case "$quota_team" in
    *[!ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789]*) quota_usage >&2; exit 2 ;;
esac
if [ "${#quota_team}" -ne 10 ]; then
    quota_usage >&2
    exit 2
fi

cd "$(dirname "$0")/.."
quota_root=$(pwd -P)
quota_derived="$quota_root/.build/Signed"

# Derive the signed identity from the project's preview bundle identifier.
quota_settings=$(xcodebuild -project QuotaAI.xcodeproj -scheme 'Quota AI' \
    -configuration Release -destination 'platform=macOS' \
    -derivedDataPath "$quota_derived" -showBuildSettings)
quota_preview=$(printf '%s\n' "$quota_settings" | awk '
    $1 == "QUOTA_BUNDLE_ID" && $2 == "=" && !found { print $3; found = 1 }
')
case "$quota_preview" in
    ?*.preview) quota_bundle_id=${quota_preview%.preview} ;;
    *) printf '%s\n' 'Could not find the preview bundle identifier in Xcode build settings.' >&2; exit 1 ;;
esac

xcodebuild -project QuotaAI.xcodeproj -scheme 'Quota AI' \
    -configuration Release -destination 'platform=macOS' \
    -derivedDataPath "$quota_derived" -quiet \
    CODE_SIGN_STYLE=Manual 'CODE_SIGN_IDENTITY=Apple Development' \
    DEVELOPMENT_TEAM="$quota_team" QUOTA_BUNDLE_ID="$quota_bundle_id" \
    QUOTA_ENTITLEMENTS=Shared/QuotaGroup.entitlements \
    QUOTA_APP_GROUP="$quota_team.$quota_bundle_id" build

quota_app='.build/Signed/Build/Products/Release/Quota AI.app'
if [ ! -d "$quota_app/Contents/PlugIns/SignalWidget.appex" ]; then
    printf '%s\n' 'The built app is missing its widget extension.' >&2
    exit 1
fi

codesign --verify --deep --strict "$quota_app"
printf 'Built and verified %s\n' "$quota_app"
