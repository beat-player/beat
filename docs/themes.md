# Skins

A skin, which was called a theme before, is a JSON file in the `themes` folder of beat's config directory:

| | |
|---|---|
| Linux | `~/.config/beat/themes` |
| macOS | `~/Library/Application Support/beat/themes` |
| Windows | `%APPDATA%\beat\themes` |

You don't have to write one by hand. **Edit skin** in Settings, Appearance, or Ctrl+Shift+S anywhere, opens the skin editor, which writes what you change to the
skin's file as you go. The skins beat comes with stay as they are: editing one makes a copy. A phone has no editor, and
has its own list of what can be changed on that page.

To add one someone else made, paste a link to its `.zip` or `.json` file in Settings, Appearance (a GitHub link to the file
works), choose a file there, or drop one anywhere on the window. beat puts it in the folder above and switches to it.

On a computer, classic Winamp skins (`.wsz`) can be added the same way. Each becomes a skin of beat's that you can edit.
The Winamp plugin's settings say how the next one looks: large, small, or redrawn in beat's own shapes with the skin's
colors. Skins for Winamp 3 and later (`.wal`) can't be added.

beat reads the folder again every second, so a change you make in an editor shows as soon as you save. If
something in the file is wrong, the page says what, and the rest of the skin is still used.

**Two skins**, on that page, switches between any two by itself: when your system goes light or dark, or at the
times you drag the day to. **Automatic** in the settings is the first of these.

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

Everything is optional. What a skin leaves out is what the built-in ones are set to.

