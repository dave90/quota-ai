# Signal verification on macOS

Run on December 16, 2026 with macOS 27.2.1 and Xcode 26.6. The original live and signing checks used `adf22ad`. The overflow checks use widget commit `77afc8b`, which includes the quota refresh follow-up merged in #9. Commit `54b0bc2` separates the preview and signed widget identities.

| Check | Observed result |
| --- | --- |
| App and widget bundle | Debug and Release builds passed. Both contained `SignalWidget.appex`, and `codesign --verify --deep --strict` passed. |
| Quota fixtures | `sh Tests/check.sh` passed. It covers missing and extra windows, independent provider failures, preserved check times, sign-out, account switching, atomic snapshot replacement and reset transitions. |
| Signal layout | The SwiftUI sample renders cover current, low, stale, offline, reset, sign-in, missing and extra windows. The overflow fixture contains seven OpenAI windows and two Claude windows. The four medium widget renders cover every OpenAI window, and each page shows both Claude allowances. The confirmed-reset render showed 100% in place of **Awaiting Update**. |
| Page navigation and link routing | The fixtures verify window coverage, clamping when fewer windows are reported, and the two recognized usage routes. The built extension contains the paging intent metadata. The developer clicked both desktop widget usage links and confirmed that each opened the matching provider’s usage settings. The live accounts fit on one page. The fixtures and renders cover the overflow pages and arrow states. |
| OpenAI comparison | A live read through the app’s Codex adapter returned one weekly window. Its remaining percentage matched the reloaded signed-in browser dashboard. Its reset time matched the dashboard countdown at the dashboard’s displayed precision. |
| Claude comparison | The app’s Claude adapter returned both cached windows and preserved the earlier observation time. Their reset times matched the signed-in browser dashboard. Both displayed usage percentages in the browser were one percentage point higher than the older capture. The capture remains the source for the timestamped fallback. |
| Dashboard destinations | Both configured usage destinations opened usable signed-in settings in Chrome. The OpenAI URL originally listed in #7 redirected to the ChatGPT home page on this account. |
| Signed App Group writes | The Apple Development–signed paging build (`14d0115`) passed `codesign --verify --deep --strict`. Launching it from Finder at 13:55 CET fetched one OpenAI window, read two Claude windows and logged `snapshot shared` for both providers. |
| Widget registration and desktop placement | The developer added the medium widget. It displayed **Reading unavailable** even though the App Group snapshot contained both providers. The WidgetKit archive used the dashboard URLs from an older Xcode build registered under the same widget identifier. After removing stale registrations, WidgetKit selected the signed build but timed out during sandbox initialization before returning a placeholder or timeline. |
| Separate widget identities | The default build embeds `com.dave90.quota-ai.preview.signal-widget`. The Apple Development–signed Release build embeds `com.dave90.quota-ai.signal-widget`, with its own sandbox container and a usage URL scheme shared by the signed widget and host. The signed build passed strict signature verification, macOS registered the new extension, and the host wrote both readings on its 14:27 CET launch. |
| Native desktop delivery | The developer added the new medium widget and confirmed live quota values for both providers. After the app shared new readings at 14:28:49 CET, WidgetKit reported a successful reload with five timeline entries at 14:28:51 CET. |
| Native manual refresh | The developer clicked **Refresh Now**. The refresh log recorded a live OpenAI read and two Claude windows from the same saved status-line sample. Claude’s displayed check time stayed at 09:39 CET, the sample’s observation time. This Mac’s user-level Claude Code settings lacked a status-line configuration at the time of testing. |
| Native checks still pending | Desktop automation could launch the app from Finder. The native menu-bar popover links, wake refresh, and **Launch at Login** still need verification. |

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
2. In the live app, click **Refresh Now**. Compare each provider’s windows, percentage and reset on the popover and widget with the same account and workspace in the usage dashboards. Claude’s dashboard shows percentage used. Convert it to remaining and record the status-line observation time alongside it. If the capture is old, make one normal Claude Code request with the documented status line enabled and refresh again.
3. Use the `low`, `stale`, `offline` and `sign-in` app samples and matching widget previews to check the visible states. Confirm a low value has both a percentage and warning color. Confirm stale or offline readings keep their values and check time. Confirm sign-in replaces quota figures for the affected provider and both usage links are available.
4. Use `--sample reset` and click **Refresh Now** to check **Awaiting Update** and the replacement allowance. For a live widget, record a real upcoming reset, wait for the timeline transition, then obtain a new provider reading. Confirm that the refreshed app and widget show the new allowance only after it is reported.
5. From each live surface, open both usage links and confirm the destination. Put the Mac to sleep and wake it, then check for fresh provider entries in the log. In the live signed app, enable **Launch at Login**, complete any macOS approval, and confirm the menu item appears after the next sign-in. Restore the previous login item setting after the check.
6. When a live account reports more than two windows, use the widget’s page arrows in both directions. Verify the first and last page indicators, all percentages and resets, and both links on the last page. If the active accounts report only one page, use the four `extra` widget previews to confirm layout and record the device paging check as pending.

Record the tested revision, macOS version, provider check times and interval between snapshot writes and widget display. WidgetKit controls delivery timing. Keep account identifiers and raw provider output out of shared evidence.

When testing builds side by side, choose **Quota AI** for the signed widget. **Quota AI Preview** is the default development build. Inspect the signed widget registration with `pluginkit -m -A -D -v -i com.dave90.quota-ai.signal-widget` if the gallery lists an earlier copy or the wrong build appears.
