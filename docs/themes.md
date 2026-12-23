# Themes

A theme is a JSON file in the `themes` folder of beat's config directory:

| | |
|---|---|
| Linux | `~/.config/beat/themes` |
| macOS | `~/Library/Application Support/beat/themes` |
| Windows | `%APPDATA%\beat\themes` |

You don't have to write one by hand. **Settings → Customize** changes the theme you are using: its accent,
corners, lines, scale, sidebar and the rest. For a theme of your own that is written to its file as you go,
colors included. The themes beat comes with share one look, and keep their colors: **New theme** makes a
copy that you can change.

To add one someone else made, paste a link to its `.json` file on that page (a GitHub link to the file
works), choose a file, or drop one on the page. beat puts it in the folder above and switches to it.

beat reads the folder again every second, so a change you make in an editor shows as soon as you save. If
something in the file is wrong, the page says what, and the rest of the theme is still used.

**Two themes**, on that page, switches between any two by itself: at the times you drag the day to, or when
your system goes light or dark.

```json
{
	"name": "Sea",
	"base": "night",
	"corners": "round",
	"border": 1,
	"font": "Inter",
	"colors": {
		"accent": "#5eead4",
		"bg": "#0a1418",
		"surface": "#102027"
	}
}
```

Everything is optional. What a theme leaves out is what the built-in ones are set to.

| Key | |
|---|---|
| `name` | What beat calls it. The file's name if you leave it out. |
| `base` | `night`, `day` or `amoled`. Colors you leave out come from it. |
| `corners` | `square`, `soft`, `round`, or a number from 0 to 4 that every corner is multiplied by. |
| `border` | How thick lines are, from 0 to 6. The default is 2. |
| `glass` | How see-through the window is, from 0 to 100, with the desktop blurred behind it. It needs KDE Plasma, macOS or Windows 11; anywhere else the window is solid. |
| `glassPage` | How see-through the main panel is, in percent of the rest. The default is 60; 100 is the same and 0 is solid. |
| `glassTint` | How soft the blur is. The default is 100; 0 is the blur alone, brighter and more vivid. Windows is always soft. |
| `scale` | How big everything is, from 0.75 to 1.5. |
| `sidebar` | How wide the sidebar is, from 200 to 360. |
| `roundArtists` | `false` for artist pictures with the same corners as covers. |
| `trackArtists` | `true` to say who each track is by under its name, in every list of tracks. |
| `playButtons` | `false` for covers without a play button on them. |
| `font` | A font installed on your machine. |
| `colors` | See below. |

## Saying a color

A color is `#rgb`, `#rrggbb` or `#rrggbbaa`, or it starts from another one and says how far to go:

| | |
|---|---|
| `"album"` | The color of the cover that's playing |
| `"album -80"` | That, 80% of the way to black |
| `"accent +20"` | The accent, 20% of the way to white |
| `"#1b1e24 +10 @50"` | Lighter by 10%, and half see-through |

This is a whole theme that turns with every album:

```json
{
	"name": "Sleeve",
	"colors": {
		"accent": "album +10",
		"bg": "album -88",
		"sidebar": "album -92",
		"bar": "album -78",
		"surface": "album -82",
		"elevated": "album -76",
		"hover": "album -68",
		"active": "album -58",
		"muted": "album +45"
	}
}
```

In beat, the color picker makes the same ones: choose **Cover** or **Accent** instead of **Any color**. It shows
what the color comes to with the cover that's playing, and with a few others from your library.

## Colors

| Name | Where it is |
|---|---|
| `accent` | The play button, the playhead, whatever is chosen. It can be made from `album`, not from itself. |
| `bg` | The page |
| `sidebar` | The sidebar |
| `surface` | Cards |
| `bar` | The player bar. `surface` if you leave it out. |
| `elevated` | Dialogs, tooltips and what a cover is before it loads |
| `menu` | Menus and dropdowns. `elevated` if you leave it out. |
| `button`, `buttonHover` | Buttons that aren't in the accent. `hover` and `active` if you leave them out. |
| `field` | Text boxes. `bg` if you leave it out. |
| `hover`, `active` | Something under the pointer, and pressed |
| `text`, `muted`, `faint` | Text, from what matters most to least |
| `border` | Lines |
| `overlay` | What dims the page behind a dialog |
| `scrim` | What dims a picture so text on it can be read |
| `skeleton`, `sheen` | A cover that is loading, and the light on one under the pointer |
| `danger`, `success`, `warning` | What they say |

An accent too close to the page to be seen is made lighter or darker until it is.
