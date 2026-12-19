# Borno: setup and troubleshooting

## Install or update

Use a **local build** from this checkout on Apple Silicon. The current installer status is listed in the [README](../README.md#install-status).

1. **Keep your old copy.** If updating, switch to ABC, then move the old **Borno.app** to a backup location outside both Input Methods folders.
2. **Copy only the input method.** In Finder press **Shift–Command–G**, enter `~/Library/Input Methods/`, and copy in **Borno.app**. Create the folder if needed. Avoid duplicate copies in the user and system Input Methods folders. The optional **Borno Guide.app** can stay in your build folder or Applications; it does not need to be installed as a keyboard.
3. **Add and select Borno.** Open **System Settings → Keyboard → Text Input → Edit**, click **+**, choose **Bengali → Borno**, and select it from the menu bar input menu. If it is missing, save your work and sign out and back in before trying again; [Apple DTS documents the discovery limitation](https://developer.apple.com/forums/thread/775526).
4. **Try a blank document.** Choose **Typing layout → Borno Phonetic**, type `ami bangla`, then press Space. You should get **আমি বাংলা**. For the guide build, choose **Layout Guide…** in the input menu, use the shortcut in Preferences, or launch the standalone guide without selecting Borno.

**Rollback:** switch to ABC, move the new **Borno.app** out of Input Methods, and copy your backup to the original location. Sign out and back in if macOS still runs the other version. To remove Borno, switch away, remove the input source in Keyboard settings and then remove the copy you installed. Do not bypass Gatekeeper, strip quarantine, or grant Accessibility or Input Monitoring permissions to make Borno work. If a transferred copy is blocked, build locally from source instead.

## First-key delay

Switch to Borno and try `ami` right away in a new, blank TextEdit document. Wait a moment and try it again in that same field. Then compare two switches in the same field: choose Borno manually from the macOS input menu, then try Ctrl+Space if it is configured as your input-source shortcut. Confirm Borno is selected each time and type the same synthetic word immediately. Note whether the issue happens only with the shortcut, on first use after login, on ordinary switching, or in one app. For app comparisons, use the [blank browser fixture](../tests/browser/blank-typing.html) or a fresh editor tab. Never reproduce with private text.

- If only the first key is missed or comes through as Latin, macOS may have routed that key before Borno received it. A delayed callback or host readiness can also be involved. The guide cannot recover a key it did not receive.
- If **every** key is Latin, check the menu’s selected input source and whether **Latin · macOS pass-through** is active. Use a regular text field, not a password field.
- If you want to help isolate the issue, use **Borno → Test diagnostics → Start 45-Second Test Diagnostics**, reproduce in a blank document, then select **Stop and View Test Diagnostics…**. The optional in-memory trace shows fixed callback/disposition labels and coarse time buckets, not which keys or text you typed. It stops before processing secure-input events and cannot see events sent elsewhere. Clear it from the diagnostics menu when done.

If reporting an issue, record the Borno and macOS versions, the app where it occurred, whether the same blank test works when warm, and the expected vs. observed text for the synthetic example. Do not attach personal text or a system-wide log.

## How this compares with Lekho and Bongo

| Project | What its own docs show | What to expect from Borno |
| --- | --- | --- |
| [Lekho](https://github.com/ARahim3/Lekho) | Avro-focused native UI for typing modes and candidate appearance; [published installer releases](https://github.com/ARahim3/Lekho/releases). | Six typing options, including its own Borno Phonetic profile. Borno does not automatically correct words or offer the same typography controls. A public signed/notarized installer is not part of Borno’s local test build. |
| [Bongo](https://github.com/mehedishakeel/Bongo#screenshots) | Welcome/setup screen, searchable visual guide and practice, cross-platform settings, and [versioned macOS downloads](https://github.com/mehedishakeel/Bongo/releases). Bongo calls its National variant **National (Bijoy)** in its release notes. | Borno’s guide build adds standalone onboarding, the input-menu guide, modifier-layer maps, and local practice. It is not a one-click installer. **National (Jatiya, XKB)** is a different positional variant. |

This is a comparison of documented features and distribution, not a speed ranking. Neither native preview nor a warm microbenchmark establishes which keyboard starts faster in your apps.
