# Quota AI Architecture

Quota AI is a proposed native macOS menu-bar app and desktop widget for checking how much OpenAI and Claude subscription allowance remains and when each limit resets. It uses the compact, dark **Signal** layout selected in the [HTML mockup](mock/index.html). The first release targets local use on the developer’s Mac, with macOS 14 or later as the proposed minimum. API spending and usage history are outside the first release.

## Components

Use one Xcode project with Swift, SwiftUI, WidgetKit, and Foundation. The project has an app target and a widget extension target. Both compile the shared quota model and snapshot reader. Provider integrations live in the app target. The app runs locally and uses the signed-in provider tools.

```mermaid
flowchart LR
    OpenAI[Codex App Server] --> App[Quota AI menu-bar app]
    Claude[Claude Code] --> App
    App -->|Writes atomically| Snapshot[App Group quota snapshot]
    Snapshot -->|Read by| Widget[WidgetKit desktop widget]
    App -. Requests timeline reload .-> Widget
```

| Component | Responsibility |
| --- | --- |
| Menu-bar app | Owns provider setup, refresh, and the Signal popover. Shows reading status and offers **Refresh Now** and optional **Launch at Login** through `SMAppService.mainApp`. |
| Provider adapters | Read subscription limits from the installed tools and normalize readings, refresh capabilities, and errors. The tools manage authentication. |
| Shared snapshot | Stores the latest normalized quota data as versioned JSON in an Apple App Group. The app owns writes and replaces the file atomically so the extension can read during a refresh. |
| Widget extension | Renders a medium desktop widget from the snapshot. Displays remaining percentages, reset times, freshness, and a **View usage** link for each provider. |

Confirm App Group signing, both widget links, and CLI discovery in a normal Finder launch on the target Mac. [Apple App Groups](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.application-groups) · [WidgetKit interaction targets](https://developer.apple.com/documentation/widgetkit/developing-a-widgetkit-strategy/) · [Login items](https://developer.apple.com/documentation/servicemanagement/smappservice)

## Provider integrations

| Provider | Source and refresh behavior | Dashboard |
| --- | --- | --- |
| OpenAI | Use the installed `codex app-server` with the existing ChatGPT sign-in. Read `account/rateLimits/read` and prefer `rateLimitsByLimitId` when present, with `rateLimits` as the single-bucket fallback. Confirm which allowance each bucket represents against the signed-in dashboard. [Codex App Server](https://learn.chatgpt.com/docs/app-server#6-rate-limits-chatgpt) | [OpenAI usage](https://chatgpt.com/settings/usage?tab=overview) |
| Claude | Check whether Claude Code’s `/usage` can produce a reliable fresh reading while idle without sending a model prompt. The documented fallback is an opt-in Claude Code status-line integration. It provides structured rate-limit fields on supported plans after a model response. The app shows the age of that reading when Claude is idle. [Claude Code commands](https://support.claude.com/en/articles/14553413-claude-code-cheatsheet) · [Status-line rate limits](https://code.claude.com/docs/en/statusline#rate-limit-usage) | [Claude usage](https://claude.ai/settings/usage) |

The Claude integration must preserve any existing user status line and pass only quota fields to Quota AI. Keep credentials, account identifiers, raw tool output, and conversation data out of the shared snapshot and application logs.

## Snapshot contract

| Record | Fields |
| --- | --- |
| Snapshot | Schema version, write time, and a record for each provider. |
| Provider | Stable provider ID, latest refresh status, last successful check time, and reported windows. |
| Quota window | Stable window ID, display label, optional model label, percent remaining, and optional reset timestamp. |

Normalize used percentages to remaining percentages at the adapter boundary. Validate the range and treat a missing reading as unavailable. Derive windows from provider data because plans can omit a five-hour window or expose additional limits. Store reset times as absolute timestamps and format them in the user’s local time zone. Define the static dashboard URLs in shared provider metadata.

## Refresh and display

1. Refresh eligible providers on app launch, wake, and **Refresh Now**. The app coalesces overlapping refreshes, applies a timeout per provider, and serializes snapshot writes while allowing each provider’s result to update independently.
2. Keep the last good reading on transient failures and show when it was checked. Clear the affected reading when sign-out or an account change is detected. For Claude status-line data, **Refresh Now** can pick up a newer cached reading when one exists and reports its actual age.
3. After a successful snapshot write, request a widget timeline reload through `WidgetCenter`. The widget can schedule a timeline entry at a known reset time. Keep the menu bar current as soon as the app has a result. WidgetKit determines when the desktop display reloads. [WidgetKit refresh behavior](https://developer.apple.com/documentation/widgetkit/keeping-a-widget-up-to-date/)
4. When a reset time passes, display **Awaiting Update** until a fresh reading confirms the new allowance. Keep both usage links accessible during stale, pending reset, and sign-in states. Show the percentage or a clear status in text so color is supplementary.

## Implementation and verification

1. Compare the provider readings with the signed-in dashboards on the target Mac. Settle Claude’s refresh capability and capture redacted or synthetic fixtures for the supported configurations. [Issue #4](https://github.com/dave90/quota-ai/issues/4)
2. Build the Signal menu-bar app with sample data. [Issue #5](https://github.com/dave90/quota-ai/issues/5)
3. Implement refresh and the App Group snapshot contract. Verify parsing, absent windows, reset handling, and the last-good-reading policy with fixtures. [Issue #6](https://github.com/dave90/quota-ai/issues/6)
4. Build the medium widget and verify both dashboard links from the macOS desktop. [Issue #7](https://github.com/dave90/quota-ai/issues/7)
5. Check both surfaces against live dashboards on the target Mac. Exercise low quota, offline and stale readings, sign-out, a passed reset, and optional launch at login. [Issue #8](https://github.com/dave90/quota-ai/issues/8)
