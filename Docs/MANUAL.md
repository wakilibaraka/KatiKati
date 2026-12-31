# KatiKati user manual

This manual shows the main parts of KatiKati and how to use them. It matches the app on `main` in December 2026. Screenshots are in [`Docs/assets/manual/`](assets/manual/).

## 1. What KatiKati is

KatiKati is a workspace for macOS 15 and later. It gives you:

- a **Dock** with one card for each open window, plus widgets for weather, music, apps, files and quick tools;
- a **Notch** view with calendar, music, shelf and other pages;
- **SideDeck**, a full-height panel with windows, weather, notifications, downloads, storage, dictionary, translation and more;
- a **Menu Bar Hub** with system status, audio and quick settings;
- **window tiling**, a **Launcher**, **Radio Dial / Command Bar**, **audio source control** and **Settings**.

KatiKati owns the workspace. The separate **Wijeti** app owns wallpapers, lock screen and desktop widgets.

## 2. Install and first run

1. Open the KatiKati app from `build/DerivedData/Build/Products/Debug/KatiKati.app` (dev build) or from the release package.
2. On first launch, allow the permissions you want to use. Most features need **Accessibility**. Some need **Screen Recording**, **Location** or **Notifications**.
3. Open **Settings** (gear icon in the menu bar or SideDeck) to choose the notch preset, Dock layout, SideDeck edge and shortcuts.

The build is signed locally. It is not notarized.

## 3. Desktop overview

![KatiKati on a clean desktop: Notch resting wings at top, menu bar items, and the modular Dock at the bottom](assets/manual/01-overview-desktop.png)

- **Notch resting wings** sit on both sides of the camera housing and show summary values such as free memory and battery.
- **Menu bar items** show KatiKati status, audio and quick settings.
- **Dock** sits at the bottom of the screen. It holds the taskbar cards, app icons and the utility chips.

## 4. Notch: resting and expanded

![Notch resting wings on the left and the expanded Notch view on the right](assets/manual/02-notch-resting-and-expanded.png)

- **Resting wings** show small live values. Click them to open the related page.
- **Click the Notch** to expand it. The expanded Notch shows pages such as the music card and the calendar.
- Choose one of the notch presets in **Settings › Notch**: Liquid (default), Full, Compact, Dynamic Island, FunNotch, Workspace, Lintel and Spacious.
- Use `DOCK_OPEN_NOTCH_PAGE=<page>` and `DOCK_NOTCH_STAY_OPEN=1` only for testing. They are debug switches.

## 5. The modular Dock

![The KatiKati Dock with taskbar cards and utility chips](assets/manual/03-modular-dock.png)

The Dock contains, from left to right, the widgets and cards for the current layout:

- **Weather** widget and **Now Playing** widget.
- **Taskbar cards**: one card for each open window. Click a card to switch to that window.
- **Apps** area with running and pinned apps.
- **Drawer** and **Shelf** for files and less-used apps.
- **Utility chips** on the right: screenshot, clipboard, dictionary (`Aa`), translation (`Aあ`), terminal, downloads, trash and the Wi-Fi quick button.

Click a chip to open its popup. You can change the Dock layouts in **Settings › Dock Layout**. The available layouts are Windows, Split 3, Split 4, Split 5 and Centered.

## 6. SideDeck

![SideDeck Dashboard, Translation and Dictionary pages](assets/manual/04-sidedeck-dashboard.png)

- Open **SideDeck** from its handle at the screen edge. It has pages for Dashboard, Windows, Notifications, Downloads, Storage, Weather, Dictionary, Translation and others.
- The **Dashboard** page shows weather, edge controls (volume, brightness), today, downloads, storage, notifications and translation in one view.
- Change the panel size from the header: Compact, Standard, Expanded and Full Screen.
- To open a page directly for testing, use `DOCK_OPEN_DECK=<page>` with one of `dashboard`, `translation` or `dictionary`.

## 7. Translation, Dictionary and OCR

![The floating Translation panel and the SideDeck Translation page with the OCR scan button](assets/manual/05-translation-and-ocr.png)

- Click the **translation chip** (`Aあ`) in the Dock to open the **floating Translation panel**. Type text, then click **Translate**. The panel shows the result, **Copy**, **Read Aloud**, **Stop** and a **Recent** list with **Clear History**.
- The **scan button** next to **Translate** starts **OCR**: select an area on the screen and KatiKati reads the text and puts it in the text box.
- Source and target language can be **Automatic** or set by hand.
- The **dictionary chip** (`Aa`) opens the dictionary lookup. Type a word and press Return.
- SideDeck has the same **Translation** and **Dictionary** pages with more room.

The live OCR flow was not fully tested on hardware in this pass. See section 14.

## 8. Status Trio and the menu bar

