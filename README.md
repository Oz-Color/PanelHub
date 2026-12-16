# Panel Hub

**[Download Panel Hub (DMG)](https://github.com/Oz-Color/PanelHub/releases/latest/download/PanelHub.dmg)** · [all releases](https://github.com/Oz-Color/PanelHub/releases)

Panel Hub is a menu bar app that lets a Blackmagic DaVinci Resolve Micro Color Panel drive apps made for Tangent panels: Pomfort Livegrade, Livegrade Frontier and Silverstack XT, DaVinci Resolve, and any other app through keyboard shortcuts and menu commands. Each app gets its own mapping, which you edit on a drawing of the panel. It can also run a Tangent Element set, for custom mapping inside DaVinci Resolve.

Open the DMG and drag Panel Hub to Applications. macOS 13 or later, Apple Silicon and Intel. Signed by Oz Color Shop and notarized by Apple.

## How it works

Tangent apps talk to Tangent Hub, the small background app that runs Tangent panels. Panel Hub takes its place while the Micro Color Panel is plugged in (USB or Bluetooth), so the apps see a Tangent panel and Panel Hub turns your moves on the Micro into theirs. Unplug the panel, pause Panel Hub or quit it, and Tangent Hub comes back. If you have no Tangent software installed, nothing needs to come back.

- **Pomfort apps** (Livegrade, Livegrade Frontier, Silverstack XT) connect when they start. Open them after Panel Hub is running, or relaunch them.
- **DaVinci Resolve**: set Resolve's control panel to **Tangent Element** (DaVinci Resolve > Preferences > Control Panels). Panel Hub poses as an Element set, and Resolve reconnects by itself within about 20 seconds. Resolve actions are picked by name; Panel Hub switches Resolve's panel pages for you.
- **Any other app**: buttons send keyboard shortcuts or press items of the app's menu bar; knobs and rings send one key per direction. Add an app with **Add App** in the Mapping window. **Any Other App** is used when nothing else applies.

Which app gets the panel: the app in front, if it has a preset; otherwise the last Tangent app that was in front. **Any Other App** only takes over when no Tangent app is connected.

Keyboard shortcuts and menu commands need Panel Hub allowed in System Settings > Privacy & Security > Accessibility. Panel Hub asks the first time you assign one.

## Mapping window

**Mapping…** in the menu bar menu (⌘M) opens a drawing of the panel. It follows the app you work in and shows its icon.

- Select a control by clicking it, or by touching it on the real panel. Drag one control onto another to swap them.
- What a control can do: a Tangent parameter, action, menu or mode; a Resolve action; a keyboard shortcut (it repeats while held, like a key); a menu command; a Stream Deck action; Shift, Fine, or a wheel speed switch.
- Per control: sensitivity, acceleration (up to 5) and invert. Per app: overall ball, ring and knob speed in the settings popover.
- One click puts Lift / Gamma / Gain or CDL Offset / Power / Slope on all three balls and rings.
- A Shift layer, and Fine with its own speed. Each works while held or toggles on and off. A wheel speed button makes one wheel, or all three, faster or slower.
- A button can carry its own display name, shown on the drawing and on screen.
- Banks: a bank button switches knobs, buttons or balls to the next, previous or a given bank, on one panel or all. A bank keeps only what changes; the rest does what bank 1 does. Pick the bank to edit in the Bank menu.
- Presets per app: new, duplicate, rename, delete, import, export.
- ⌘Z undoes, ⇧⌘Z redoes. A tap of ⇧ locks the Shift layer. Holding ⌘ shows the panel's own printed labels. Delete clears the selected control.

### Emulate Panel

Switch on **Emulate Panel** at the bottom of the Mapping window and the drawing becomes the panel, with or without a Micro plugged in: click buttons, drag balls, drag around rings, drag knobs up and down, click a knob to push it. Settings are locked while it's on, and the note on the right says whether the app is connected. Start or restart the app after switching it on.

## Tangent Element

New in 0.5.0, still being tested: feedback welcome.

Panel Hub can read a Tangent Element set (Tk, Mf, Kb, Bt) over USB and be the Hub for it. With the Micro plugged in, the Element always goes through Panel Hub. Without it, turn on **Element through Panel Hub** in the menu bar menu (shown while an Element panel is plugged in); off, Tangent Hub runs the Element as before.

In DaVinci Resolve the Element works as it always did, displays included, and any of its controls can be remapped to anything a Micro control can do, or to another Element control. Remapped names and Shift show on the Element's displays. Element presets are separate from Micro presets; switch the Mapping drawing between Micro and Element in the toolbar, and place the Element panels as they sit on your desk. Several panels of one kind are supported. Banks work on the Element too.

## On the panel and on screen

- **LEDs**: Shift, Fine, wheel speed and the current app mode light their buttons. A lit button flashes while pressed.
- **On-screen label**: a small pill with the name of what you just touched, on the screen of the app you work in. Drag it where you want it; it fades after 1.5 s. Turn it off per app, or for balls and rings only, or entirely in the menu.
- **Battery**: the panel's charge in the menu and in the Mapping window.
- **Backlight** and **Open at login** are in the Mapping window's settings popover.

## Stream Deck

- **Panel Hub plugin**: **Install Stream Deck Plugin** in the menu bar menu (Stream Deck 7.1 or later). Keys fire Tangent actions, resets, modes, menu commands and Resolve actions, nudge parameters, or run Panel Hub functions (next preset, Shift, Fine, pause, Mapping). Stream Deck + dials turn parameters and show their value.
- **Stream Deck actions on the Micro**: turn on **Enable MCP Deck** in Stream Deck's preferences and put actions on the MCP Deck. In Mapping, a button's **Stream Deck action** then fires any of them, including actions from plugins Panel Hub can't see otherwise.

## What Panel Hub changes on your Mac

- While it drives the panel, it pauses Tangent Hub's launch agent (`uk.co.tangentwave.hub`) and restores it afterwards. It runs a tiny placeholder process named `TangentHub`, because Pomfort apps only connect when a process with that name is running.
- It listens on 127.0.0.1 only: port 64246 (Tangent apps) and 52746 (its Stream Deck plugin).
- Presets: `~/Library/Application Support/Panel Hub/Presets/<App>/<Preset>.json`.
- It opens the panel exclusively: while Panel Hub holds it, Resolve's own Micro Panel support doesn't see it.
- While Panel Hub is the Hub for the Element, it holds the Element panels too, so Tangent Hub can't use them at the same time.

Don't map **AUTO COLOR** and **STOP** to be held together: on the Micro that combination is the factory reset, which also clears Bluetooth pairing.

## Updates

Panel Hub checks this page's latest release at launch and once a day; **Check for Updates…** checks right away. A newer version shows at the top of the menu bar menu. **Install and Relaunch** downloads it, checks that it is Panel Hub, newer, signed by Oz Color and accepted by macOS, then replaces the app and reopens it.

## Working on Panel Hub

Everything needed to build is in this repo. Design notes, protocol findings and every decision so far are in [CLAUDE.md](CLAUDE.md): read it first (Claude Code reads it on its own).

**You need** a Mac on macOS 13 or later with Apple's Command Line Tools (`xcode-select --install`) or Xcode. No Xcode project, no packages. To try changes: a Micro Color Panel, or **Emulate Panel** without one; a Tangent Element is optional; DaVinci Resolve and/or Pomfort Livegrade to drive.

**Build**

- `zsh ./build.sh` runs the tests (`tests/main.swift`), then builds a universal `build/Panel Hub.app`.
- `zsh ./build.sh install` also quits Panel Hub, copies the new build to /Applications and opens it. Relaunch Livegrade afterwards: it doesn't reconnect to a restarted Hub.
- `zsh ./build.sh dmg` makes the DMG; it is notarized only on a Mac with Oz Color's Developer ID and notary login, so official releases come from Oz Color.

**Signing for development.** Without a certificate the build is signed ad hoc, and macOS then forgets Panel Hub's Accessibility permission after every rebuild (keyboard shortcuts and menu commands stop). Make a self-signed certificate once and `build.sh` uses it: Keychain Access > Certificate Assistant > Create a Certificate…, name **Panel Hub Local Signing**, identity type Self Signed Root, certificate type Code Signing. Allow the app in Accessibility once more after the first build with it.

**Test tools** in `tools/` talk to the panels directly (`panel.py` prints panel events, `fake_hub.py` logs what an app sends to the Hub, `element_log.swift` and `hub_spy` were used to learn the Element). The Python ones need hidapi: `python3 -m venv .venv && .venv/bin/pip install hidapi`, then run them with `.venv/bin/python`. Quit Panel Hub first: it holds the panels.

**Sending changes.** Fork the repo and open a pull request, or ask Oz Color to add you as a collaborator. Keep the tests passing (`build.sh` stops if they fail) and add a note to CLAUDE.md when you find something the code can't tell the next person.

The Micro Color Panel's USB protocol was worked out by experiment, with help from [Bipedal's BMD-MicroColorPanel-Tools](https://github.com/Bipedal/BMD-MicroColorPanel-Tools) (CC0). The Tangent Hub protocol and the Element's USB reports were worked out by watching the traffic between the apps, Tangent Hub and the panels.

## Not affiliated

Panel Hub is made by Oz Color. It is not affiliated with, endorsed by or supported by Blackmagic Design, Tangent Wave or Pomfort. DaVinci Resolve, Micro Color Panel, Tangent, Element, Livegrade, Silverstack and Stream Deck are trademarks of their owners. Panel Hub is provided as is, without warranty: check your grade before you trust it on set.
