# Borno 0.4.2 beta 2 (build 14)

For Apple Silicon Macs running macOS 13 or later. [Beta 1 remains available](https://github.com/TahsinArafat/BornoMac/releases/tag/v0.4.2-beta.1).

## What changed

- A separate **National (Jatiya, vowel shortcuts)** mode adds nine two-key sequences from the 2006 National Keyboard Users Guide. Press and release **g**, then press **h**, **d**, or **Shift+d** for **আ**, **ই**, or **ঈ**. An ordinary **g** still gives the hasanta, and consonant sequences such as **j, g, k** still type **ক্ত**.
- Your existing **National (Jatiya, XKB)** selection does not change. Choose the new mode under **Typing layout** in the macOS Input menu or **Borno Preferences…**. To try it without enabling the keyboard, open **Borno Guide → Layouts → National (Jatiya, vowel shortcuts)** and click the practice field.
- The other layouts, including **Avro Phonetic**, are unchanged. See the [full shortcut table](https://github.com/TahsinArafat/BornoMac/blob/v0.4.2-beta.2/docs/NATIONAL-VOWELS.md). This is support for the documented shortcuts, not a claim of full BDS 1738:2018 compliance.

## Download, install, or roll back

Choose the [DMG installer](https://github.com/TahsinArafat/BornoMac/releases/download/v0.4.2-beta.2/Borno-0.4.2-beta.2-build14-macos-arm64-UNSIGNED.dmg) or the [manual ZIP](https://github.com/TahsinArafat/BornoMac/releases/download/v0.4.2-beta.2/Borno-0.4.2-beta.2-build14-macos-arm64-UNSIGNED-MANUAL.zip). Both include **Borno** and **Borno Guide**. If you are updating, switch to **ABC**, quit the Guide, and back up both apps before replacing them. The installer keeps the Guide in your home Applications folder, not shared Applications. If rolling back to Beta 1, first change from the new mode back to **National (Jatiya, XKB)**.

This is an **unsigned, unnotarized prerelease**. If macOS blocks the download, stop rather than bypassing its security protections. Native typing tests and package checks passed; a fresh installation and installed typing across apps were not tested. The intermittent first-key delay after switching input sources is not fixed by this release.

[Install, uninstall, and rollback guide](https://github.com/TahsinArafat/BornoMac/blob/v0.4.2-beta.2/docs/START-HERE.md) · [Exact source and build instructions](https://github.com/TahsinArafat/BornoMac/tree/v0.4.2-beta.2) · [SHA-256 checksums](https://github.com/TahsinArafat/BornoMac/releases/download/v0.4.2-beta.2/SHA256SUMS)
