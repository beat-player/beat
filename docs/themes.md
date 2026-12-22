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

**Light and dark**, further down, switches between two themes by itself: at the times you pick, or when your
system does.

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
| `scale` | How big everything is, from 0.75 to 1.5. |
| `sidebar` | How wide the sidebar is, from 200 to 360. |
| `roundArtists` | `false` for artist pictures with the same corners as covers. |
| `playButtons` | `false` for covers without a play button on them. |
| `font` | A font installed on your machine. |
| `colors` | See below. `#rgb`, `#rrggbb` or `#rrggbbaa`. |

## Colors

| Name | Where it is |
|---|---|
| `accent` | The play button, the playhead, whatever is chosen. `album` takes it from the cover that is playing. |
| `bg` | The page |
| `sidebar` | The sidebar |
| `surface` | Cards and the player bar |
| `elevated` | Dialogs, menus and tooltips |
| `hover`, `active` | Something under the pointer, and pressed |
| `text`, `muted`, `faint` | Text, from what matters most to least |
| `border` | Lines |
| `overlay` | What dims the page behind a dialog |
| `scrim` | What dims a picture so text on it can be read |
| `skeleton`, `sheen` | A cover that is loading, and the light on one under the pointer |
| `danger`, `success`, `warning` | What they say |

An accent too close to the page to be seen is made lighter or darker until it is.
