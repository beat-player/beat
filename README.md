<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="packages/beat/assets/beat-logo-dark.svg">
    <img src="packages/beat/assets/beat-logo-light.svg" alt="beat" width="320">
  </picture>
</p>

<p align="center">
  <strong>A small, fast music player for the music you own.</strong>
</p>

<p align="center">
  <a href="https://github.com/beat-player/beat/releases/tag/nightly">Download</a> ·
  <a href="#features">Features</a> ·
  <a href="#screenshots">Screenshots</a> ·
  <a href="#build">Build</a>
</p>

![beat playing the home screen](docs/screenshots/home.png)

## Features

- **Tiny.** One 4 MB executable. No runtime, no browser.
- **Fast scans.** Covers and tracks show up while the library is still scanning, even on network drives.
- **Tags and smart playlists.** Tag tracks, build playlists from rules, or add tracks by hand.
- **Ten-band equalizer** with a preamp and a live spectrum. Paste or pick an [AutoEq](https://github.com/jaakkopasanen/AutoEq) profile to tune it for your headphones.
- **Crossfade** of up to 12 seconds that leaves albums gapless, and silence around songs skipped if you like.
- **Make it yours.** Change every color, or make them all from the cover that's playing. A skin is one small file that can bring its own visualizer, and classic Winamp skins (`.wsz`) work too. See [docs/themes.md](docs/themes.md).
- **MusicBrainz matching.** Right-click an album or track to fill in its tags and cover, and see every change before it is written.
- **Lyrics, in time.** Press `Ctrl+L` to sing along, word by word where that is known. They come from your files, LRCLIB or NetEase, and skins can show them anywhere.
- **Last.fm scrobbling.**
- **Voice control.** Press `Ctrl+T` and say what you want to hear, or turn on "Hey beat". It runs on your device and nothing you say leaves it. English only, not on iOS.
- **Plugins** in Lua: install a bundle from a URL or drop it in the plugins folder. See [docs/plugins.md](docs/plugins.md).
- **Updates itself.** Choose release or nightly builds in Settings.
- **Desktop and Android**, with media controls on the lock screen and minimize to tray where your desktop has one.

## Screenshots

<p align="center">
  <a href="docs/screenshots/library.png"><img src="docs/screenshots/library.png" width="49%" alt="Library album grid"></a>
  <a href="docs/screenshots/album.png"><img src="docs/screenshots/album.png" width="49%" alt="Album page with its tracks"></a>
  <br>
  <a href="docs/screenshots/now-playing.png"><img src="docs/screenshots/now-playing.png" width="49%" alt="Now playing"></a>
  <a href="docs/screenshots/playlists.png"><img src="docs/screenshots/playlists.png" width="49%" alt="Playlists and tags"></a>
</p>

<p align="center">
  <img src="docs/screenshots/mobile.png" width="260" alt="beat on a phone">
</p>

## Install

Grab your platform's file from [Releases](https://github.com/beat-player/beat/releases), or from [nightly](https://github.com/beat-player/beat/releases/tag/nightly) for the newest build.

| Platform | Download                                       |
| -------- | ---------------------------------------------- |
| Windows  | `beat-windows-*.zip`                           |
| macOS    | `beat-macos-*.zip`                             |
| Linux    | `.AppImage`, `.flatpak`, or `beat-linux-*.zip` |
| Android  | `beat-android-*.apk`                           |

beat needs a Vulkan driver, except on macOS, where it brings its own. Builds are unsigned: on macOS, open it once and then allow it in System Settings → Privacy & Security; on Windows, click past SmartScreen.

Flatpak: `flatpak install --user beat-linux-x86-64.flatpak`. It updates by installing a newer bundle.

### Shortcuts

| Key                 | Does                |
| ------------------- | ------------------- |
| `Space`             | Play or pause       |
| `←` `→`             | Seek                |
| `/`                 | Search              |
| `Ctrl` + `,`        | Settings            |
| `Ctrl` + `O`        | Choose a folder     |
| Arrows, `Tab`, `Enter` | Go around and press |
| `h` `j` `k` `l`, `f` | The same, as in vim |
| `?`                 | All the others      |

Everything can be done without a mouse, with beat's own keys or those of Spotify, YouTube Music, Winamp, MusicBee or Vim: see [docs/keys.md](docs/keys.md).

## Performance

4,096 tracks (12 GB) on a Google Drive mount, Intel i7-9700F, Linux.

|                      |         |
| -------------------- | ------- |
| Executable           | 4.1 MB  |
| Memory, empty        | ~130 MB |
| Memory, full library | ~166 MB |
| Rescan               | 0.3 s   |
| First scan           | ~18 s   |

## Build

Needs [lde](https://lde.sh/docs/general/setup/installation), a C compiler, and `glslang`.

```sh
lde run -C packages/beat      # run from source
lde compile -C packages/beat  # build the executable
lde test -C packages/beat     # run the tests

lde compile -C packages/beat --target web --outfile web  # a page: serve the folder over https
```

In a browser, beat plays the folder you give it; nothing is uploaded. It needs WebGPU. Chrome and Edge remember the folder, others ask for it again after a reload. A page can't change your files, so editing tags and deleting tracks are left out.

`BEAT_STORE=play LDE_ANDROID_PACKAGE=dev.bycruz.beat` makes the Google Play version: Play updates it, and it does not install or load outside plugins.

## Status

beat is early software and only nightly builds are available, so behavior can change between builds. Report bugs and ideas in [Issues](https://github.com/bycruz/beat/issues).

## License

[MIT](LICENSE). The text font is [Quicksand](https://github.com/andrew-paglinawan/QuicksandFamily), under the SIL Open Font License, and the icons are [Phosphor](https://phosphoricons.com), under MIT, and [Material Symbols](https://fonts.google.com/icons), under Apache 2.0.
