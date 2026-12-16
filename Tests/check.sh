#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
mkdir -p .build
quota_tmp=$(mktemp -d "$PWD/.build/check.XXXXXXXX")
trap 'rm -rf "$quota_tmp"' EXIT
export TMPDIR="$quota_tmp"

xcrun swiftc -swift-version 6 -module-cache-path "$PWD/.build/swift-cache" \
    Shared/QuotaSnapshot.swift Shared/SampleQuota.swift Shared/SignalWidgetPage.swift \
    App/LocalTool.swift App/ProviderSources.swift \
    App/ClaudeSource.swift App/ProviderRefreshLog.swift App/QuotaRefresh.swift Tests/QuotaChecks.swift \
    -o "$quota_tmp/quota-checks"

"$quota_tmp/quota-checks" "$quota_tmp"
