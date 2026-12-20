# README screenshots

These are offscreen captures of Borno's own AppKit views, not captures of a user's desktop. They contain only synthetic examples. The light and dark pairs are alternate appearances of the same view.

- **Guide:** `guide-phonetic-light.png` and `guide-phonetic-dark.png` from the native Guide test. It opens the actual Guide view and shows the engine-backed `ami bangla` example with the bundled Bornomala font.
- **Suggestions:** `candidates-emoji-light.png` and `candidates-emoji-dark.png` from the native controller test. The production candidate view is presented with fixture rows for ফুল, including four word alternatives and one highlighted emoji. Actual matches for a typed word may vary.

The source snapshot is `3b5c9bfe3d0ba7e90b43cb5eb662f43996996bb4`, the macOS beta 1 (0.4.1 build 10) UI. To reproduce the fixtures on Apple Silicon:

```sh
make BUILD="$PWD/build/docs-visuals" guide-test controller-test
```

The renders are created under that build directory's `previews/`. The two Guide PNGs are reduced to at most 1200 pixels wide for the README; the suggestions PNGs retain their original 612-pixel width. Non-display metadata was removed. No interface elements were composited or re-created.
