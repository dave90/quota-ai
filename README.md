# Quota AI

Quota AI shows how much of your OpenAI Codex and Claude Code subscription quota is left and when it resets. Check it from the macOS menu bar or keep both providers visible in a medium desktop widget.

<img src="docs/screenshots/menu-bar.png" alt="Quota AI menu-bar popover with both providers and the Refresh Now button" width="390"> <img src="docs/screenshots/desktop-widget.png" alt="Medium Quota AI widget showing remaining quota and reset times for both providers" width="329">

Screenshots use sample data.

## What you need

- macOS 14 or later and Xcode with Swift 6 support.
- An **Apple Development** signing certificate and your Team ID. Create a certificate in **Xcode → Settings → Accounts → Manage Certificates**. Find the Team ID in **Membership details** in your Apple developer account. [Apple Team ID](https://developer.apple.com/help/glossary/team-id/)
- For OpenAI quotas, install the Codex CLI and run `codex login` to sign in with ChatGPT. [Codex CLI setup](https://learn.chatgpt.com/docs/codex/cli#install-codex)
- For Claude quotas, install the Claude Code CLI and run `claude auth login` to sign in with a Claude subscription. [Claude Code setup](https://code.claude.com/docs/en/setup#install-claude-code)

## Build and install

1. Open a terminal in the repository and run the build script with your Team ID in place of `ABCDE12345`.

   ```sh
   sh scripts/build-widget.sh ABCDE12345
   ```

   The script builds and signs **Quota AI.app** and its embedded widget, then verifies the signature.

2. Reveal the built app in Finder.

   ```sh
   open -R '.build/Signed/Build/Products/Release/Quota AI.app'
   ```

3. Copy **Quota AI.app** into **Applications** and open it. Click the Quota AI menu-bar icon and choose **Refresh Now** to load your quotas.
4. Control-click the desktop wallpaper, choose **Edit Widgets**, and search for **Quota AI**. Add the medium **Quota AI** widget and click **Done**. [Apple’s guide to desktop widgets](https://support.apple.com/guide/mac-help/add-and-customize-widgets-mchl52be5da5/mac)

## Use Quota AI

- Click **Refresh Now** in the menu bar to fetch both providers’ current usage. Claude uses the CLI’s `/usage` command without a model turn. On launch and wake, Quota AI checks OpenAI and reuses the latest saved Claude reading.
- Click **View usage** beside either provider to open its usage settings. Use the widget arrows when more quota windows are available.
- Turn on **Launch at Login** in the popover to start Quota AI when you sign in to macOS.

The widget updates on macOS’s schedule. If it shows **Reading unavailable**, open the signed app from **Applications**, click **Refresh Now**, and give macOS a moment to update the widget. After a quota window expires, **Awaiting Update** stays visible until the provider reports the new allowance.
