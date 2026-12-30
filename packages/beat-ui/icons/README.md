# Icons

[Phosphor Icons](https://phosphoricons.com) 2.1.1, under the MIT licence in `LICENSE`.
The files named `material-` are [Material Symbols](https://fonts.google.com/icons), rounded and filled, under
the Apache licence in `LICENSE-material`, with their margin cut down.
`simple-github.svg` is GitHub's mark from [Simple Icons](https://simpleicons.org), under CC0.
The bar of the two skip icons is thickened to hold up at the size the player draws them.

`../src/assets/fonts/Icons.ttf` is generated from these files, from the repository root:

```sh
npm install --no-save svgicons2svgfont svg2ttf
node tools/build-icon-font.cjs
```

The `GLYPHS` table in `../src/icon.lua` maps an icon's name in the app to its codepoint, and must
match the table in `tools/build-icon-font.cjs`.

A plugin's own mark does not belong in this face: the plugin carries a face of its own and
registers the glyph with `beat.icon("plugin:name", { face = bytes, codepoint = 0xE000 })`, after
which `plugin:name` is an icon name like any other.
