<img src="docs/icon.png" width="96" alt="">

# Clipanda

**English** · [Türkçe](README.tr.md)

Clipanda (formerly Pano) is a lightweight clipboard history app for macOS. It lives in the menu bar, remembers the text, images, links and files you copy, and pastes any of them back with the keyboard.

> The interface is available in English and Turkish. It follows your macOS language (Turkish if that is your first language, English otherwise). To switch, open **Settings › General** and use **Dil / Language**.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/panel-dark-en.png">
  <img src="docs/panel-light-en.png" width="828" alt="The Clipanda panel: clipboard history on the left, preview on the right">
</picture>

## Features

- **Three tabs:** text and files, images, and links, with search across your history.
- **Direct paste:** pick an item and Clipanda pastes it into the app you were using. You can also paste as plain text.
- **Formatting kept:** HTML and RTF formatting is stored and pasted back as copied.
- **Images:** copied images and screenshots appear in a grid with a preview.
- **Pinning:** pinned items stay at the top and are not removed by the history limit.
- **Clearing:** use the trash button in the panel, **Clear History…** in the menu bar, or Settings. Clipanda always asks first, because clearing cannot be undone. If you have pinned items, it asks whether to delete them too; in **Settings › General**, **Pinned items when clearing** can be set to **Ask every time** (default), **Keep** or **Delete**.
- **Editing and undo:** edit saved text, and undo a deletion with ⌘Z while the panel is open.
- **Custom shortcuts:** change the global shortcut and most panel shortcuts in Settings.
- **History size:** 100, 250, 500 (default), 1000 or 2000 items.
- **Two languages:** English and Turkish, switched without restarting.

## Uses very few resources

| | Measured |
| --- | --- |
| Memory in the menu bar | about 20 MB |
| Memory with the panel open | about 30 MB |
| Processor while idle | under 0.1% |
| App size | 2.7 MB |

Measured with Clipanda 3.1.0 and about 500 saved items on a Mac with an M4 chip and macOS 26. Your numbers may differ, and copying large images uses more memory.

## Requirements

- macOS 13 Ventura or later
- A Mac with Apple silicon (Intel Macs are not supported)
- Xcode Command Line Tools, to build from source

## Install from source

There is no prebuilt download yet. If you do not have the Command Line Tools, install them first:

```bash
xcode-select --install
```

Download or clone this repository, open Terminal in its folder, then build and install:

```bash
./build.sh --install
```

This builds the app, copies it to `/Applications` and opens it. If a version is already installed, it is saved as a zip file in `build/` first. To build without installing, run `./build.sh`. The result is `build/Clipanda.app`.

The script signs the app with the first code signing certificate in your keychain. If there is none, it uses an ad hoc signature, and macOS may ask for the Accessibility permission again after each update.

## Upgrading from Pano

Pano is now called Clipanda. Install it the same way, with `./build.sh --install`. **You keep your history:** on first launch your text, images, pins and settings are copied over. If the copy fails, Clipanda says so and lets you retry, start with an empty history or quit.

macOS treats Clipanda as a new app, so **you must grant the Accessibility permission again**. If you used "Open at Login", turn it on again too.

The installer saves the old `Pano.app` as a zip file in `build/` and then removes it. Clipanda and Pano do not record side by side: Clipanda asks Pano to quit. The old data folder `~/Library/Application Support/Pano` stays as a fallback. It is deleted, together with Pano's settings, at the first launch more than 14 days after the copy, or when you clear the history ("Clear History…"). If you chose to start with an empty history, it is never deleted for you.

## Accessibility permission

Clipanda needs this permission only to press ⌘V for you in the app you were using. Without it, the selected item is still copied and you can paste it yourself.

To allow it, open **System Settings › Privacy & Security › Accessibility** and turn on Clipanda.

## Default shortcuts

| Shortcut | Action |
| --- | --- |
| ⇧⌘C | Show the history (works in any app) |
| ↩ | Paste the selected item |
| ⇧↩ | Paste as plain text |
| ⌘1 to ⌘9 | Paste one of the first nine items |
| ⌘C | Copy without pasting |
| ⌘P | Pin or unpin |
| ⌘E | Edit |
| ⌘⌫ | Delete |
| ⌘Z | Undo a deletion |
| ⌘O | Open a link in the browser |
| ⇥ or ⌃1 to ⌃3 | Switch tabs |
| ⎋ | Close the panel |

## Privacy

- Clipanda has no account, analytics or sync, and its code makes no network requests. Opening a link hands it to your browser.
- The history is stored in `~/Library/Application Support/Clipanda`. Only your macOS user account has permission to read these files, but **they are not encrypted by Clipanda**. Anything you copy, including a password, can end up there.
- Clipanda skips content that apps mark as confidential or temporary, as many password managers do, and content copied from Keychain Access and the Passwords app. A password copied from an app that does not mark it is saved.
- You can pause recording from the menu bar at any time.

## Uninstall

Quit Clipanda and move it from `/Applications` to the Trash. To remove your history as well, delete the `~/Library/Application Support/Clipanda` folder, and the old `Pano` folder next to it if it is still there. This cannot be undone once the Trash is emptied.

## Development

Clipanda is written in Swift with AppKit and has no third-party dependencies or Xcode project.

```bash
./test.sh
```

The tests use a temporary folder, separate settings and a private clipboard, so they do not touch your own history. To run some of them, add part of a test name, for example `./test.sh Depo`. Keep the screen unlocked while they run: macOS does not finish window animations on a locked screen, and three panel tests then fail.

The pictures above are drawn by the real panel code with made-up sample content, in both languages and both appearances. To regenerate them:

```bash
./Tools/readme-images.sh
```

The design notes are in Turkish: [SPEC.md](SPEC.md), [SPEC-v2.md](SPEC-v2.md) and [SPEC-v3.md](SPEC-v3.md). Later files override earlier ones.

## License

[MIT](LICENSE)
