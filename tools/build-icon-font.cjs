#!/usr/bin/env node
// Regenerates packages/beat-ui/src/assets/fonts/Icons.ttf from the SVGs in
// packages/beat-ui/icons.
//
// The face belongs to beat-ui's icon component (src/icon.lua), which embeds it in a Lua module so
// a compiled binary carries it. The codepoint table below must match the GLYPHS table in that
// component.
//
//   npm install --no-save svgicons2svgfont svg2ttf
//   node tools/build-icon-font.cjs
//
// Most are Phosphor's, in its "fill" weight, or its "bold" one where the icon is lines and has no
// inside to fill. The ones named material- are Material Symbols, rounded and filled, with the margin
// of their square cut down so they are as big beside the rest. All are filled outlines, so they are
// packed as they are.
const fs = require("node:fs");
const path = require("node:path");
const { SVGIcons2SVGFontStream } = require("svgicons2svgfont");
const svg2ttf = require("svg2ttf");

const root = path.resolve(__dirname, "..");
const source = path.join(root, "packages", "beat-ui", "icons");
const output = path.join(root, "packages", "beat-ui", "src", "assets", "fonts", "Icons.ttf");

const icons = [
	["play", 0xE000, "play-fill"],
	["pause", 0xE001, "pause-fill"],
	["previous", 0xE002, "skip-back-fill"],
	["next", 0xE003, "skip-forward-fill"],
	["shuffle", 0xE004, "shuffle-bold"],
	["repeat", 0xE005, "repeat-bold"],
	["repeatOne", 0xE006, "repeat-once-bold"],
	["volume", 0xE007, "speaker-high-fill"],
	["mute", 0xE008, "speaker-x-fill"],
	["search", 0xE009, "magnifying-glass-bold"],
	["home", 0xE00A, "house-fill"],
	["library", 0xE00B, "material-library-music-rounded"],
	["folder", 0xE00C, "folder-fill"],
	["chevronLeft", 0xE00D, "caret-left-bold"],
	["chevronRight", 0xE00E, "caret-right-bold"],
	["chevronDown", 0xE00F, "caret-down-bold"],
	["chevronUp", 0xE010, "caret-up-bold"],
	["close", 0xE011, "x-bold"],
	["check", 0xE012, "check-bold"],
	["settings", 0xE013, "material-settings-rounded"],
	["github", 0xE015, "simple-github"],
	["tag", 0xE016, "tag-fill"],
	["playlists", 0xE017, "playlist-bold"],
	["hand", 0xE018, "hand-fill"],
	["edit", 0xE019, "pencil-simple-fill"],
	["add", 0xE01A, "plus-bold"],
	["star", 0xE01B, "star-fill"],
	["starOutline", 0xE01C, "star-bold"],
	["queue", 0xE01D, "queue-bold"],
	["person", 0xE01E, "material-person-rounded"],
	["people", 0xE01F, "material-group-rounded"],
	["disc", 0xE020, "vinyl-record-fill"],
	["calendar", 0xE021, "calendar-blank-fill"],
	["musicalNote", 0xE022, "music-note-fill"],
	["listNumber", 0xE023, "list-numbers-bold"],
	["youtube", 0xE024, "youtube-logo-fill"],
	["viewList", 0xE025, "material-view-list-rounded"],
	["viewGrid", 0xE026, "material-grid-view-rounded"],
	["microphone", 0xE027, "microphone-fill"],
];

const font = new SVGIcons2SVGFontStream({
	fontName: "beat-icons",
	normalize: true,
	centerHorizontally: true,
	centerVertically: true,
	fontHeight: 1000,
	descent: 0,
});

const chunks = [];
font.on("data", (chunk) => chunks.push(chunk));
font.on("error", (error) => { throw error; });
font.on("end", () => {
	const ttf = svg2ttf(chunks.join(""), { fontName: "beat-icons", version: "1.0", ts: 0 });
	fs.mkdirSync(path.dirname(output), { recursive: true });
	fs.writeFileSync(output, Buffer.from(ttf.buffer));
	console.log(`wrote ${path.relative(root, output)} (${ttf.buffer.byteLength} bytes)`);
});

for (const [name, codepoint, file] of icons) {
	const glyph = fs.createReadStream(path.join(source, `${file}.svg`));
	glyph.metadata = { unicode: [String.fromCodePoint(codepoint)], name };
	font.write(glyph);
}
font.end();
