#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
quota_root=$(pwd -P)
mkdir -p "$quota_root/.build"
quota_output=$(mktemp -d "$quota_root/.build/signal-samples.XXXXXXXX")
quota_tmp=$(mktemp -d "$quota_root/.build/render.XXXXXXXX")
trap 'rm -rf "$quota_tmp"' EXIT
export TMPDIR="$quota_tmp"

# The renderer supplies its own entry point and uses the production view definitions.
sed '/^@main$/d' App/SignalApp.swift > "$quota_tmp/SignalApp.swift"
sed '/^@main$/d' Widget/SignalWidget.swift > "$quota_tmp/SignalWidget.swift"
xcrun swiftc -swift-version 6 -module-cache-path "$quota_root/.build/render-cache" \
    Shared/QuotaSnapshot.swift Shared/SampleQuota.swift Shared/SignalViews.swift Shared/SignalWidgetPage.swift \
    App/LocalTool.swift App/ProviderSources.swift App/ClaudeSource.swift \
    App/ProviderRefreshLog.swift App/QuotaRefresh.swift \
    "$quota_tmp/SignalApp.swift" "$quota_tmp/SignalWidget.swift" Tests/RenderSignal.swift \
    -o "$quota_tmp/render-signal"
"$quota_tmp/render-signal" "$quota_output"
printf 'Images: %s\n' "$quota_output"
