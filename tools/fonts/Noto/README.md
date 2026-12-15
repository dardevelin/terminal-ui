# Noto subsets

Two subsets of Noto fonts, the docs' pictures' fallback fonts: swtui's
builtin engine draws, from these, the characters the committed recordings
under `assets/recordings/` show that JetBrains Mono lacks and
`GlyphGeometry` draws no shape for. `tools/scripts/record_media.py` names
them with `--fallback-font` in every render.

- **Noto Sans SC** 2.004, `NotoSansSC-Subset.ttf`: 中 文. From [google/fonts](https://github.com/google/fonts) at commit `a85815a42757630ce188fdad368c2dfc444d4773`, `ofl/notosanssc/NotoSansSC[wght].ttf` (SHA-256 `a3041811a78c361b1de50f953c805e0244951c21c5bd412f7232ef0d899af0da`) and its `OFL.txt`, here [`OFL-NotoSansSC.txt`](OFL-NotoSansSC.txt). Copyright 2014-2021 Adobe (http://www.adobe.com/), with Reserved Font Name 'Source'.
- **Noto Emoji** 3.002, `NotoEmoji-Subset.ttf`: ⭐ 🙂. From [google/fonts](https://github.com/google/fonts) at commit `a85815a42757630ce188fdad368c2dfc444d4773`, `ofl/notoemoji/NotoEmoji[wght].ttf` (SHA-256 `de6c18832938afc99caf132b39d6a30a19bac7f2e812e28db2535b4608d27551`) and its `OFL.txt`, here [`OFL-NotoEmoji.txt`](OFL-NotoEmoji.txt). Copyright 2013 Google LLC.

Licence: SIL Open Font License, Version 1.1. A subset is a Modified
Version under the licence; neither uses a Reserved Font Name (Noto Sans
SC's is "Source"). The fonts are used only by developer tooling, to draw
documentation pictures reproducibly on any system; they are part of no
library product. Pictures drawn with them carry no obligation.

## How they are made

```bash
python3 tools/scripts/subset_fonts.py
```

It reads every committed log, works out the characters above, downloads
each source into `.build-fonts/sources/` and checks its SHA-256, and runs
fontTools 4.69.1 (the pure-Python wheel, pinned by hash, in a
virtualenv under `.build-fonts/`): each source is subset to its characters
with no layout tables, no hinting and no glyph names, then instanced at
Regular (`wght` 400) — the builtin engine reads `glyf` outlines
but not `gvar`, and Noto Sans SC's default instance is Thin. A symbol
(general category S) goes to Noto Emoji when it has it, anything else to
Noto Sans SC, so no character is in both. The same logs give the same
bytes; a recording that draws a character no font here has fails its
render and `tools/tests/test_glyph_coverage.py` until this is run again.

| File | Bytes | SHA-256 |
|------|------:|---------|
| `NotoSansSC-Subset.ttf` | 2692 | `cf22cee95b40f972480aa15c7da906c6c66f48cfe60a5e45db7c65a12f15a034` |
| `OFL-NotoSansSC.txt` | 4388 | `1c05c68c34f9708415aada51f17e1b0092d2cea709bf4a94cd38114f9e73d7d9` |
| `NotoEmoji-Subset.ttf` | 2404 | `7f8acd6a1abaf12941152d8b6626fa7dcca296273d97d57761d9f629acdb9536` |
| `OFL-NotoEmoji.txt` | 4330 | `500bb1ccf43df7bbb522112f9133a52b16e1c35e809632f5d8609b179152de5b` |

`tools/tests/test_bundled_font.py` checks every file against this table,
and that nothing else is here.