| Key | |
|---|---|
| `name` | What beat calls it. The file's name if you leave it out. |
| `tags` | Up to four words on what it is, like `["Winamp"]`, shown beside its name. |
| `base` | `night` or `day`. Colors you leave out come from it. |
| `corners` | `square`, `soft`, `round`, or a number from 0 to 4 that every corner is multiplied by. |
| `border` | How thick lines are, from 0 to 6. The default is 2. |
| `glass` | How see-through the window is, from 0 to 100, with the desktop blurred behind it. With a `picture`, it is how much of that shows through the sidebar and the player bar, on every system. Without one, it needs KDE Plasma, macOS or Windows 11; anywhere else the window is solid. |
| `glassPage` | How see-through the main panel is, in percent of the rest. The default is 60; 100 is the same and 0 is solid. With a `picture`, it is how much of that shows through the page, whatever `glass` is. |
| `glassTint` | How soft the blur is. The default is 100; 0 is the blur alone, brighter and more vivid. Windows is always soft. |
| `scale` | How big everything is, from 0.75 to 1.5. |
| `sidebar` | How wide the sidebar is, from 200 to 360. |
| `roundArtists` | `false` for artist pictures with the same corners as covers. |
| `trackArtists` | `true` to say who each track is by under its name, in every list of tracks. |
| `scrollText` | `true` for names of what is playing that move to their end and back where they don't fit, instead of being cut off. Labels of buttons do too. It stands still with reduced motion and in the battery saver. |
| `compactLists` | `true` for lists with one line for each album or track, no covers, and names over the columns. In the library, press one to sort by it. Phones keep their lists. |
| `mobile` | `false` for a skin that is only for computers: a narrow window keeps the desktop layout, and phones can't choose the skin. |
| `icons` | A font or a folder with icons of your own, see below. |
| `iconTint` | `false` if your icons have colors of their own. Otherwise they are drawn in the color of the text beside them. |
| `playButtons` | `false` for covers without a play button on them. |
| `marks` | What is drawn over covers: see [Marks on covers](#marks-on-covers). |
| `pictures` | Up to 32 pictures your scripts draw with `picture()`, like `["sea/boat.png"]`. Each has to have a name of its own. |
| `press` | What a click looks like: `ripple`, `glow`, `sink`, which pushes a button in for as long as it is held, or `none`. |
| `playerBar` | What is in the player bar and where. See below. |
| `topbarLayout`, `sidebarLayout`, `asideLayout` | The same for the top bar, the sidebar and a panel on the right. See below. |
| `pages` | The same for each page and the full player. See below. |
| `font` | A font installed on your machine, or the file of one the skin brings, like `"fonts/vt323.ttf"`. `Quicksand`, which comes with beat, is used where there is neither. |
| `fontBold` | The file of another font for what is bold, if `font` is a file. |
| `fonts` | Up to 8 more, each under a name of yours: `{ "heading": "pop.ttf", "mono": "Fira Code", "wide": { "file": "a.ttf", "bold": "b.ttf" } }`. One called `heading` is used for the titles of pages and what is over shelves. A `text` widget takes the others as its `font`, and so does `write()` in a script. |
| `coverOpacity` | How solid covers are, in percent: 60 lets what is behind them through |
| `visualizer` | A script that draws the visualizer, in the player bar and the full player. See [Visualizers of your own](#visualizers-of-your-own). |
| `picture` | A picture behind the whole window: the name of a file in the skins folder, or `pictures/` and its name. `"cover"` is the cover of what is playing. |
| `pictureBlur` | How blurred it is, from 0 to 100. |
| `background` | A script that draws what is behind the whole window, like a `picture` that moves. `glass` and `glassPage` say how much of it shows. See [Scripts behind and over the window](#scripts-behind-and-over-the-window). |
| `overlay` | A script that draws over the whole window: the lines of an old screen, a vignette |
| `coverColors` | 2 to 8 colors that covers are drawn in, from dark to bright, like `["#021006", "#35c063", "#b6ffcb"]`. The large picture of a cover stays as it is. |
| `coverPixels` | Divides covers into this many squares a side, 16 to 256, and each is one of `coverColors` |
| `fontSize` | How big letters are, from 0.75 to 1.25, for a font that is wider or larger than others. The font picker sets it. |
| `density` | How tall rows are and how much room there is between things: `compact`, `normal`, `roomy`, or a number from 0.7 to 1.4. |
| `colors` | See below. |

## Parts with a style of their own

`corners` and `border` are for the whole app. A part can have others:

```json
{
	"corners": "square",
	"buttons": { "corners": "soft", "border": 0 },
	"play": { "corners": "square" },
	"covers": { "corners": 0.5 }
}
```

| Part | What it is |
|---|---|
| `buttons` | Buttons, and what appears behind an icon under the pointer |
| `play` | The round play buttons, which stay round otherwise |
| `controls` | Switches, choices, tags and small labels |
| `fields` | Text boxes and the search field |
| `covers` | Covers, playlist pictures, and artists where they aren't round |
| `rows` | Songs, links in the sidebar and entries of menus, under the pointer |
| `cards` | The boxes on the settings pages |
| `menus` | Menus, the queue and other small panels |
| `dialogs` | Dialogs |
| `scrollbars` | Everything that scrolls. They have a `width` from 6 to 28, `"arrows": true` for one at each end, and an `edge`. They look like the buttons do, in the colors `button`, `buttonText` and `field`. A phone keeps its thin ones. |
| `panels` | The sidebar, the top bar, the page and the player bar. They have an `edge`, a `gap` and a `pad`, which is how much room there is at the sides of a page. |

`edge` gives a part a light and a dark side, as old apps had: `raised` stands out, `sunken` is set in. It is drawn
instead of the part's lines, and `covers` can't have one. With raised `panels` the page is set into the window, and `gap`
is how thick the frame around it is, from 0 to 16. Sliders become grooves with a key on them when `controls` has an edge.
For buttons that look like keys use it with `"press": "sink"`.

`corners` takes what it takes for the whole skin. `border` is how thick the lines are; `play`, `covers` and `rows`
have none.

## Icons

`icons` names a font or a folder of pictures in the skins folder. Either can have only some of the icons: beat's own are
used for the rest. beat reads them when the skin is turned on.

A **font**, like `"icons": "pixels.ttf"`, is one file and sharp at any size, and is what to use for icons of one color. It
has each icon where beat's own font does, at the codes below. That font is `packages/beat-ui/src/assets/fonts/Icons.ttf`,
which a font editor can open to start from.

A **folder**, like `"icons": "my-icons"`, is for icons with shading or colors. Put a square `.png` in it for each, called
what beat calls the icon: `play.png`, `settings.png`. Draw them in white, or shades of gray, on nothing: they get the color
of the text beside them, which is how one that is chosen or under the pointer looks different. With `"iconTint": false`
they stay as they are. 64 to 128 pixels is plenty.

| | | | |
|---|---|---|---|
| `play` E000 | `pause` E001 | `previous` E002 | `next` E003 |
| `shuffle` E004 | `repeat` E005 | `repeatOne` E006 | `volume` E007 |
| `mute` E008 | `search` E009 | `home` E00A | `library` E00B |
| `folder` E00C | `chevronLeft` E00D | `chevronRight` E00E | `chevronDown` E00F |
| `chevronUp` E010 | `close` E011 | `check` E012 | `settings` E013 |
| `github` E015 | `tag` E016 | `playlists` E017 | `hand` E018 |
| `edit` E019 | `add` E01A | `star` E01B | `starOutline` E01C |
| `queue` E01D | `person` E01E | `people` E01F | `disc` E020 |
| `calendar` E021 | `musicalNote` E022 | `listNumber` E023 | `youtube` E024 |
| `viewList` E025 | `viewGrid` E026 | `microphone` E027 |

## Images of your own

`images` draws parts of the app with pictures from the skins folder, by themselves or in one folder there:

```json
{
	"images": {
		"buttons": { "file": "pictures/button.png", "pressed": "pictures/button-down.png", "slice": 4 },
		"sidebar": { "file": "pictures/panel.png", "slice": [6, 6, 6, 6] },
		"sliderThumb": "pictures/knob.png",
		"digits": { "file": "pictures/numbers.png", "scale": 3, "pixels": true }
	}
}
```

| Image | |
|---|---|
| `buttons`, `primary` | Buttons, and the main one of a page, which is `buttons` in the accent if it has none of its own |
| `play` | Play buttons |
| `fields`, `rows`, `cards`, `menus`, `dialogs` | Text boxes, the current page or row, cards, menus and dialogs |
| `sidebar`, `topbar`, `bar` | The sidebar, the top bar and the player bar |
| `page` | The frame around the page. It needs a `gap`: `"panels": { "gap": 5 }` |
| `display` | Boxes in the bars with `"fill": "display"` |
| `sliderTrack`, `sliderFill`, `sliderThumb` | The line of a slider, what is filled of it, and its handle |
| `volumeTrack`, `volumeThumb` | The same for the volume in the bars, if it isn't to look like the others |
| `faderTrack`, `faderThumb` | The sliders of the equalizer: one picture, or one for each step under each other with `frames`, the lowest first; and their handle |
| `scrollTrack`, `scrollThumb`, `scrollUp`, `scrollDown` | What a scrollbar is in, its handle, and its arrows |
| `digits` | Twelve pictures of the same width in one: `0123456789:-`. Texts with `"digits": true` are written with them. |
| `letters` | Letters in 31 columns and 3 lines, as in the `text.bmp` of old players. Texts with `"letters": true` are written with them, unless there is a letter in them that the picture has not. |
| `pageTitle` | A title in the middle over the page. It needs `"panels": { "gap": 12, "head": 8 }`, where `head` is how much thicker the frame is there |

| | |
|---|---|
| `slice` | How many pixels at the edges keep their size: one number, or left, top, right and bottom. The rest is stretched. A third if you don't say. |
| `pressed` | What it is while it is held, for `buttons`, `primary` and `play` |
| `scale` | How large it is drawn. 0.5 for pictures made at twice the size |
| `tile` | `true` repeats what is between the edges instead of stretching it, and `"across"` does so only sideways |
| `frames` | For `volumeTrack` and `faderTrack`: how many pictures there are under each other in it, from silent to full |
| `pixels` | `true` keeps every pixel a sharp square at any size, for pixel art |

Pictures can be see-through, and up to 2048 pixels on a side.

## Marks on covers

beat draws three things over covers, and a skin can have its own for each, or none. It can also draw the covers themselves:

```json
"marks": {
	"playing": "sea/wave.lua",
	"loading": false,
	"play": { "file": "sea/shell.png", "size": 48, "at": "center" },
	"cover": "sea/frame.lua"
}
```

| | |
|---|---|
| `playing` | The moving bars on the track that plays. Yours has the whole cover to itself. |
| `loading` | The turning arc while one is opened, also in play buttons |
| `play` | The button on albums. `size` is how large it is, 36 if you leave it out, and `at` is `corner` or `center`. It works without a `file` too. A script is told whether it is `"play"` or `"pause"` by `v.place`. |
| `cover` | A picture is laid over every cover, like a frame or a shine, and can be seen through. A script draws instead of the cover, and `cover()` in it is that album's: leave it out, cut it, fade it, draw on it. `v.title` and `v.artist` are the album's, and `v.playing` is whether it is the one that plays. |

Each is `false` for none, a picture, or a [script](#visualizers-of-your-own). Scripts here are drawn when the window is, so they move while
music plays or something loads.

## Sounds

```json
"sounds": {
	"press": "click.wav",
	"hover": { "file": "tick.wav", "volume": 30 },
	"play": "go.wav",
	"boom": "boom.wav"
}
```

| Name | When |
| --- | --- |
| `press` | Anything is pressed that has no sound of its own below |
| `hover` | The pointer comes onto something that can be pressed |
| `play`, `pause` | The music starts or stops |
| `skip` | To the next or the previous track |
| `open`, `back` | A page or a window opens, or you leave it |
| `track` | Another track begins |

Any other name is for `sound()` in a script. Up to 32 files (`.wav`, `.ogg`, `.mp3`, `.flac`, `.opus`), of which the first 6 seconds are played. They follow the volume, are silent when the music is muted, and *Sounds of the skin* in the settings turns them off.

## Sharing a skin

**Share** in Settings, Appearance puts a skin and every image and icon it uses in one `.zip`. To add one, drop it on the window,
choose it there, or paste a link to it.

You can also make one yourself: any zip with a `skin.json` in it, which is a skin's file as described here, with its images
beside it or in folders. Only what `skin.json` names is taken out of it. A font that is a file goes with it, so make sure you may share it;
one that is installed is only named.

## The player bar

`playerBar` says what is in the bar at the bottom, as lists of widgets. It replaces the whole bar: what you don't
list isn't there. Leave it out to keep beat's own. Phones have their own bar, which this doesn't change.

```json
{
	"playerBar": {
		"height": 84,
		"top": [{ "widget": "progress", "thickness": 5, "thumb": false }],
		"left": [
			{ "widget": "cover", "size": 48 },
			{
				"widget": "stack",
				"items": [
					{ "widget": "text", "show": "title", "weight": "semibold" },
					{ "widget": "text", "show": "{artist} · {position}", "size": "sm", "color": "muted" }
				]
			}
		],
		"center": ["controls", { "widget": "volume", "slider": "open" }],
		"right": ["open"]
	}
}
```

A widget with nothing to say about it can be just its name, as `"open"` is here.

| Where | |
|---|---|
| `left`, `center`, `right` | Side by side. The middle is the middle of the window. |
| `top`, `bottom` | Along the edges, across the whole window |
| `behind` | Under everything else, as large as the bar: `visualizer` or `picture` |

The bar itself can have a `height` (40 to 240), a `padding` at both ends, a `gap` between widgets, and how far `apart` the
three groups stay at least. `"between": true` centers the middle group between the other two rather than in the window.

| Widget | What it can be told |
|---|---|
| `cover` | `size` |
| `text` | `show`, `size` (`xs`, `sm`, `base`, `md`, `lg`, `xl`, `xxl`), `weight` (`regular`, `medium`, `semibold`, `bold`), `color`, `width`, `align` (`start`, `center`, `end`) |
| `progress` | `width`, `thickness`, `color`, `thumb` (`false` for a line without the dot), `clocks` (`true` for the times beside it). It takes all the room there is if it has no `width`. |
| `controls` | `buttons`, any of `shuffle`, `previous`, `play`, `pause`, `stop`, `next`, `repeat`, `library`, `player` (the full player), `search`, `settings`, `home`, `playlists`, `folder` (choose the music folder), `clear` (empty the queue), `equalizer` (its panel, with the presets), `queue` and `more` (both in the full player), `lyrics` and `equalizerPower` (on or off) in the order you want; `isHidden`, `true` for only a place to press, over buttons that are in a picture already; `size`, `playSize`, `gap`; `keys`, `true` for buttons with a face; `isPlain`, `true` for a play button that is an icon like the others, without the round; `keyWidth`; `pictures`, see below |
| `volume` | `slider`: `popup`, which comes out of the icon, or `open`, which is always there; `icon`, `false` for the slider alone; `size`, `width` |
| `open` | The arrow that opens the full player. `size` |
| `visualizer` | `width`, `height`, `colors`: a list from the floor up, for bars in lines of color; or `script`: a file that draws it, see [Visualizers of your own](#visualizers-of-your-own) |
| `fader` | One slider of the equalizer: `band`, 1 to 10 from the lowest up or 0 for the preamp; `width`, `height` |
| `curve` | What the equalizer does to the sound, as a line: `width`, `height`, `color`, or `colors` from its top down |
| `lyrics` | The words of the song that plays, as they are sung. `height`, `width`, `size` of the letters, `align` (`start`, `center`, `end`), `color`, `font` and `weight`. Where there is room for one line, as in the player bar, it is the one that is sung now. Pressing a line goes there |
| `drag` | Where the window is moved by, `width` and `height`. See "A title bar of its own" |
| `picture` | `file`, in the skins folder like `picture` above; `width`, `height`. It can be see-through. |
| `rating` | The stars of what is playing, with the Ratings plugin. `size` |
| `spacer` | `width` |
| `letters` | # and A to Z, to go to an artist in the library by. `size` of each |
| `free` | `items`, each at its own `x` and `y` from the corner of the box; `width`, `height`, and a `file` to draw behind them |
| `row`, `stack` | `items`, side by side or on top of each other; `gap`, `width`, `height`. A stack also has `align`. With a `fill`, an `edge` and some room around it (`pad`) it is a display: `"fill": "display", "edge": "sunken", "pad": 6`. |

`show` is `title`, `artist`, `album` or `time`, or your own words with `{title}`, `{artist}`, `{album}`, `{position}`,
`{duration}`, `{year}`, `{format}`, `{khz}` and `{side}` (A or B, for which half of its album a song is in) in them. `{page}`, `{songs}`, `{albums}`,
`{length}` and `{queued}` are about the library and the queue. With `{page}` in the top bar, the playlists and the settings leave out their own title. A `width` is a number, a share of the window, like `"50%"`, or `"sidebar"` or `"aside"` for as wide as that is. A `color` is the name of one below, or
`#rrggbb`. Every widget can be moved from where it would be with `x` and `y`.

You can draw the buttons yourself. `pictures` names a file for each: `shuffle`, `previous`, `play`, `pause`, `stop`, `next`,
`repeat`, `library`, `player`, `equalizer`, `equalizerPower`, `home`, `playlists`, `search`, `settings` and `folder`, `shuffleOn`, `repeatOn` and `equalizerPowerOn` for while those are on, and the same with `Pressed` after it for while it is held. They are stretched to `keyWidth` and `size`
(`playSize` for play), and a button without a picture keeps beat's icon.

```json
{ "widget": "controls", "size": 36, "playSize": 36, "keyWidth": 46, "pictures": { "play": "pictures/play.png", "playPressed": "pictures/play-down.png" } }
```

You don't have to write any of this: the **skin editor**, in Settings, Appearance, changes it by hand. Pick a page along the
top, and drag widgets from the left onto it or into the sidebar and the bars, around in them, or off the app to remove them. Click a widget or a part of the window to
change it, its colors and its corners on the right. The arrow keys move what you clicked by a pixel (ten with Shift), Delete
removes it, and Ctrl+Z undoes.

Hold Shift and click to choose several widgets, or draw a box around them; Ctrl+A chooses all of that part of the window. They
are moved and removed together. Ctrl+C copies them and Ctrl+V puts them after what is chosen, in this skin or another. What is
copied is the same text a skin's file has, so you can paste it there or send it to someone too.

To have a page, a bar or the sidebar the way another skin has it, click it and press **Take this page from another skin** on the
right. Its pictures stay in that skin's folder.

When the window is too narrow, texts and the progress bar get shorter first. Then widgets are left out, the least
important ones first, and never the controls.

## The top bar and the sidebar

`topbarLayout` and `sidebarLayout` are lists of the same widgets, and like `playerBar` they replace all of what is there.
Leave them out to keep beat's own.

```json
{
	"topbarLayout": {
		"height": 56,
		"left": ["logo", { "widget": "links", "pages": ["home", "library", "playlists"] }],
		"right": ["search", "back", "forward", "settings"]
	},
	"sidebarLayout": {
		"top": ["cover", { "widget": "text", "show": "title" }, "controls", "progress", { "widget": "playlists", "count": 6 }],
		"bottom": ["volume"]
	}
}
```

The top bar has `left`, `center` and `right`, and can have a `height` (40 to 160), `padding`, `gap`, `apart` and `between`. The
sidebar has a `top` and a `bottom`, each a list from top to bottom, and can have a `padding`, a `gap` and an `align`: where
what is narrower than it goes. How wide it is stays `sidebar`.

A sidebar with `"isFixed": true` is always as wide as the skin's `sidebar` says: it isn't folded in a narrow window and its edge
can't be dragged. One that has the `controls` can take the place of the player bar, which `"playerBar": { "isHidden": true }`
leaves out. So can a top bar whose `controls` have `play`. Without either the bar stays.

A top bar with `"isBelow": true` is under the page instead of over it. With `"isWide": true` it is as wide as the window, over the
sidebar too.

### A panel on the right

`asideLayout` is a list like the sidebar's, with a `top` and a `bottom`, on the right of the page. It is there while something
plays and the window has room for it. It has a `width` (160 to 480), a `padding`, a `gap` and an `align`, and the color of the sidebar. `"isAlways": true` keeps it there without music, and
`playerBar` can have that too.

```json
{
	"asideLayout": {
		"width": 300,
		"top": ["cover", { "widget": "text", "show": "{title}", "weight": "bold" }, { "widget": "queue", "current": false }]
	}
}
```

Two lists take all the height there is left, in the sidebar or in this: `queue` is what plays and what comes next, or only what
comes next with `"current": false` and how long each is with `"times": true`, and `artists` is every artist with a picture, with
`"all": true` under a row for all of them. Both can have a `size`, which is how tall a row is.

### A title bar of its own

`"titleBar": false` takes away the title bar of the desktop. The skin then needs a `drag` widget to move the window by (twice
quickly makes it as large as the screen) and the button `close` in its `controls`; `minimize` and `maximize` are there too. One
without them keeps the desktop's. Where the desktop's stays, those three are left out. `{ "widget": "drag", "edge": "corner" }` is for the corner that makes the window larger. This works on
Linux and Windows; elsewhere the desktop's title bar stays.

## Pages

`pages` says what is on a page: a list of `items` from its top down. They are the page's own parts and any widget from above,
`row` and `stack` among them. A page you leave out stays as beat has it.

```json
{
	"pages": {
		"home": {
			"items": [
				{ "widget": "row", "gap": 24, "items": [{ "widget": "cover", "size": 150 }, { "widget": "text", "show": "title", "size": "xxl" }] },
				{ "widget": "row", "gap": 24, "items": [{ "widget": "part", "part": "added", "rows": 2 }, { "widget": "part", "part": "artists", "rows": 2 }] },
				{ "widget": "part", "part": "albums", "rows": 4 }
			]
		},
		"player": { "align": "center", "items": [{ "widget": "cover", "size": 300 }, "progress", "controls"] }
	}
}
```

A `part` can have a `width`, like `"60%"`; beside each other in a `row` they share it. On a phone they are under each other.

| Page | Its parts |
|---|---|
| `home` | `queue`, which is what plays and what is next as a plain list, and `listened`, `added`, `albums`, `artists`, each with how many `rows` and `"heading": false` for none |
| `library` | `head`, `list`, and `details`: albums with their songs beside them, under their artists |
| `playlists` | `title`, `smart`, `own`, `tags`, with a `heading` |
| `album`, `playlist`, `artist` | `cover` (as tall as its `width`), `label`, `title`, `artist`, `meta`, `actions` and `tracks`. An artist has no `artist`, and besides `top`, the first few tracks (`rows`), and `albums` |
| `search` | `status`, `filter`, `albums`, `artists`, `tracks` |
| `searchAll` | `head`, `list`: what "See all" opens |
| `player` | None: it is the full player, and all of it is widgets. It can have `"visualizer": false`. On a phone it stays as it is. |
| `lyrics` | The same for the lyrics on the whole window. Without one of these it has the cover and the buttons beside a `lyrics` widget |
| Those of plugins | `page`, all of it as it is, to put things around. A plugin can have parts of its own. |

The parts that are words can have a `size`, `weight`, `color` and `align` like a `text`, and `actions` an `align`. Tracks with `"lines": true`
are one plain line each, without columns or a heading.

A page can have a `gap` and an `align`. The pages for settings, skins and plugins stay as they are, so that there is always a way back.

These widgets are for the app rather than for what is playing. They can be in the player bar too, except for `playlists` and `tree`.

| Widget | What it can be told |
|---|---|
| `logo` | |
| `links` | `pages`, any of `home`, `library`, `playlists`, `settings` and the pages of plugins; `labels`, `false` for only icons; `capitals`, `true` for capital letters; `isPlain`, `true` for no box around the page you are on, and each as wide as its name with a `gap`; `icons`, `false` for only names; `width`, for all of them the same. Under each other in the sidebar, and side by side anywhere else. |
| `playlists` | The ones played last: `count` (up to 12), `heading` and `create`, `false` to leave out the name over them or the button for a new one. Only in the sidebar. |
| `menu` | Menus like old programs had. `menus`, any of `file`, `view`, `play`, `tools` and `help`, or `beat`, which has all of them in it. |
| `tree` | The library as a tree, in all the room there is. `branches`, any of `recent`, `artists`, `albums`, `genres`, `years` and `playlists`. `pad` is room at its sides, which `links` in the sidebar can have too. Only in the sidebar. |
| `search` | `width`. It takes all the room there is without one. |
| `back`, `forward`, `tasks`, `settings` | `size`. Tasks shows only while there are some. |
| `divider` | A line |

A skin can't leave out the settings: without a way to them in the top bar or the sidebar (the `tools` menu is one), their button is put in the top bar.
When the sidebar is folded in or too low, what matters least in it is left out.

## Saying a color

A color is `#rgb`, `#rrggbb` or `#rrggbbaa`, or it starts from another one and says how far to go:

| | |
|---|---|
| `"album"` | The color of the cover that's playing |
| `"album -80"` | That, 80% of the way to black |
| `"accent +20"` | The accent, 20% of the way to white |
| `"#1b1e24 +10 @50"` | Lighter by 10%, and half see-through |

This is a whole skin that turns with every album:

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

## Gradients

What fills something can go from one color to another, from its top to its bottom, or from left to right with `across`
in front, which suits the sidebar. Write the colors with `>` between
them, up to six, each in any of the ways above:

```json
{
	"colors": {
		"sidebar": "across #3a4560 > #0a0e1a",
		"play": "accent +40 > accent +10 50% > accent -15 50% > accent"
	}
}
```

They are evenly apart unless they say where they are, in percent. Two in one place make an edge, which is what looks
like glass. This works for `bg`, `sidebar`, `bar`, `surface`, `elevated`, `menu`, `button`, `buttonHover`, `field`,
`play`, `current`, `hover`, `topbar` and `display`. In beat, choose **Gradient** or **Glossy** in the color picker.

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
| `barText` | What is written and drawn in the player bar, for one that is dark on a light skin or the other way round. `text` if you leave it out. |
| `field` | Text boxes. `bg` if you leave it out. |
| `current` | The page you are on, in the sidebar. `elevated` if you leave it out. |
| `topbar` | Behind the search field. There is nothing there if you leave it out. |
| `buttonText` | What is written on buttons. `text` if you leave it out. |
| `display`, `displayText` | A display in the player bar, and what is written on it. `field` and `accent` if you leave them out. |
| `playing` | The song that is on, in a `queue` on a page. `accent` if you leave it out. |
| `menuHover` | The line of a menu from a menu bar that the pointer is on. `hover` if you leave it out. |
| `stripe` | Every other row of a list. There are no stripes if you leave it out. |
| `frame` | The frame around the page. `sidebar` if you leave it out. |
| `edgeLight`, `edgeDark` | The two sides of an `edge` |
| `play` | Play buttons. `accent` if you leave it out. |
| `hover`, `active` | Something under the pointer, and pressed |
| `text`, `muted`, `faint` | Text, from what matters most to least |
| `border` | Lines |
| `overlay` | What dims the page behind a dialog |
| `scrim` | What dims a picture so text on it can be read |
| `skeleton`, `sheen` | A cover that is loading, and the light on one under the pointer |
| `danger`, `success`, `warning` | What they say |

An accent too close to the page to be seen is made lighter or darker until it is.

## A stage: pages that are all yours

`stage` hands whole pages to one script. There is no sidebar, no bar and no list on them, only what the script draws, as large as the window:

```json
"stage": { "file": "world.lua", "pages": ["home", "library", "album", "search", "player"] }
```

`pages` takes `home`, `library`, `album`, `artist`, `playlists`, `playlist`, `search` and `player`, the full player. It is the same script on all of
them, and it keeps what it knows, so going from one to another can be a movement. `v.app.stage` is where you are, and `v.app.id` is which album.
The pages you leave out look as the rest of the skin says. Phones have beat's own.

```lua
-- Every album as a cover in a row, which opens when it is pressed.
local at = 0
function draw(v)
	at = at - scroll() * 60
	for i, album in ipairs((library() or { albums = {} }).albums) do
		local x = (i - 1) * 170 - at
		local isOver = press(x, 200, 160, 160, "album", album.id)
		cover(x, isOver and 190 or 200, 160, 160, 1, 8, 0, 0, 1, 1, album.id)
	end
	press(v.width - 50, 10, 40, 40, "settings")
	text("SET", v.width - 45, 20, 2)
end
```

| | |
|---|---|
| `press(x, y, width, height, action, value)` | What is pressed there does that. Say it in every frame, the last one is on top. Gives back whether the pointer is on it. |
| `enter()` | The return key does what the last `press` does |
| `scroll()` | How far the wheel was turned since the last frame |
| `key()` | The key that was pressed since then, if it is `up`, `down`, `left`, `right`, `pageup`, `pagedown`, `home` or `end` |
| `tracks(album)` | What is on an album: each with an `id`, `title`, `artist`, `number`, `disc` and `duration`. `nil` for a frame after another one is asked for. |
| `panel(x1, y1, x2, y2, x3, y3, x4, y4, album, strength, shade, left, top, right, bottom)` | A cover with its corners anywhere, from the upper left around. `album` is 0 for what plays, `shade` goes from 0, black, to 1. One that is turned far away looks right in a few strips. |
| `field(x, y, width, height, hint, size)` | Puts beat's own search field there, with everything a text box can do. It looks as `fields` and the color `field` say. `hint` is what it says while it is empty, `size` how large its text is. Keep it in one place: moving it makes the screen again. |
| `v.search` | `query`, `albums` (their ids) and `tracks`. Typing anywhere goes to the field. A stage that has `search` and no field gets one at the top. |

| Action | |
|---|---|
| `toggle`, `next`, `previous`, `shuffle`, `repeat`, `mute` | |
| `lyrics` | The lyrics on the whole window |
| `seek`, `volume` | To `value`, from 0 to 1, or as far across as it was pressed. They follow the pointer. |
| `album`, `playAlbum`, `play` | Opens an album, plays one, plays a track, by the id in `value`. The right button opens its menu. |
| `jump` | To a track of `v.queue.next`, by its place there |
| `home`, `library`, `playlists`, `search`, `settings`, `player`, `queue`, `back`, `forward` | |
| anything else | Nothing. The pointer is a hand over it, and what it does is up to the script. |

Nothing happens without a press, and there is no way to delete or change anything. Without a `settings` that can be seen and pressed beat draws its
own button for them, and when the script stops its own pages are back.

## When a skin goes wrong

A skin can't lock anyone out of beat:

- **Ctrl+,** opens the settings and **Ctrl+Shift+D** goes back to beat's own look, whatever is on the screen. The skin is still in the list.
- Where the button for the settings is left out, out of the window or too small, beat draws one of its own in the corner.
- Text that is almost the color of the page is written in black or white.
- Where there is no room for a sidebar with the player in it, the player bar is there again.
- The pages for settings, skins and plugins can't be arranged.

## Visualizers of your own

A skin can draw its visualizer itself, with a small program in Lua. Put it in the skins folder, or in a folder of the
skin's in there, and name it:

```json
{ "name": "Sea", "visualizer": "sea/waves.lua" }
```

It is drawn behind the player bar and the full player. A `visualizer` widget can have another one, as its `script`, so
a skin can have a dial here and a spectrum there. [visualizers](visualizers) has six to start from.

```lua
-- Bars that are brighter the louder they are, and a flash with every beat.
function draw(v)
	rect(0, 0, v.width, v.height, fade(v.accent, v.beat * 0.1))
	local wide = v.width / #v.bands
	for i, level in ipairs(v.bands) do
		local tall = level * v.height
		rect((i - 1) * wide, v.height - tall, wide - 2 * v.scale, tall, fade(v.accent, 0.2 + level * 0.8), 2 * v.scale)
	end
end
```

`draw` is called for every frame while music plays. What is outside of it runs once, and what you keep there is still
there the next time. Save the file, and beat shows the new one within a second. What you `print` is in beat's log.

What `draw` is handed:

| | |
|---|---|
| `width`, `height` | How much room there is, in pixels. Nothing is drawn outside of it. |
| `scale` | How many pixels a unit of beat's own sizes is: make a line `2 * v.scale` thick, and it looks the same on every screen |
| `time`, `dt` | Seconds since it started, and since the last frame. Move things by `speed * v.dt`. |
| `place` | `"bar"`, `"player"`, `"widget"`, `"background"` or `"overlay"`, or the mark it is: `"playing"`, `"loading"`, `"play"` or `"pause"` |
| `bands` | 48 levels from the lowest sound to the highest, from 0 to 1, as beat's own bars show them |
| `spectrum` | 256 levels, evenly from 0 to 22 kHz, for more detail |
| `wave` | The last 512 samples that were heard, from -1 to 1 |
| `bass`, `mid`, `treble`, `level` | How loud each part is, and all of it, from 0 to 1 |
| `beat` | 1 the moment there is a beat, and then falling to 0 |
| `playing`, `position`, `duration` | Whether it plays, and where it is, in seconds |
| `title`, `artist`, `album` | What is playing |
| `accent`, `text`, `muted`, `faint`, `bg`, `surface`, `border` | The skin's colors |
| `cover` | The color of the cover |

And what beat knows:

| | |
|---|---|
| `track` | `title`, `artist`, `album`, `albumArtist`, `number`, `disc`, `year`, `genre`, `duration`, `format`, `sampleRate`, `channels`, `rating`, `plays`, `lastPlayed`, `tags`, `albumId` |
| `queue` | `index`, `count`, `shuffle`, `["repeat"]`, and `next`: the twelve after this one, each with a `title`, `artist`, `album`, `albumId` and `duration` |
| `lyrics` | `state` (`looking`, `found`, `none`, `instrumental` or `offline`), `synced`, and `lines`, each with the seconds it starts `at` and `ends`, its `text`, which is empty for a rest, and `words` with the same where they are known. It is there for a script that has the word `lyrics` in it |
| `sound` | `volume`, `muted`, and `equalizer`: `on`, `preset`, `preamp`, `gains`, `frequencies`, `least` and `most` |
| `clock` | `hour`, `minute`, `second`, `day`, `month`, `year`, `weekday` (1 is Sunday), `yearday`, `unix` |
| `app` | `page`, `overlays`, `width` and `height` of the window, `sidebar` (how wide it is now) and `bar` (how tall the player bar is), `skin`, `dark`, `font`, `battery`, `still` (reduced motion is on), `version` |
| `left`, `top` | Where in the window this is drawn |
| `mouse()` | Four values: `x` and `y` from the corner of what you draw, whether it is pressed, and whether it is over it. What asks for it is drawn again when it moves. |
| `library()` | `albums` (each with an `id`, `title`, `artist`, `year`, `tracks` and `duration`), `artists`, `playlists`, and how many `tracks` and seconds there are. It is `nil` the first time. |
| `animate(times)` | Call it in `draw` to be drawn that often a second even while nothing plays, up to 60. Not with reduced motion or in the battery saver. Stop calling it when nothing moves. |
| `sound(name, volume)` | Plays one of the skin's `sounds`. `volume` goes from 0 to 1, and is 1 if left out. |
| `hideCursor()` | Takes the normal cursor away because this script draws its own. Call it in every frame that draws one. Only for `overlay`, on Linux and Windows. |

`hideCursor()` only works while the script draws something small right where the pointer is. If it stops, fails, or leaves the pointer bare, the normal cursor is back. So it is when the window isn't in front, and *Cursor of the skin* in the settings turns it off for good.

What it can draw with. A color is one of those, or a text like `"#5eead4"` or `"#5eead480"`; without one it is the accent.

| | |
|---|---|
| `rect(x, y, width, height, color, radius)` | |
| `circle(x, y, radius, color)` | |
| `line(x1, y1, x2, y2, thickness, color)` | |
| `arc(x, y, radius, from, to, thickness, color)` | A part of a circle's edge. 0 is to the right, and `2 * math.pi` is all the way round. |
| `triangle(x1, y1, x2, y2, x3, y3, color)`, `quad(… x4, y4, color)` | |
| `gradient(x, y, width, height, from, to, across)` | From the top down, or from the left with `true` |
| `text(what, x, y, size, color)` | In blocky letters of 5 by 7 squares, each `size` pixels wide. Gives back how wide it is. |
| `write(what, x, y, size, color, align, font, room)` | In the skin's font, or in `"bold"`, or in one of its `fonts` by your name for it. `x` is the left edge, or the middle or right edge with `"center"` or `"right"`; `y` is the top. `size` is the height of the line: its letters are smaller, and the middle of its capitals is half of it down. What is wider than `room` ends in three dots. |
| `measure(what, size, font)` | How wide and how tall that is |
| `cover(x, y, width, height, strength, radius, left, top, right, bottom, album)` | The cover of what is playing, or of an `album` by its number. `strength` is how solid it is, and the four after `radius` are the part of it to draw, from 0 to 1. All but the first four can be left out. `false` if there is none. |
| `picture(file, x, y, width, height, strength, radius, left, top, right, bottom)` | One of the skin's `pictures`, by the name of its file without the folder. With several drawings beside each other in one file, and a part of it at a time, it is animated. |
| `rgb(r, g, b, a)`, `hsv(h, s, v, a)` | A color from numbers between 0 and 1 |
| `fade(color, by)`, `mix(from, to, at)` | The same color more see-through, and one between two |

Of Lua there is `math`, `bit`, `table`, the simple parts of `string`, and `pairs`, `ipairs`, `pcall`, `setmetatable` and
such. There are no files, no network, no `require` and no patterns (`string.find`, `gsub`): a skin can come from anyone,
so a script sees nothing of beat or of your computer. One that takes longer than 60 milliseconds for a frame, more than
24 MB, or has an error is stopped, beat says why, and its own visualizer is there again until you save the file.
Shared skins take their scripts with them. In a browser beat always draws its own.

### Scripts behind and over the window

`background` and `overlay` name the same kind of script, which is then handed a `v.width` and a `v.height` as large as the window:

```json
{ "name": "Night train", "background": "landscape.lua", "overlay": "window.lua", "glass": 70, "glassPage": 60 }
```

The background moves while music plays. An overlay is drawn when something else is, so let it stand still or follow `v.playing`; clicks go through it. Keep
both simple: they are drawn for every frame, and a few hundred shapes are plenty.