![Menu bar status items and the Status panel popover](assets/manual/06-status-trio-and-menubar.png)

- The **Status Trio** rings in the menu bar show live system values such as memory use.
- Click the ring item to open the **Status panel**. It shows battery, Wi-Fi, VPN, Bluetooth, volume, audio output and input, and app version.
- From the panel you can open **Settings**.
- KatiKati can hide and reveal menu bar items on its own. This does not need Thaw.

## 9. Window management and tiling

- Use the **Window Layouts** picker to snap the front window. It can follow the pointer or open as a full-screen overlay. Arrow keys select a zone and Return applies it.
- Use the numbered cards for direct shortcuts: `1` through `9` and `0`.
- **Settings › Window Management** holds tiling presets, gaps and margins. The 9 tiling presets include `ribbon`, which shows two columns and parks the other columns at the screen edge with a 1 pt peek.
- Drag cards in the taskbar to reorder them. Multi-display setups can show one bar that follows the pointer or one bar per display.

## 10. Launcher, Command Bar and shortcuts

- **Double-tap left Command** to open the **Launcher**. Type a name, then press Return to open the app or item. Press Escape to close.
- The **Command Bar** gives the same quick access from the Dock and SideDeck.
- **`⌥⇧⌘D`** shows or hides the Dock.
- See **Settings › Shortcuts & Input** for all shortcuts and for the per-app quit rules.

## 11. Per-app quit and idle rules

In **Settings › Shortcuts & Input**, the **Quit on Close & Idle Apps** card has one row per app:

- The three switches control **Skip Hold**, **Own ⌘Q** and **Quit on Close**.
- The **clock menu** on each row sets an idle rule for that app: Default, Keep, Notify, Hide or Quit.
- Inside the **Idle After** submenu you can set an idle delay for that app only: Default, 5m, 15m, 30m or 60m. A delay for an app with no rule starts as **Notify**. The per-app delay works even when the global **Idle Apps** picker is Off.
- To remove an app from the table, click the `x` at the end of its row.

## 12. Audio

- Open the music card in the Notch, or the Now Playing widget in the Dock, to control playback.
- When more than one audio source plays, the Notch music card shows a **source pill** and a secondary strip with mute and volume controls.
- Audio arbitration can be set to **Manual Mix** (default) or **Auto-pause**.

## 13. Settings

![KatiKati Settings window: sidebar and the General & Language page](assets/manual/07-settings-window.png)

- Settings has a sidebar on the left and a search field at the top. Type in the search field to find a setting.
- The window can be resized. KatiKati remembers the window size and the selected page.
- Some pages show a live stage preview next to the controls.
- Pages include General & Language, Permissions, Shortcuts & Input, Keyboard, Key Visualizer, Mouse, Backup & Sync, Notifications, Advanced & Diagnostics, AI Tracking, Dock, Menu Bar, Notch, Sidebar, Quick Access and more.

## 14. Privacy, permissions and limits

- **Accessibility** is needed to move and read windows.
- **Screen Recording** is needed for thumbnails and capture.
- Clipboard history is in memory only and is off by default.
- KatiKati does not fake hardware tests. The following need a person and real hardware, and were not tested in this pass:
  - OCR screenshot translation end to end.
  - The multi-source audio pill with two sources playing.
  - Deep Wi-Fi, Bluetooth, Battery and Audio popovers in the Status panel.
  - Smart Home pairing (HomeKit and Matter).
  - Notarization and the release Sparkle key.

## 15. Troubleshooting

- **A feature asks for a permission again:** open **Settings › Permissions** and grant it, then restart the app.
- **The Dock is missing:** press `⌥⇧⌘D` to show it.
- **The Launcher does not open:** check that **Settings › Shortcuts & Input** uses the default left-Command double-tap trigger.
- **SideDeck opens on the wrong screen:** pin it to a display in **Settings › SideDeck** or let it follow focus.
- **Run the builder's checks:** see [README.md](../README.md) for the build, test and live check commands.

## 16. Screenshot list

| File | Shows |
| --- | --- |
| `01-overview-desktop.png` | Clean desktop: Notch resting wings, menu bar items, Dock |
| `02-notch-resting-and-expanded.png` | Resting wings and expanded Notch view |
| `03-modular-dock.png` | Modular Dock with taskbar cards and utility chips |
| `04-sidedeck-dashboard.png` | SideDeck Dashboard, Translation and Dictionary |
| `05-translation-and-ocr.png` | Floating Translation panel and the SideDeck OCR scan button |
| `06-status-trio-and-menubar.png` | Status Trio rings in the menu bar and the Status panel |
| `07-settings-window.png` | Settings window, General & Language page |

The user request text ended at item 06. File `07` is an extra added in this pass. The screenshots use the debug build of 2026-12-29/31; the version number on screen can differ from the release version.
