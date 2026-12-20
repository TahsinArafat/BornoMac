# Borno 0.4.2 build 15: suggestion refresh test

This is a **local Apple Silicon test build** for macOS 13 or later. It does not replace the GitHub beta. The apps use ad-hoc signatures and are not notarized. If macOS blocks them, stop. Do not change macOS security settings. Nothing is installed or enabled by opening the ZIP.

## Try the refresh

1. Back up your current Borno and follow [the manual setup and rollback steps](START-HERE.md) if you want to try this in another app. Switch to **ABC** and quit any old copy of the Guide before replacing either app.
2. In a blank document, select **Borno → Typing layout → Borno Phonetic**. If you don't see suggestions, turn on **Show offline suggestions in composing layouts** in **Borno Preferences…**.
3. Type **bhalo** and wait for suggestions. Add **b**, **a**, then **s**. The literal changes immediately in the first **Preview** row. While Borno finds new matches, the old rows may stay put briefly, but are not choices. A longer refresh shows **Updating suggestions…** under the same rows. When the new matches arrive they replace the old rows together. A result with no matches settles to the preview.
4. To test a normal commit, type **bhalo**, let suggestions appear, then add **b** and immediately press **Space** or **Return** without deliberately choosing a fresh suggestion. Neither key can use a row from the old word. Space also inserts a space. Ordinary Return keeps the literal. If you have enabled word-choice memory and the current word already has a visibly highlighted fresh match, Return can still accept that match.
5. In a blank document with two fields, start a word and switch fields, press **Escape**, or toggle suggestions off. A list from the abandoned word must not stay open or reappear.

The local automated checks exercise the native panel in light and dark mode and the host bridge with synthetic AppKit fields. They do not prove the behavior of a live macOS input session or every editor.

**Roll back:** switch to **ABC**, move the test apps out of their installation folders, and restore your backup. If macOS continues to use the previous running version, save your work and sign out and back in.
