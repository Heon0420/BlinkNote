# BlinkNote

<p align="center">
  <img src="icon.png" width="128" alt="BlinkNote Icon">
</p>

<h1 align="center">BlinkNote</h1>

<p align="center">
  <strong>Just a note. Nothing more.</strong>
</p>

<p align="center">
  A minimal, lightweight scratchpad for macOS.
</p>

![BlinkNote](banner.png)

Sometimes, you just need to jot something down.

Full-featured note-taking apps can feel unnecessarily complex when all you need is a quick note. BlinkNote is a minimal, lightweight macOS scratchpad designed for those moments.

No unnecessary features. Just a simple place to write.

## What’s new in 1.3

[Download BlinkNote 1.3 for Apple Silicon](https://github.com/Heon0420/BlinkNote/releases/download/v1.3/BlinkNote-1.3-AppleSilicon.dmg)

- Open a separate window with **⇧⌘N** or right-click the running app in the Dock and choose **New Tab**.
- Drag a tab outside its window to preview the note. Release to open it in a new window, or drag it back to cancel.
- BlinkNote restores each window’s tabs when you reopen the app. Closing one window moves its notes into a remaining window.
- The **+** button follows the last tab and stays in the upper-right corner when the row fills up.

## Features

- Minimal and intuitive interface
- Multiple windows with draggable tabs
- Local autosave
- Closed-tab recovery

## Platform

- macOS
- Apple Silicon

## Highlights

- Capture notes in tabs. Each tab takes its title from the first line of the note.
- Close a tab with **⌘W** and bring it back with **⌘Z**. **⇧⌘T** reopens a closed tab even after you’ve edited another note. Closed-tab history is kept for the current session.
- Search the current note with **⌘F** or the tabs in the current window with **⇧⌘F**.
- Use bold, underline, checklists, and numbered lists.
- Close the current window with **⌥⌘W**.
- Export the current note as UTF-8 text with **⌘S**.
- Use English, Korean, Simplified or Traditional Chinese, Japanese, or Spanish. The first launch follows the system’s primary language and falls back to English. To override it, choose **BlinkNote → Settings…** (⌘,), select a language, save, then reopen the app.

## Install

Requires macOS 13 or later on an Apple Silicon Mac.

1. Download the DMG from the [latest release](https://github.com/Heon0420/BlinkNote/releases/latest).
2. Drag **BlinkNote** to **Applications**.
3. Open **BlinkNote** from Applications and eject the installer.

If you’re upgrading from 잠깐 메모, quit it before opening BlinkNote. BlinkNote reads the existing local notes at `~/Library/Application Support/local.jottemp.scratchpad/Notes.json`.

The current DMG is locally signed and has no Apple notarization. For a public download, sign with a Developer ID and notarize the disk image using Apple’s [distribution guide](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution).

## Build from source

Use an Apple Silicon Mac with Apple Command Line Tools and Swift 6.

```sh
bash build.command
bash test.command
```

The app is written to `build/BlinkNote.app`. To reproduce the drag-to-install disk image, use Python 3.9+ and install the pinned packaging tools in a virtual environment.

```sh
python3 -m venv .venv
.venv/bin/pip install -r Packaging/requirements.txt
BLINKNOTE_DMGBUILD="$PWD/.venv/bin/dmgbuild" bash package-dmg.command
```

The disk image is written to `dist/`. If you have a Developer ID Application identity, set `BLINKNOTE_DEVELOPER_ID` before building. Rebuild the app before packaging to pick up that signature. For public distribution, follow Apple’s guide to sign, submit, and staple the finished DMG.
