# NeoBar

A small native add-on for the MacBook Pro Touch Bar. [Deutsche Fassung](README.de.md)

> **Early version.** It runs on a 13-inch MacBook Pro (M2) with macOS 26.6. Other Macs are untested.

![The companion in all its moods, with sample numbers](Design/claude-figur.png)

## What it does

| Feature | State |
|---|---|
| **Companion:** a little flower pot that shows whether Claude is thinking, working, done or waiting for you. Long press opens the controls | works |
| **Project at a glance:** every project has its own colour. When something changes, the pot takes that colour and briefly shows the project name and the state. If Claude asks you something, it stays until you have answered | new, being tested |
| **All chats:** a tap shows one button per Claude Code session running on this Mac, with project and chat title if there is one. Tapping it should open that chat. With nothing running, the tap opens the Claude app. Sessions in the cloud or on other machines do not appear | new, opening a chat is untested |
| **Brightness and volume:** drag sideways on the companion. Starting on its left half sets the brightness, on its right half the volume. A colourful slider opens, with a face that plays along | new, gesture being tested |
| **Controls:** both sliders, media buttons and screenshot in one bar. Tapping the volume slider mutes. Apple's own brightness, volume and screenshot buttons can be hidden from the menu; a little camera beside the companion then opens the same screenshot toolbar. Quitting NeoBar brings Apple's buttons back | new, being tested |
| **Claude bar:** new chat, new Code session, stop, and one mark per running session while the Claude app is in front, with your limits beside them | works; stop is untested |
| **Haptics:** the trackpad motor clicks when you tap the Touch Bar | works, can be switched off |
| **Usage:** how much of your Claude limits is used | needs the optional module below |
| **Word suggestions:** three words while you type, computed on your Mac | experimental and off by default; switch it on in the menu |
| **Now playing:** Spotify and Apple Music | built, not yet tested with real playback |
| **YouTube Music** through a small Chrome extension | built, not yet tested in real Chrome |

Controls that other apps put on the Touch Bar keep working. While a NeoBar bar is open it covers them; close it and they are back.

## Install

You need macOS 26 and the Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/johannesjk/neobar.git
cd neobar
Scripts/build-app.sh
open build/NeoBar.app
```

NeoBar lives in the menu bar, where you find all settings.

### Permissions

| Permission | Used for | Without it |
|---|---|---|
| Accessibility | word suggestions, stop | those two are off |
| Automation (Spotify, Music) | playback buttons, Apple Music artwork | title and artist still show |

macOS ties permissions to the app's signature. After building a new version you have to grant them again.

### Optional: usage numbers

```bash
Tools/claude-hooks/install.sh
```

This adds a module to `~/.claude/skills/touchbar-usage`. It runs in every new Claude Code session and writes the reported limits (5 hours and week) to a local file. It reads no conversations. Remove it with `Tools/claude-hooks/uninstall.sh`.

### Optional: YouTube Music

1. Run `Tools/ytmusic-host/install.sh`. It adds a small helper in `~/Library/Application Support/NeoBar` and registers it with Chrome.
2. Open `chrome://extensions` in the profile you use for YouTube Music and switch on Developer mode.
3. Click "Load unpacked" and choose the `Extension` folder. Leave the folder where it is.
4. Reload YouTube Music.

The extension runs only on `music.youtube.com`. To remove it, run `Tools/ytmusic-host/uninstall.sh` and click "Remove" on `chrome://extensions`.

### Optional: hide the Siri button

```bash
Scripts/siri-button.sh hide
```

`Scripts/siri-button.sh show` brings it back.

## Undo everything

1. If "Apples Tasten ausblenden" is ticked in the NeoBar menu, untick it.
2. Choose "Beenden und Touch Bar zurückgeben" in the menu. All NeoBar items disappear at once.
3. If you used them, run `Scripts/siri-button.sh show` and `Tools/claude-hooks/uninstall.sh`, and remove the YouTube Music extension as described above.
4. Move `NeoBar.app` to the Trash.

NeoBar changes no system files.

## Privacy

- What you type is never stored or logged. Suggestions come from Apple's dictionary service on your Mac.
- Password fields and terminals are never read. You can switch suggestions off for any app.
- From Claude's session files NeoBar takes only the status, not the conversation.
- NeoBar itself makes no network requests. The YouTube Music extension may load the cover image from the address the page supplies.

## Battery

Low power use is a design goal: no polling, no endless animations. Idle, measured over 30 seconds on an M2: about 0.01 % CPU and 16 MB of memory. Typing has not been measured in the finished app yet. Measure it yourself:

```bash
Tools/measure/build.sh
Tools/measure/measure -b idle -d 60 NeoBar
```

## Limits

- NeoBar relies on private Apple interfaces, because there is no public way to add permanent Touch Bar items. It looks them up at run time and stays off if one is missing, but a macOS update can break it.
- macOS offers one slot for such items, left of Apple's own buttons, 56 × 30 points in size.
- Apple Podcasts offers no usable interface, so it is not supported.

## Code

| Folder | Content |
|---|---|
| `Sources/NeoBar` | the app: menu and wiring |
| `Sources/TouchBarBridge`, `TouchBarUI` | private interfaces and everything visible |
| `Sources/SuggestionEngine`, `TextMonitor` | word suggestions and reading the current word |
| `Sources/NowPlaying`, `Extension`, `Tools/ytmusic-host` | music |
| `Sources/ClaudeStatus`, `ClaudeCompanion`, `ClaudeActions` | Claude's status, the figure, the buttons |
| `Sources/Haptics` | trackpad feedback |
| `Tools/measure` | power measurement |

NeoBar is an independent project. It is not affiliated with or endorsed by Apple or Anthropic. No licence has been chosen yet.
