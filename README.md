# Quota AI

Quota AI shows OpenAI and Claude subscription quotas in a macOS menu-bar popover and a medium desktop widget. It uses the Signal layout from the [design mockup](mock/index.html) and targets macOS 14 or later.

## Run locally

Open [QuotaAI.xcodeproj](QuotaAI.xcodeproj) in Xcode, select the **Quota AI** scheme and **My Mac**, then run. Open **Quota AI** from the menu bar. The default build can run the popover with local or sample data. To select a sample, add two launch arguments in **Product → Scheme → Edit Scheme → Run → Arguments**. Use `--sample` followed by `current`, `low`, `stale`, `offline`, `reset`, `sign-in`, `missing`, or `extra`. The SwiftUI previews cover the same states for both surfaces. In the `reset` sample, **Refresh Now** simulates a new 100% allowance.

### Enable shared widget storage

The default unsigned build uses a separate app and widget identity for previews. To build the desktop widget, sign both targets with the same Apple Developer Team and set `QUOTA_BUNDLE_ID` to `com.dave90.quota-ai`. Set `QUOTA_ENTITLEMENTS` to `Shared/QuotaGroup.entitlements` and `QUOTA_APP_GROUP` to your Team ID followed by `.com.dave90.quota-ai`, for example `ABCDE12345.com.dave90.quota-ai`. These user-defined build settings can be set on the project or supplied to `xcodebuild`. Select **Automatically manage signing** and your Team on both targets and use the **Apple Development** signing identity. The Team ID prefix lets macOS authorize the local App Group. [Apple App Group signing](https://developer.apple.com/documentation/xcode/accessing-app-group-containers)

To build from the command line with an existing Apple Development identity, replace `ABCDE12345` with your Team ID and run this from the repository root.

```sh
quota_team=ABCDE12345
xcodebuild -project QuotaAI.xcodeproj -scheme 'Quota AI' \
    -configuration Release -destination 'platform=macOS' -derivedDataPath .build/Signed \
    CODE_SIGN_STYLE=Manual 'CODE_SIGN_IDENTITY=Apple Development' \
    DEVELOPMENT_TEAM="$quota_team" QUOTA_BUNDLE_ID=com.dave90.quota-ai \
    QUOTA_ENTITLEMENTS=Shared/QuotaGroup.entitlements \
    QUOTA_APP_GROUP="$quota_team.com.dave90.quota-ai" build
open '.build/Signed/Build/Products/Release/Quota AI.app'
```

Run the signed build once, then choose **Edit Widgets** on the desktop and add the medium **Quota AI** widget. The app writes on launch, wake, and **Refresh Now**. WidgetKit schedules the desktop refresh. When a quota reset passes, both surfaces show **Awaiting Update** until a provider reports the new window. Use the widget’s page arrows when a provider reports more than two windows. Each page keeps both usage links visible. [WidgetKit refresh behavior](https://developer.apple.com/documentation/widgetkit/keeping-a-widget-up-to-date/)

## Refresh log

Quota AI appends one line per provider to `~/Library/Logs/Quota AI/refresh.log` on launch, wake, and **Refresh Now**. Each line records the refresh outcome, the number of available quota windows, and whether the widget snapshot was shared. If the widget shows **App Group sharing unavailable**, check the signing setup above.

## Provider setup

**OpenAI** uses the installed Codex CLI with a ChatGPT sign-in. It reads App Server quota buckets under the active Codex account and workspace. The app looks for Codex and Claude Code under `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin`, `/usr/bin`, and the inherited `PATH`. [Codex App Server quota protocol](https://learn.chatgpt.com/docs/app-server#6-rate-limits-chatgpt)

**Claude** uses the installed Claude Code CLI with a Claude subscription sign-in. **Refresh Now** runs Claude Code’s `/usage` command, saves the reported session and weekly windows, and updates the widget snapshot. `/usage` is a local CLI command that can retrieve quota data without a model turn. If the check fails, Quota AI keeps the last saved reading with its original timestamp. Launch and wake refreshes read the saved Claude snapshot. [Claude Code commands](https://code.claude.com/docs/en/commands)

The optional Claude Code status-line integration also captures quota windows during normal Claude Code activity. Claude Code reports those windows after a model response. The capture records when it first sees a changed sample. [Claude Code status-line limits](https://code.claude.com/docs/en/statusline#rate-limit-usage)

With `jq` available, add the following to your existing status-line script immediately after it reads stdin into `input`. Set `quota_ai` to the actual app executable path. Keep the rest of the script and its output as usual. If you are creating a status line, make a shell script with `input=$(cat)` followed by this snippet, then point the Claude Code `statusLine.command` setting at that script. [Claude Code status-line configuration](https://code.claude.com/docs/en/statusline#manually-configure-a-status-line)

~~~sh
quota_ai="/Applications/Quota AI.app/Contents/MacOS/Quota AI"
if [ -x "$quota_ai" ]; then
    printf '%s\n' "$input" |
        jq -c '
            def quota: if . == null then null else {used_percentage, resets_at} end;
            {rate_limits: {
                five_hour: (.rate_limits.five_hour | quota),
                seven_day: (.rate_limits.seven_day | quota)
            }}' |
        "$quota_ai" --capture-claude-status-line
fi
~~~

Quota AI keeps account fingerprints in local app or capture storage for matching readings with the active account. The shared snapshot carries normalized quotas and freshness timestamps.

## Verify

Run `sh Tests/check.sh` to check the synthetic provider fixtures, manual Claude refresh, missing and extra windows, reset transitions, last-good readings, sign-out, and snapshot replacement. See the [macOS verification results and runbook](Tests/VERIFICATION.md) for the checks that require the desktop and signed App Group.
