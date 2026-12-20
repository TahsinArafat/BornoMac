# README screenshots

These are offscreen captures of Borno's own AppKit views, not captures of a user's desktop. They contain only synthetic examples. The light and dark pairs are alternate appearances of the same view.

- **Guide:** `guide-phonetic-light.png` and `guide-phonetic-dark.png` from the native Guide test. It opens the actual Guide view and shows the engine-backed `ami bangla` example with the bundled Bornomala font.
- **Suggestions:** `candidates-emoji-light.png` and `candidates-emoji-dark.png` from the native controller test. The production candidate view is presented with fixture rows for ফুল, including four word alternatives and one highlighted emoji. Actual matches for a typed word may vary.

The beta screenshots use the view, engine, resources, and fixture sources from [the published 0.4.1 beta 1 tag](https://github.com/TahsinArafat/BornoMac/tree/v0.4.1-beta.1), checked byte-for-byte. To reproduce them on Apple Silicon:

```sh
make BUILD="$PWD/build/docs-visuals" guide-test controller-test
```

The renders are created under that build directory's `previews/`. The two Guide PNGs are reduced to at most 1200 pixels wide for the README; the suggestions PNGs retain their original 612-pixel width. Non-display metadata was removed. No interface elements were composited or re-created.

## Development preview

`borno-fixed-practice-development.png` is the National light render from the build 11 Guide test. The fixture sends `f h Shift–Q Shift–V h` as synthetic physical key events to the real practice editor, producing বাংলা. It is a local development preview, not a feature in the beta 1 download or proof of typing in an external app. It was also resized to 1200 pixels and stripped of non-display metadata.

`borno-choice-memory-light.png` and `borno-choice-memory-dark.png` were
rendered offscreen by the Mac controller test with the synthetic
`matrrivasha` → **মাতৃভাশা** / **মাতৃভাষা** fixture. They show the panel
used in 0.4.2 beta 1, not a screenshot of a user's document.

## National vowel shortcuts in 0.4.2 beta 2

`borno-national-vowels-light.png` and `borno-national-vowels-dark.png` use the `guide-national-vowels-*.png` renders from the build 14 Guide tests. Synthetic key presses put **আ ই ঈ** in the practice field. Non-display metadata was removed; pixels were not edited. These are not screenshots of another app or a user’s desktop.

## Suggestion refresh in 0.4.2 Beta 3

`borno-suggestion-refresh-light.png` and `borno-suggestion-refresh-dark.png` use the `candidate-refresh-*-02-refreshing.png` renders from the build 15 controller tests. The synthetic new Preview is **ভালবাস**, with earlier text still drawn below it while the controls are inactive. Pixels were not edited; non-display metadata was removed.
