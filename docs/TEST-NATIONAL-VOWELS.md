# Borno 0.4.2 (build 14): National vowel shortcuts

This is a local Apple Silicon test, not the published Borno 0.4.2 Beta 1
(build 13). It does not install or enable anything by itself. The two app
bundles are ad hoc signed, not notarized. If macOS blocks them, stop rather
than bypassing system protections.

**Try without installing:** open **Borno Guide.app**, then **Layouts →
National (Jatiya, vowel shortcuts)**. Click the practice field. Press
**g**, release it, then press **h**, **d**, or **Shift+d** to get **আ**, **ই**,
or **ঈ**. You can also click the Base G keycap, then the target keycap. For
Shift+D, select the Shift keycap layer after the G key.

**Try in another app:** follow START-HERE.md for the manual copy/rollback
steps. In the macOS input menu select Borno, reopen the menu, and choose
**Typing layout → National (Jatiya, vowel shortcuts)**. Or use the layout
picker in **Borno Preferences**. Existing **National (Jatiya, XKB)**
selections do not switch on their own. Before rolling back to build 13, choose
**National (Jatiya, XKB)** again; build 13 does not recognize the new mode.

| Vowel | Sequence |
| --- | --- |
| অ | Shift+h |
| আ | g then h |
| ই | g then d |
| ঈ | g then Shift+d |
| উ | g then s |
| ঊ | g then Shift+s |
| ঋ | g then a |
| এ | g then c |
| ঐ | g then Shift+c |
| ও | g then x |
| ঔ | Right Option+Shift+x |

The nine g sequences are from the [BCC 2006 National Keyboard Users Guide,
PDF page 27](https://www.barisalboard.gov.bd/webroot/interactive_noticephoto/100742-96913342.pdf#page=27).
This is not a new full Jatiya/BSTI layout or a BDS 1738:2018 compliance claim.
The positional layers and direct Right Option vowels still work in both
National modes. The guide does not list g then Shift+x for ঔ, so that
sequence remains the literal hasanta and vowel sign.

An isolated g still gives the hasanta (্). Use a consonant, g, then
another consonant for normal conjuncts (e.g. j, g, k gives ক্ত). While g
is pending, Backspace or Escape cancels only its mark; ordinary Space,
Return, Tab and navigation still reach the app. No suggestion panel or
memory runs in either fixed National layout.

CLI: `cargo run --offline -q -p borno-core -- --layout national-vowels "gh gd gD"`
prints **আ ই ঈ**. The existing `--layout national` still produces the
separate marks. In the CLI, uppercase means Shift and Right Option
chords require the Guide or installed input method.
