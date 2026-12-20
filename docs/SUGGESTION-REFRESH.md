# Try smoother suggestions in Borno

Introduced in **Borno 0.4.2 Beta 3 (build 15)**. This is a change to the suggestion panel, not to the Bangla typing rules or the available layouts.

1. [Install or update Borno](START-HERE.md#install-borno) and select **Borno Phonetic** under **Typing layout**. In **Borno Preferences…**, make sure **Show offline suggestions in composing layouts** is enabled.
2. In a blank document, type **bhalo** and wait for suggestions. Add **b**, **a**, then **s**. The **Preview** updates immediately. If Borno is still looking up the new word, the old rows can stay visible briefly without moving the panel. They are not choices. A longer wait says **Updating suggestions…**. The new matches replace the old rows together. If there are none, the panel settles to what you typed and any exact emoji.
3. To check an ordinary commit, type **bhalo**, let suggestions appear, then add **b** and immediately press **Space**. It keeps the current spelling and adds a space. **Return** without a current selection also keeps the literal; it cannot choose an old row. Optional word-choice memory still works if a fresh suggestion for the exact spelling is visibly marked **Remembered**.
4. Start a word and switch fields, press **Escape**, or turn suggestions off. A list from the abandoned word should not stay on screen or reappear.

The older rows never get used for a different editing field, word, or reading, and cannot be activated by click, arrow or VoiceOver during a refresh. They are held only briefly while Borno can still verify the same editing location. A lost location, unavailable lookup, or slow lookup clears the old rows rather than leaving stale choices.

The automated checks use native synthetic fields and check both light and dark appearances. They do not prove how every app routes typing to an installed keyboard.

[Update, uninstall, or roll back](START-HERE.md#update-or-roll-back)
