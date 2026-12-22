# Themes

A theme is a JSON file in the `themes` folder of beat's config directory:

| | |
|---|---|
| Linux | `~/.config/beat/themes` |
| macOS | `~/Library/Application Support/beat/themes` |
| Windows | `%APPDATA%\beat\themes` |

**New theme** in Settings writes one with every value of the theme you are using, and switches to it.
beat reads the folder again every second, so a change shows as soon as you save. If something in the
file is wrong, Settings says what, and the rest of the theme is still used.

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

Everything is optional.

| Key | |
|---|---|
| `name` | What Settings calls it. The file's name if you leave it out. |
| `base` | `night`, `day` or `amoled`. Colors you leave out come from it. |
| `corners` | `square`, `soft`, `round`, or a number from 0 to 4 that every corner is multiplied by. Wins over the Corners setting. |
| `border` | How thick lines are, from 0 to 6. The default is 2. |
| `font` | A font installed on your machine. |
| `colors` | See below. `#rgb`, `#rrggbb` or `#rrggbbaa`. |

## Colors

| Name | Where it is |
|---|---|
| `accent` | The play button, the playhead, whatever is chosen. Picking another accent in Settings wins over it. |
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
