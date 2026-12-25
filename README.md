# XDeck

[![license](https://img.shields.io/github/license/morishin/XDeck)](LICENSE)

<img width="120" height="120" alt="XDeck-iOS-Default-1024x1024@1x" src="https://github.com/user-attachments/assets/b0076952-c7b4-4024-a337-8df37c05f88c" />

An 𝕏 client app for macOS as a TweetDeck alternative (with Ad-Blocking).

[Download](https://github.com/morishin/XDeck/releases/latest)

![スクリーンショット 2024-06-14 0 25 40](https://github.com/morishin/XDeck/assets/1413408/855cbc09-8b2e-4f68-8f7d-1952f3daf060)

## Installation

Download from [Releases](https://github.com/morishin/XDeck/releases/latest), or install via [Homebrew](https://brew.sh/):

```sh
brew install --cask xdeck
```

## Settings

Press `⌘,` to open the settings window.

| Tab | What you can change |
|---|---|
| General | Theme (System / Light / Dark), column width, Hide ads, Autoplay videos, Reset to Defaults |
| Columns | Add, remove, edit and drag to reorder columns, and how often each one refreshes |
| Rules | Your own CSS and JavaScript for the columns you choose |
| About | Version and update check |

Theme, column width, Hide ads, the order of the columns and how often they refresh are shown right away, and kept with **Save** (or undone with **Cancel**). Other changes apply with **Save & Restart**.

Zoom and refresh are in the View menu, with their shortcuts. The version, the Update button and the settings button are at the top right of the window.

When the columns are wider than the window, scroll horizontally over any column to move between them.

### Automatic refresh

Each column refreshes at its own interval. The dial above a column fills up until the next refresh. Click it to change the interval or refresh right away.

A column that's due waits while you're using it: when it's scrolled down, showing another page or an open dialog, playing a video with sound, or holding text you're writing. The dial then shows a pause sign, and the column refreshes once you're done. Nothing refreshes while the window is hidden.

By default, For You and Following refresh every minute, Notifications every 5 minutes, and Profile and custom columns never. X fetches new posts without loading the page again where it can. Other pages, such as lists and other websites, are loaded again.

### Opening X links from other apps

XDeck shows an X link from another app in the leftmost X column. The back button on X returns to where the column was.

```sh
open -a XDeck 'https://x.com/Apple'
open 'xdeck://x.com/Apple'
```

`x.com` and `twitter.com` links are supported. XDeck doesn't register itself as a web browser. In an app that routes links, such as Velja or Finicky, either choose XDeck as the app to open with, if it lets you, or add a rule that replaces `https://` with `xdeck://`.

### Custom CSS and JavaScript

In the Rules tab, add a rule with CSS and/or JavaScript and check the columns it applies to. CSS stays applied; JavaScript runs once each time a column loads.

> [!WARNING]
> JavaScript runs inside your logged-in X page. Don't paste code you don't understand — it can take over your account.

The code is stored as files, so you can also edit it in your own editor: `rules/<rule id>/style.css` and `script.js`.

### settings.json

The settings are stored in `settings.json`, and you can edit it by hand too. **Open Settings Folder** in the settings window shows it. Restart XDeck to apply changes.

```json
{
  "$schema": "./schema.json",
  "columnWidth": 450,
  "theme": "system",
  "columns": [
    {
      "type": "following"
    },
    {
      "type": "forYou"
    },
    {
      "type": "notifications"
    },
    {
      "type": "profile"
    },
    {
      "type": "custom",
      "url": "https://x.com/i/lists/123456789"
    }
  ]
}
```

| Key | Value |
|---|---|
| `columns` | List of columns. `type` is `following`, `forYou`, `notifications`, `profile` or `custom` (with `url`) |
| `columns[].refreshInterval` | Seconds between automatic refreshes (at least 15), or `0` for never. Without it, the column type's default applies |
| `columnWidth` | Fixed column width. Without it, the columns share the window width |
| `theme` | `"system"` (default), `"light"` or `"dark"` |
| `hideAds` | `true` hides ads |
| `videoAutoplay` | `false` stops videos from playing automatically |
| `rules` | Custom CSS / JavaScript rules, managed in the Rules tab |
