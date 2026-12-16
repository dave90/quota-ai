# Signal verification on macOS

Run on December 16, 2026 with macOS 27.2.1 and Xcode 26.6. The original live and signing checks used `adf22ad`. The overflow checks use widget commit `77afc8b`, which includes the quota refresh follow-up merged in #9. Commit `54b0bc2` separates the preview and signed widget identities. The signed manual refresh build used `bbdd1bd`.

| Check | Observed result |
| --- | --- |
| App and widget bundle | Debug and Release builds passed. Both contained `SignalWidget.appex`, and `codesign --verify --deep --strict` passed. |
| Quota fixtures | `sh Tests/check.sh` passed on the combined revision. It covers missing and extra windows, independent provider failures, preserved check times, sign-out, account switching, atomic snapshot replacement, reset transitions, and Claude manual refresh with cached fallback. |
| Signal layout | The SwiftUI sample renders cover current, low, stale, offline, reset, sign-in, missing and extra windows. The overflow fixture contains seven OpenAI windows and two Claude windows. The four medium widget renders cover every OpenAI window, and each page shows both Claude allowances. The confirmed-reset render showed 100% in place of **Awaiting Update**. |
| Page navigation and link routing | The fixtures verify window coverage, clamping when fewer windows are reported, and the two recognized usage routes. The built extension contains the paging intent metadata. The developer clicked both desktop widget usage links and confirmed that each opened the matching provider’s usage settings. The live accounts fit on one page. The fixtures and renders cover the overflow pages and arrow states. |
| OpenAI comparison | The live weekly window in the snapshot from the 14:28 CET manual refresh matched the reloaded signed-in dashboard’s remaining percentage and reset countdown at the dashboard’s displayed precision. |
| Claude comparison | Before manual `/usage` support, the reloaded dashboard showed a newer session reset and more weekly usage than the saved status-line sample. After the live refresh on `bbdd1bd`, the developer confirmed that the current quota readings matched the dashboards at their displayed precision. |
| Dashboard destinations | Both configured usage destinations opened usable signed-in settings in Chrome. The OpenAI URL originally listed in #7 redirected to the ChatGPT home page on this account. |
| Signed App Group writes | The Apple Development–signed paging build (`14d0115`) passed `codesign --verify --deep --strict`. Launching it from Finder at 13:55 CET fetched one OpenAI window, read two Claude windows and logged `snapshot shared` for both providers. |
| Widget registration and desktop placement | The developer added the medium widget. It displayed **Reading unavailable** even though the App Group snapshot contained both providers. The WidgetKit archive used the dashboard URLs from an older Xcode build registered under the same widget identifier. After removing stale registrations, WidgetKit selected the signed build but timed out during sandbox initialization before returning a placeholder or timeline. |
| Separate widget identities | The default build embeds `com.dave90.quota-ai.preview.signal-widget`. The Apple Development–signed Release build embeds `com.dave90.quota-ai.signal-widget`, with its own sandbox container and a usage URL scheme shared by the signed widget and host. The signed build passed strict signature verification, macOS registered the new extension, and the host wrote both readings on its 14:27 CET launch. |
| Native desktop delivery | The developer added the new medium widget and confirmed live quota values for both providers. After the app shared new readings at 14:28:49 CET, WidgetKit reported a successful reload with five timeline entries at 14:28:51 CET. The 15:07 manual refresh requested another reload. WidgetKit recorded a six-entry timeline at 15:08:38 CET, 81 seconds after the later provider write. |
| Native manual refresh | The developer clicked **Refresh Now** on the signed `bbdd1bd` build at 15:07 CET. The refresh log recorded `Claude \| Fetched 2 windows` at 15:07:16 and `OpenAI \| Fetched 1 window` at 15:07:17. Both entries logged `snapshot shared`, and the stored provider check times matched. The compiled Claude adapter also verified that the following automatic refresh reused the live reading and its timestamp. |
| Native popover links | The developer clicked the OpenAI and Claude usage links in the running signed app. Both opened the matching signed-in usage settings. |
| Wake refresh | The developer put the Mac to sleep and woke it. `pmset -g log` recorded the display turning back on at 15:11:43 CET. The same app process logged two cached Claude windows at 15:11:45 and one live OpenAI window at 15:11:46. Both writes reported `snapshot shared`. |
| Launch at Login | `sfltool dumpbtm` listed the signed `com.dave90.quota-ai` build with `enabled` and `allowed` dispositions. The developer asked to skip signing out and back in, so automatic launch on a subsequent sign-in remains unverified. [Apple Service Management](https://developer.apple.com/documentation/servicemanagement/smappservice/register()) |

## Reproduce the local checks

```sh
sh Tests/check.sh
sh Tests/render-samples.sh
for quota_configuration in Debug Release; do
    xcodebuild -project QuotaAI.xcodeproj -scheme 'Quota AI' \
        -configuration "$quota_configuration" -destination 'platform=macOS' \
        -derivedDataPath .build/Verify build
    quota_bundle=".build/Verify/Build/Products/$quota_configuration/Quota AI.app"
    codesign --verify --deep --strict "$quota_bundle"
    test -d "$quota_bundle/Contents/PlugIns/SignalWidget.appex"
done
```

Open the directory printed by the renderer to compare the popover and 329 × 155 point widget canvases. Review `extra-widget-page-1.png` through `extra-widget-page-4.png` to see every reported window. Compare `reset-widget.png` with `confirmed-reset-widget.png` and check the corresponding popover images. The renderer uses a sample refresh to produce the confirmed reset. `ImageRenderer` captures SwiftUI layout and text, and macOS native controls such as links may appear as placeholders. Use the interactive checks below for control activation.

## Complete the signed desktop run

1. Check `security find-identity -v -p codesigning` for a valid Apple Development identity and follow the [shared widget storage setup](../README.md#enable-shared-widget-storage). Run the signed app and add the medium widget from **Edit Widgets**. Check the refresh log for `snapshot shared` for each provider and wait for WidgetKit to display the updated snapshot.
2. In the live app, click **Refresh Now**. Check the log for fresh readings for both providers, then compare the windows, percentage and reset on the popover and widget with the same account and workspace in the usage dashboards. Claude’s dashboard shows percentage used. Subtract it from 100 and compare with the app’s remaining percentage. Record the observation times and allow for the dashboard’s displayed rounding and WidgetKit’s delivery delay.
3. Use the `low`, `stale`, `offline` and `sign-in` app samples and matching widget previews to check the visible states. Confirm a low value has both a percentage and warning color. Confirm stale or offline readings keep their values and check time. Confirm sign-in replaces quota figures for the affected provider and both usage links are available.
4. Use `--sample reset` and click **Refresh Now** to check **Awaiting Update** and the replacement allowance. For a live widget, record a real upcoming reset, wait for the timeline transition, then obtain a new provider reading. Confirm that the refreshed app and widget show the new allowance only after it is reported.
5. From each live surface, open both usage links and confirm the destination. Put the Mac to sleep and wake it without quitting the app or clicking **Refresh Now**. Compare `pmset -g log` with the provider refresh log. In the signed app, enable **Launch at Login** and complete any macOS approval, then run `sfltool dumpbtm` and find the entry for the signed app with `enabled` and `allowed` dispositions. When a sign-out is practical, quit Quota AI, sign out and back in, and confirm the menu item appears without launching the app manually. Restore the previous login item setting after testing.
6. When a live account reports more than two windows, use the widget’s page arrows in both directions. Verify the first and last page indicators, all percentages and resets, and both links on the last page. If the active accounts report only one page, use the four `extra` widget previews to confirm layout and record the device paging check as pending.

Record the tested revision, macOS version, provider check times and interval between snapshot writes and widget display. WidgetKit controls delivery timing. Keep account identifiers and raw provider output out of shared evidence.

When testing builds side by side, choose **Quota AI** for the signed widget. **Quota AI Preview** is the default development build. Inspect the signed widget registration with `pluginkit -m -A -D -v -i com.dave90.quota-ai.signal-widget` if the gallery lists an earlier copy or the wrong build appears.
