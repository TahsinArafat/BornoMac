# Get started with Borno

[Install](#install-borno) · [Find Borno Guide](#find-borno-guide) · [Enable](#enable-borno-and-pick-a-layout) · [Update or roll back](#update-or-roll-back) · [Uninstall](#uninstall-borno)

Borno targets Apple Silicon Macs on **macOS 13 or later**. The two apps do different things:

- **Borno.app** is the keyboard. macOS looks for it in your user’s Input Methods folder.
- **Borno Guide.app** is a standalone reference. You can open it and practice without adding a keyboard.

## Download or build

[Borno 0.4.2 beta 3 (build 15)](https://github.com/TahsinArafat/BornoMac/releases/tag/v0.4.2-beta.3) has two downloads:

- [Installer DMG](https://github.com/TahsinArafat/BornoMac/releases/download/v0.4.2-beta.3/Borno-0.4.2-beta.3-build15-macos-arm64-UNSIGNED.dmg) contains the unsigned package and instructions.
- [Manual ZIP](https://github.com/TahsinArafat/BornoMac/releases/download/v0.4.2-beta.3/Borno-0.4.2-beta.3-build15-macos-arm64-UNSIGNED-MANUAL.zip) contains both apps for manual copying.

If those downloads aren’t listed, use a local build from the [README](../README.md#build-locally). Do not use GitHub’s **Source code** ZIP as an installer; it doesn’t contain runnable apps.

Keep [SHA256SUMS](https://github.com/TahsinArafat/BornoMac/releases/download/v0.4.2-beta.3/SHA256SUMS) with the downloads. In Terminal, run `shasum -a 256 -c SHA256SUMS` in the folder containing both files. If you downloaded just one file, run `shasum -a 256` followed by that filename and compare with its entry.

**The beta is unsigned and unnotarized.** The two apps have local ad-hoc signatures. macOS may block a transferred copy. If it does, stop and use a build made locally from source; don’t disable Gatekeeper, remove quarantine, or grant extra permissions. Manual copying is a different installation route, not a way around macOS security.

## Install Borno

**From the manual ZIP or a source build**

1. Open Finder and press **Shift–Command–G**. Enter `~/Library/Input Methods/`. Create the folder in your home Library if it doesn’t exist.
2. Copy **Borno.app** there. Avoid having a second copy under the system-wide `/Library/Input Methods/` folder. If Borno is already installed, [back it up first](#update-or-roll-back).
3. Open **Borno Guide.app** from wherever you saved it, or keep it in `~/Applications/`. Don’t copy the Guide into Input Methods.

**From the unsigned beta package**

Open the `.pkg` only if you intend to test this beta. If you have the DMG, it contains that same `.pkg`. The package is designed to put **Borno.app** in `~/Library/Input Methods/` and **Borno Guide.app** in your home Applications folder for the current user. It doesn’t enable or select Borno or sign you out. Package contents and destination rules were checked; an actual fresh install, upgrade, and rollback were not part of those checks.

## Find Borno Guide

The beta installer puts **Borno Guide** in your home Applications folder, not in the shared `/Applications/` folder. You don’t have to enable Borno to open the Guide.

1. Switch to **Finder** and press **⇧⌘G (Shift–Command–G)**, or choose **Go → Go to Folder**.
2. Enter `~/Applications/` and press **Return**.
3. Double-click **Borno Guide**.

If you kept the Guide elsewhere after extracting the manual ZIP, open it from that location instead. If Borno is already selected in the macOS Input menu, reopen that menu and choose **Layout Guide…** to see the layout reference without opening the standalone app.

## Enable Borno and pick a layout

1. Open **System Settings → Keyboard**. Under **Text Input**, click **Edit**, then **+**. Choose **Bengali → Borno** and add it.
2. Choose **Borno** from the macOS input menu in the menu bar. If the menu is hidden, open the same **Text Input → Edit** screen and turn on **Show Input menu in menu bar**. See [Apple’s Input menu instructions](https://support.apple.com/guide/mac-help/mchlp1015/mac).
3. Reopen the menu and choose **Typing layout**. Start with **Borno Phonetic** if you’re not sure. In a blank TextEdit document, type `ami bangla` and press Space. Expect **আমি বাংলা**.

For the optional Jatiya vowel shortcuts, choose **National (Jatiya, vowel shortcuts)** instead. Press and release **g**, then press **h** for **আ**. The **National (Jatiya, XKB)** layout keeps its original behavior. [See the shortcut table](NATIONAL-VOWELS.md).

If Borno isn’t listed after copying, save your work and sign out and back in before retrying. [Apple DTS notes that discovery can require a new login](https://developer.apple.com/forums/thread/775526).

## Practice without changing the keyboard

Open **Borno Guide.app**. In **Overview**, choose **Try a sample** to preview **আমি বাংলা** with the Borno engine, or **Browse layouts** to pick another layout. **Set Up** explains installation, activation, and removal.

- For **Borno, Avro, or Khipro**, click a word, vowel, or consonant example. To enter your own Roman keys in the practice field, select **ABC** in macOS first.
- For **Jatiya and Probhat**, click the practice field and type on your physical keyboard. Hold **Shift** or **Right Option** to reach other characters, or choose a modifier layer and click keys on the map. Select the separate **National (Jatiya, vowel shortcuts)** layout to practice the two-key vowels.
- To open the same reference from the installed keyboard, choose **Layout Guide…** in Borno’s input menu or Preferences. These options do not exist in the older 0.4.0 RC1 build.

The Guide’s layout picker changes only what you see in that window. It does not change the installed layout or test that other apps route your keystrokes to Borno.

## Choose or turn off suggestions

With **Borno Phonetic** selected, type `bhalo` in a regular text field and pause. The first row, **ভাল**, shows what you typed. If **ভালো** is offered, select it with the arrow keys, then press **Return** to apply it. **Space** or Return without a selected alternative keeps your spelling. Alternatives won’t appear for every word or in every field.

While you edit the same word, Borno can keep the old rows visible briefly. They cannot be selected, even if the panel is still on screen. The Preview is already current; new rows replace the old ones as soon as they are ready. [Practice the refresh](SUGGESTION-REFRESH.md).

Type `kanna` (**কান্না**) in Borno Phonetic to try an emoji suggestion. To insert 😢, select it and press **Return**, or click its row. Space or ordinary Return keeps the Bengali word. Turn off **Emoji suggestions** in Borno’s input menu to keep word suggestions only.

To turn all suggestions off, open **Borno Preferences…** from Borno’s input menu and turn off **Show offline suggestions in composing layouts**. This doesn’t affect how the layouts convert keys to text. See [how suggestions work](../SUGGESTIONS.md).

**Stable preview and optional memory:** The top row is always labeled **Preview**; `matrrivasha` keeps **মাতৃভাশা** there and offers **মাতৃভাষা** below. In **Borno Preferences… → Remember my word choices on this Mac**, opt in to preselect a dictionary word you explicitly chose when you repeat the exact spelling in that layout. Return accepts the visible highlight; Space keeps your literal. **Forget choices** or turning memory off erases the saved choices.

## Update or roll back

1. Select **ABC** or another keyboard before replacing Borno. Quit Borno Guide if it is open.
2. Move the existing **Borno.app** and, if you plan to replace it, **Borno Guide.app** to a backup folder outside their installed locations. Keep old keyboard copies outside both the user and system Input Methods folders.
3. Install the new copies using the appropriate steps above. If macOS still runs the old version, save your work and sign out and back in. Test with a blank document before discarding your backup.

If you’re rolling back to build 13 or earlier, first choose **National (Jatiya, XKB)** if you are using **National (Jatiya, vowel shortcuts)**. Then switch away from Borno, move the new apps out, and restore your backup to the original locations. Sign out and back in if macOS still loads the newer copy.

## Uninstall Borno

1. Switch to **ABC** or another keyboard. In **System Settings → Keyboard → Text Input → Edit**, select **Borno** and click **−** to remove the input source.
2. Quit **Borno Guide** if it is open.
3. In Finder, move only your installed **Borno.app** to Trash. It is normally in `~/Library/Input Methods/`. If you no longer need the Guide, move the installed **Borno Guide.app** to Trash too. It is normally in `~/Applications/` if you used the `.pkg`, or wherever you placed it manually. Don’t remove the folders themselves or any other keyboard.
4. If Borno still appears in the input menu, save your work and sign out and back in.

If you enabled word-choice memory and want to erase it, select **Forget choices** in Borno Preferences before removal. You don’t need to delete preferences. Leave your backup outside Input Methods if you might want to [restore it](#update-or-roll-back).

## First-key delay

In a blank TextEdit document, switch to Borno and type `ami` immediately. Compare that with typing after a pause. Try the input menu and, if configured, **Ctrl–Space** separately. Note whether the issue is limited to one app, the first use after login, or switching input sources. You can also use the [blank browser fixture](../tests/browser/blank-typing.html). Don’t use private text to reproduce it.

- If only the first key is missed or appears as Latin, macOS may have routed it before Borno received it. Host or callback timing can also be involved. The Guide cannot recover a key that Borno never sees.
- If **every** key is Latin, check that the selected input source is Borno and that **Latin pass-through** isn’t the selected layout. Use a regular text field, not a password field.
- To investigate a reproducible problem, select **Borno → Test diagnostics → Start 45-Second Test Diagnostics**. Use only a blank document and a synthetic sample; then choose **Stop and View Test Diagnostics…** and clear it when done. The trace stays in memory and records fixed event labels and coarse time buckets, not key values or typed text. It stops on secure input and cannot see keys routed elsewhere.

When reporting an issue, include Borno and macOS versions, the app name, whether it only happens after switching, and the expected and observed **sample** output. Don’t include private text or a system-wide log.

## How this compares with Lekho and Bongo

- [Lekho](https://github.com/ARahim3/Lekho) has an Avro-focused welcome window and published macOS releases.
- [Bongo](https://github.com/mehedishakeel/Bongo) has its own cross-platform welcome flow, layout map, and release packages.
- Borno’s companion is a local reference and practice tool. It has its own typing engine and layout variants, keeps your literal spelling unless you choose a suggestion, and does not install or enable Borno for you.

This is a feature comparison, not a speed ranking.
