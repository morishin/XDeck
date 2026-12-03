# XDeck

[![license](https://img.shields.io/npm/l/svelte.svg)](LICENSE)

<img width="120" height="120" alt="XDeck-iOS-Default-1024x1024@1x" src="https://github.com/user-attachments/assets/b0076952-c7b4-4024-a337-8df37c05f88c" />

An 𝕏 client app for macOS as a TweetDeck alternative (with Ad-Blocking).

[Download](https://github.com/morishin/XDeck/releases/latest)

![スクリーンショット 2024-06-14 0 25 40](https://github.com/morishin/XDeck/assets/1413408/855cbc09-8b2e-4f68-8f7d-1952f3daf060)

## Installation

Download from [Releases](https://github.com/morishin/XDeck/releases/latest), or install via [Homebrew](https://brew.sh/):

```sh
brew install --cask xdeck
```

## Configuration

`⌘,` and edit `settings.json`.

Example

```json
{
  "$schema": "./schema.json",
  "columnWidth": 450,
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

You can edit these settings in XDeck (⌘,) or by editing `settings.json` directly. Changes apply after restarting XDeck.

### Custom CSS and JavaScript

In the Rules tab of the settings, add a rule with CSS and/or JavaScript and check the columns it applies to. CSS stays applied; JavaScript runs once each time a column loads.

> [!WARNING]
> JavaScript runs inside your logged-in X page. Don't paste code you don't understand — it can take over your account.

The code is stored as files next to `settings.json`, so you can also edit it in your own editor: `rules/<rule id>/style.css` and `script.js`.

Optional: `"theme"` is `"system"` (default), `"light"` or `"dark"`.

Optional: `"showBottomBar": false` hides the bar under the columns. Settings stay available with `⌘,`, and updates can be checked in its About tab.

Optional: `"videoAutoplay": false` stops videos from playing automatically (restart XDeck to apply). When the key is missing, they autoplay as before.
