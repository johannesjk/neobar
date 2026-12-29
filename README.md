# NeoBar

A small native add-on for the MacBook Pro Touch Bar. [Deutsche Fassung](README.de.md)

> **Early version.** It runs on a 13-inch MacBook Pro (M2) with macOS 26.6. Other Macs are untested.

![The bar with projects, the volume slider, music, weather, the next hours and a video in full screen; drawn with sample content](Design/leiste.png)

![The companion in all its moods, with sample numbers](Design/claude-figur.png)

The seven looks, four rows each: playful, plain, dots, line, light, coloured glass and clear glass. Drawn with sample content and a neutral sign in place of the Claude mark.

![The seven looks with projects, a slider, the weather and the view for Pixel Buds](Design/designs.png)

## What it does

| Feature | State |
|---|---|
| **Companion:** a little flower pot at the right end shows whether Claude is thinking, working, done or waiting for you, and how much of your limits is used. A tap switches between NeoBar's bar and the front app's own keys, remembered per app; the bar folds into the companion and unfolds out of it. A long press shows all running chats | new, being tested |
| **Project at a glance:** every project has its own colour. When something changes, the pot takes that colour and briefly shows the project name and the state. If Claude asks you something, it stays until you have answered | works |
| **Brightness and volume:** large colourful keys with faces. Tap opens the slider, press and slide sets the level in one movement, with a haptic tick per step. Apple's own on-screen display follows live, and the slider opens in place while everything else moves together to make room. A tap on its face closes it, a tap elsewhere on the volume slider mutes | new, being tested |
| **Music card:** the blurred album cover is its background. A tap stretches it, with back, next and a progress line that travels as a wave like Android's and lies flat when paused. Drag it to any place in the song. The arrow at the left end, a tap on the cover or 12 quiet seconds close it | new, being tested |
| **Camera:** opens the macOS screenshot toolbar | new, being tested |
| **Projects:** one key per Claude project with a Claude Code session on this Mac, working ones first, waiting ones larger. A tap shows its chats, or opens the only one. When nothing works, your limits stand there. Chats without a project carry their folder's name. Sessions in the cloud or on other machines do not appear | opening a chat is untested |
| **Time and weather:** while the Claude app is not in front, the time and the weather take the place of the projects; a tap shows the next hours. Projects waiting for you stay visible, and a low battery shows its remaining time instead. The place is set in the menu. Data by [Open-Meteo.com](https://open-meteo.com), requested at most every 30 minutes and only while visible; it receives the place name you enter and coordinates rounded to about ten kilometres | new, being tested |
| **Appointments:** from 30 minutes before an appointment until five minutes after its start, a countdown takes the weather's place; a tap opens it in Apple's calendar. Needs calendar access, off by default. Appointments stay on your Mac | new, being tested |
| **Seven looks:** under "Design" in the menu, choose "Verspielt" (playful, with the little characters), "Schlicht" (plain, white symbols on grey), "Punkte" (dots: everything is made of small lamps on black, without tiles), "Linie" (line: words on black, and one glowing line below that shows states, levels and progress), "Licht" (light: white on black, with coloured light rising from the foot of the bar), "Farbiges Glas" (coloured glass: drops of glass over a run of dark colours, with levels as a liquid and a lens on the sliders; while something moves the drops run together, tear and wobble) or "Klares Glas" (clear glass: the same drops on black, coloured at their edges). Plain, line, light and both kinds of glass show the Claude mark instead of the flower pot, read from the Claude app on your Mac; without it a neutral symbol stands there | new, being tested |
| **Pixel Buds:** if the separate menu bar app [Muschel](https://github.com/johannesjk/muschel) runs on the same Mac and the buds are connected, a key shows their battery. A tap opens a view with both buds, the case and the noise modes. NeoBar itself never talks to the buds | new, being tested |
| **Start at login:** switch in the menu | new, being tested |
| **Apple's keys:** brightness, volume and screenshot can be hidden from the menu. Quitting NeoBar brings them back | works |
| **Haptics:** the trackpad motor clicks when you tap the Touch Bar | works, can be switched off |
| **Usage:** how much of your Claude limits is used | needs the optional module below |
| **Word suggestions:** three words while you type, computed on your Mac | experimental and off by default; switch it on in the menu |
| **Now playing:** Spotify and Apple Music | built, not yet tested with real playback |
| **YouTube Music** through a small Chrome extension | works |
| **YouTube videos** through the same extension: tap the card, or go full screen, and the video takes the whole bar. The line has a gap at every chapter and a hill over the most watched parts; under a finger you see the picture and chapter of that place. Also ten seconds back and on, subtitles, speed, time left and when the video ends. In full screen brightness and volume stay beside it | new, being tested |

NeoBar's bar covers the controls other apps put on the Touch Bar. A tap on the companion brings them to the front.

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

macOS ties permissions to the app's signature. With a code signing certificate named "NeoBar" in your keychain (a self-made one is enough) they outlast a rebuild. Without one the app is signed ad hoc, and you have to grant them again after building a new version.

### Optional: usage numbers

```bash
Tools/claude-hooks/install.sh
```

This adds a module to `~/.claude/skills/touchbar-usage`. It runs in every new Claude Code session and writes the reported limits (5 hours and week) to a local file. It reads no conversations. Remove it with `Tools/claude-hooks/uninstall.sh`.

### Optional: YouTube and YouTube Music

1. Run `Tools/ytmusic-host/install.sh`. It adds a small helper in `~/Library/Application Support/NeoBar` and registers it with Chrome.
2. Open `chrome://extensions` in the profile you use for YouTube and switch on Developer mode.
3. Click "Load unpacked" and choose the `Extension` folder. Leave the folder where it is.
4. Reload the open YouTube pages.

After an update of NeoBar, click the round arrow on the extension's card there and reload the YouTube pages once more.

The extension runs only on `music.youtube.com` and `www.youtube.com`. To remove it, run `Tools/ytmusic-host/uninstall.sh` and click "Remove" on `chrome://extensions`.

### Optional: hide the Siri button

```bash
Scripts/siri-button.sh hide
```

`Scripts/siri-button.sh show` brings it back.

## Undo everything

1. If "Apples Tasten ausblenden" is ticked in the NeoBar menu, untick it.
2. Choose "Beenden und Touch Bar zurückgeben" in the menu. All NeoBar items disappear at once.
3. If you used them, run `Scripts/siri-button.sh show` and `Tools/claude-hooks/uninstall.sh`, and remove the Chrome extension as described above.
4. If "Beim Anmelden starten" was ticked, untick it before quitting, or remove NeoBar in System Settings > General > Login Items.
5. Move `NeoBar.app` to the Trash.
6. Delete NeoBar's settings: `defaults delete io.github.johannesjk.neobar`. Only after step 1, because Apple's saved key layout is kept there too.
7. Remove its permissions in System Settings > Privacy & Security, under Calendars, Accessibility and Automation.
8. If you made a "NeoBar" certificate, delete it in Keychain Access.

NeoBar changes no system files.

## Privacy

- What you type is never stored or logged. Suggestions come from Apple's dictionary service on your Mac.
- Suggestions are off by default. When on, NeoBar reads the text just before the cursor. It skips protected password fields and common terminal apps. It cannot recognise a terminal inside an editor such as VS Code, or a password that a page shows in plain text. You can switch suggestions off for any app.
- NeoBar opens Claude Code's local session files and transcripts. From them it uses the status, the names of projects and folders, chat titles and the ids needed to open a chat. Prompts and answers are not kept or shown. The names of about 40 projects are saved with their colours in NeoBar's settings. None of this leaves your Mac.
- NeoBar itself goes online only for the weather, and only if you have entered a place. The Chrome extension may load the cover image from the address the page supplies, and for videos the thumbnail and the small preview pictures from YouTube's own image server. What you watch goes only to NeoBar on this Mac and is not stored.
- NeoBar and Muschel talk through local notifications of macOS. Other apps on your Mac can read these and imitate them. They hold only the battery levels, the noise mode and whether a bud is in its case.

## Battery

Low power use is a design goal: no polling, no endless animations. Idle, measured over 30 seconds on an M2: about 0.01 % CPU and 16 MB of memory. Typing has not been measured in the finished app yet. Measure it yourself:

```bash
Tools/measure/build.sh
Tools/measure/measure -b idle -d 60 NeoBar
```

## Limits

- NeoBar relies on private Apple interfaces, because there is no public way to add permanent Touch Bar items. It looks them up at run time and stays off if one is missing, but a macOS update can break it.
- Control Center, Spotlight and similar surfaces take the app region away from every Touch Bar app. NeoBar moves its bar over the full width for that time.
- macOS offers one slot for such items, left of Apple's own buttons, 56 × 30 points in size.
- Claude's session files and the links into its app are not documented either, so an update of Claude can break the project keys.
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
| `Tests`, `Scripts/test.sh` | automatic tests; they use pretend levels and leave display and sound alone |

## Licence

[MIT](LICENSE). To report a vulnerability, see [SECURITY.md](SECURITY.md).

NeoBar is an independent project. It is not affiliated with or endorsed by Apple, Anthropic, Google or Spotify. Claude and the Claude logo belong to Anthropic; the logo is not part of this repository. YouTube, YouTube Music and Pixel Buds are trademarks of Google. All other product names belong to their owners.
