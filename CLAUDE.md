# Panel Hub

Called BlackTangent until 0.2.0, then Tangent Emulator until 0.3.0 (both 2026-12-01). Bundle ID stays fr.oz-color.tangentemulator on purpose: settings, active presets and the login item carry over. On launch it moves Application Support/Tangent Emulator to Application Support/Panel Hub once. Before that, bundle ID was fr.oz-color.blacktangent. On first launch it carries over BlackTangent's profile (as the Livegrade preset "Default") and settings, except pause.

macOS menu bar app that lets a Blackmagic DaVinci Resolve Micro Color Panel (USB, pid 0xDA0F) drive apps that support Tangent panels (Livegrade, Silverstack, Daylight, Resolve), with its own mapping per app. It stands in for Tangent Hub. Swift + AppKit/SwiftUI, no Xcode project: `build.sh` compiles with `swiftc`, same pattern as BackupMonitor. Thomas is a DIT, not a Swift developer: no bold, no em dashes in replies.

## Build

- `zsh ./build.sh`: runs `tests/main.swift`, then builds `build/Panel Hub.app` (universal, macOS 13+), signed like BackupMonitor.
- `zsh ./build.sh install`: also copies to /Applications and opens it.
- Python test tools in `tools/` (run with `.venv/bin/python`): `panel.py` prints decoded panel events, `map_controls.py` names controls (wrote `tools/controls.json`), `fake_hub.py` logs what an app sends to the Hub.

## Panel protocol (found by experiment, Dec 2026)

Full reference: Bipedal/BMD-MicroColorPanel-Tools, PANEL_PROTOCOL.md (CC0, Windows-tested, firmware 2.2.0). What it adds to our findings:
- Keep-alive: the panel turns off about 60 s after the last `0a 01`, used or not. Resend every 20 s (Resolve: 30 s). After a timeout, backlight and LEDs must be resent too.
- Backlight: feature 3 = `03 b b`, b = 0 to 100. Init: `0a 01` then `03 64 64`. No disable report: on quit send backlight 0, LEDs off, let the timer expire.
- LEDs: output report 4, 6 bytes, bit n = byte n/8: 0 Bypass (red), 1 User, 2 Offset, 3 Disable (red), 4 Shift up, 5 Shift down, 6 Play still, 7 Wipe still, 8 Highlight, 9 Viewer, 10 Cursor. Output report 2: Resolve sends zeros, no visible effect.
- Knobs: 1 count = 360 raw, about 4096 counts per turn, clockwise = +. Balls: both axes inverted vs screen. Rings: clockwise = +, 4800 raw (300 steps) per turn.
- Feature 7 byte 1 = connection (00 BT, 02 USB unpaired, 03 USB paired), bytes 2-3 battery voltage; never write it. Feature/input 8 = battery [charging, level %]. Panel Hub reads feature 8 at every keep-alive and takes input 8 when it comes, and shows the level in the menu only (Thomas: not next to the icon), with a bolt while charging or on USB (feature 7 byte 1 != 0) (2 Dec 2026: read 2 % with feature 7 voltage 0x3433, about 3.34 V if /4 = mV, so the scale holds). Backlight (feature 3) comes from UserDefaults "backlight" (0 to 100, mapping window settings popover) and is resent when it changes.
- Bluetooth LE HID uses the same reports and scales. USB plugged in takes over from BT.
- Never map AUTO COLOR + STOP held together: that is the factory reset (clears BT pairing).
- Their button bits are ours + 8 (they count the report ID byte).

Our own findings:

- One HID interface (plus a vendor interface with no endpoints and a DFU interface). Reports are vendor pages.
- Feature report 10 = 1 switches the panel on: backlight on, input reports start. 0 = idle. No authentication (the Speed Editor handshake does not apply).
- Input 2: 64-bit LE button mask. Buttons 0 to 51 used; 0 to 11 are the knob pushes, same order as the knobs.
- Input 5: 3 balls (0 lift, 1 gamma, 2 gain) x (X, Y, ring), int32 LE deltas in steps of 4096.
- Input 6: 16 int32 LE knob deltas; knobs 0 to 11 used, 12 to 15 never move.
- Feature 9 = serial (ASCII), feature 1 = version, feature 7 drifts on its own (battery/power?). Output 2 (64 bits) and 4 (48 bits) are probably LEDs, untested.
- hidapi/IOKit open it exclusively: Resolve loses it while we hold it.

## Tangent Hub protocol

- TCP 64246, frames = 4-byte BE length + payload, payload = 4-byte BE command + fields; strings are 4-byte length + bytes; floats BE IEEE.
- Hub speaks first with InitiateComms (0x01: protocolRev, numPanels, then type + id per panel). The app answers with ApplicationDefinition (0x81: name, controls folder path, user path), ModeValue (0x85) and ParameterValue (0x82: id, float, bool) for each parameter, plus PanelConnectionStatesRequest (0xA5), answered with PanelConnectionState (0x35: panelID, bool) per panel.
- Hub to app (IDs from CommandPost's hs/tangent.lua, TUBE 3.8): ParameterChange 0x02 (id, float increment), ParameterReset 0x03, MenuChange 0x05 (id, int32 increment), MenuReset 0x06, ActionOn 0x08, ModeChange 0x09, Transport 0x0A (jog int32, shuttle int32), ActionOff 0x0B.
- Panel types: Wave 0x0A, Element-Tk 0x0C, Mf 0x0D, Kb 0x0E, Bt 0x0F, Ripple 0x11, Arc 0x12 to 0x14.
- Captured from Thomas's real Element in Livegrade (tcpdump on lo0, decoded with tools/read_capture.py): balls send ParameterChange of a fixed 0.0155 per trackball count (0.1 to 0.9 per message, every ~40 ms), ignoring the parameter's StepSize (Lift Hue's is 0.00001). Rings send StepSize x count (Lift Level: 0.0001 to 0.0019 per message). A reset button sends one ParameterReset per parameter, and Livegrade honours it. Livegrade never reconnects after the Hub restarts: relaunch it.
- Balls in Livegrade (tested on the Micro 2026-12-01): a ball's "Hue" parameter is the left/right axis and "Saturation" is up/down, as X/Y deltas, not polar. Livegrade sizes each axis by the parameter's range, so the bridge sends range x Mapper.ballRangeUnit (0.062/360) per count; tuned by Thomas with the Feel window. Rings: step size x 1.2 per count. Balls drive CDL Offset/Power/Slope directly (0x0003300x/1x/2x): Livegrade's Lift/Gamma/Gain (0x2003...) are built on CDL, so the three balls moved at different speeds and the lift ball moved the gain wheel the opposite way. Rings stay on Lift/Gamma/Gain Level. The three rings feel different (Lift Level range is 1.0, Gamma/Gain 0.6, and they act differently): per-ring sliders in the Feel window.
- Pomfort apps connect only if a process named `TangentHub` is running (they scan with proc_listallpids/proc_pidpath; name only, not path). The bridge runs a placeholder process with that name.
- Real Hub: LaunchAgent `uk.co.tangentwave.hub` with KeepAlive. Pause with `launchctl bootout gui/<uid>/uk.co.tangentwave.hub`, restore with `launchctl bootstrap gui/<uid> /Library/LaunchAgents/uk.co.tangentwave.hub.plist`.
- Livegrade's controls: `Livegrade.app/.../PomfortTangentWaveHIDDriver.framework/Resources/definitions/livegrade/controls.xml` (also element-*-map.xml defaults). Mode CDL = 0x00010001. Thomas's own Tangent Mapper maps live in `~/Library/Application Support/Tangent/Hub/<App>/`.

## Resolve (Element emulation, tested 2026-12-01 with Thomas's Ripple and the Micro)

- Resolve uses Tangent's unmanaged mode: Hub sends raw ButtonDown/Up (0x31/0x32: panel, button) and EncoderChange (0x33: panel, encoder, float counts); Resolve decides what they do. Set Resolve's control panel to Tangent Element. It reconnects to the Hub by itself (Livegrade doesn't).
- Panel IDs like the real Hub: type << 16 | 1 (Tk 0x000C0001 ...). After ApplicationDefinition the bridge sends DisplayRefresh (0x34) for every panel: that's what makes Resolve treat Mf/Kb/Bt as present. Resolve then writes its displays (0xA1, several commands per frame), logged to ~/Library/Logs/Panel Hub/ (snapshot + history).
- Tk encoders: per ball X, Y, ring = 0/1/2, 3/4/5, 6/7/8. Whole counts only (Resolve ignores fractions); balls x1, rings x8 (Micro ring ~300 counts a turn), knobs raw/360/4.
- Tk buttons: 1/2 Lift colour / full Lift reset, 3/4 Gamma, 5/6 Gain, 7 Bypass; 0 and 8-11 nothing visible (one toggles "Level YRGB" on the Tk display).
- Bt: 12 page buttons, 4 rows x 3, numbered row by row. Main page: Sizing, Primary, Log / Curves, H Clip, L Clip / Node, Primary Adj. Each page relabels the Bt and sets what the Kb knobs do (Kb also 4 x 3, row by row). Primary page Kb: Lum Lift, Lum Gamma, Lum Gain / Contrast, Pivot, Lum Mix / Saturation, Hue, Master Offset / R, G, B Offset. Nothing on the Kb until a page is chosen.
- Mf buttons (tested): 0 Prev Frame, 1 Next Frame, 2 Undo / 3 First Frame, 4 Last Frame, 5 Redo / 6 Prev KF, 7 Next KF, 8 Loop / 9 Add (dynamic) KF, 10 Static KF, 11 Save (same 4 x 3 grid as its display), 13 Play Reverse, 14 Stop (assumed), 15 Play Forward, 16 Prev Clip, 17 Next Clip. Those 0-11 are Menu A. Mf 12 selects Menu A, Mf 18 Menu B (found by probing; selecting the current menu does nothing): 0 Add Ser., 1 Add Par., 2 Add Lay. / 3 En/Dis All, 4 En/Dis Node, 5 Del Node / 6 Grab Still, 7 Play Still, 8 UnMix / 9 Prev Node, 10 Next Node, 11 Base Mem. An Mf 0-11 action with page [1] is Menu B, otherwise Menu A; Mapper presses the menu key before every Mf 0-11 press (stateless). Resolve shows Menu A after reconnecting. Mf 19-22, Tk 0 and 8-11, Bt 14-15: no display change and nothing seen. Mf encoder 2 = transport wheel (on Shift + right ring); encoders 0, 1, 3 nothing seen.
- Pages: Bt 12 = back to the main page, Bt 13 = next main page (two main pages: Sizing, Primary, Log, Curves, H Clip, L Clip, Node, Primary Adj / HSL Q, HSL Q 2, Window, Blur, Key, Version, Gallery, Stereo 3D). A page = [main page index, page button]. Each page's raw Kb/Bt display lines ship in Resources/Resolve pages.json (learned 1 Dec 2026). The "Learn Resolve Actions" menu that walked the pages was removed 2 Dec 2026 (Thomas: ship the file for everyone); it's ResolveLearner in git history (86a713b) if a Resolve update moves things; labels are split into the 3 columns of each 32-character line by ResolveNav.columns (a phrase may span two or three columns). The top line of each display is the page name in high-bit characters (byte & 0x7F: "Master Menu A", "Menu B"); columns drops it. HSL Q leaves the Bt on its main page's buttons; ">" labels are page links (not offered as actions).
- Actions by name (Thomas: map to an action, the bridge does the page switch): an element assignment may carry `page`; Mapper sends Home, Next main page x n, the page button before it, and remembers the page (a plain Bt press makes it unknown). "Open page" = page with no number. Mapping shows "Resolve action" with a searchable list (ResolveAction.all), raw panel/number under Advanced.
- Kb button n = push of knob n (same page): resets that knob in Resolve (tested). Mapping gives a Micro knob's push that reset automatically when the knob gets a Resolve knob action, unless the push holds something else.
- Acceleration per control (0 to 3): counts ^ (1 + a), so a slow move (1 count a report) gets the plain sensitivity and fast ones much more. Transport wheel: sensitivity 2, acceleration 2 (x10 / 1 felt right fast but jumped 5 frames on slow moves; 2 / 2 keeps 1 frame slow and matches that fast feel at ~5 counts a report).
- During Mac sleep the panel drops off USB every ~2 min; drops under 20 s no longer restart the Hub (see dropGrace).
- Mac sleep releases the panel like Pause (NSWorkspace willSleep: panel.active = false), wake grabs it again unless paused (5 Dec 2026). Kept awake by our keep-alive, the panel reconnected over Bluetooth and woke a sleeping MacBook every ~5 min all night (173 dark wakes, 80 to 57 %). Not yet checked overnight.

## Element panels over USB (captured 8 Dec 2026, tools/element_log.swift)

- Four USB HID devices, vendor 0x04D8 (Tangent Wave Ltd.): Tk 0xFA1C, Mf 0xFA1A, Kb 0xFA1E, Bt 0xFA1F (serials 0601..., 0602..., 0603..., 0604...). Each: one interface, vendor page 0xF0, input 15 bytes, output 64 bytes, no report IDs. Can be opened shared while Tangent Hub holds them (IOHIDManager, kIOHIDOptionsTypeNone). Silent at rest.
- Input, the same on all four: bytes 0-2 = 24-bit LE button mask (bit n = button n), bytes 3-14 = 12 signed int8 deltas, encoder n = byte 3 + n. A report is sent per change; deltas are per report, about -60 to +60.
- These numbers are the ones Resolve uses over the Hub (0x31/0x32/0x33): Tk encoders ball b X = 3b, Y = 3b + 1, ring = 3b + 2; Tk buttons 0-7 seen. Mf buttons 0-20 seen, Mf encoders 0/1 = its ball X/Y, 2 = its ring (Resolve's transport wheel). Kb encoders 0-11 = the 12 knobs, buttons 0-13 seen. Bt buttons 0-13 seen.
- Displays (logged 8 Dec 2026 from Tangent Hub itself with tools/hub_spy: a re-signed copy of TangentHub run with DYLD_INSERT_LIBRARIES, wrapping IOCreatePlugInInterfaceForService / IOHIDDeviceInterface122 setReport and send/recv; it uses the old IOHIDDeviceInterface plug-in, not IOHIDDevice*). Output report, no ID: `01 <display> <line> 00` + 33 characters. Lines 0-4; display 0 everywhere, Mf also display 1 (its right-hand timecode display). Characters with the high bit set are drawn highlighted (Resolve's page titles, "Master Menu A"). Tangent Hub copies Resolve's 0xA1 text with one space in front (Resolve lines are 32 characters, the panel's 33; without the space a label at the first character, Kb "Saturation", doesn't show, found 9 Dec 2026), one write per line, about 16 ms apart. Keep-alive: a 1-byte `0d` to every panel every ~5 s. No other init.
- Movement: Tangent Hub sends Resolve the raw int8 deltas unchanged as EncoderChange floats (18, 46, 64 ...). To Resolve it sends InitiateComms, DisplayRefresh (0x34) per panel, then 0x31/0x32/0x33, like Panel Hub's own Hub.
- Tangent Hub also listens on localhost:64247 (and 64249, 64250 for the HUD agent). Panel Hub's Stream Deck Remote uses 52746.
- Bumping a Kb knob gives single -1 (0xff) reports: noise to ignore or not, to be decided by feel.

## Element in Panel Hub: design (agreed with Thomas, 8 Dec 2026)

- Panel Hub reads the Element (Bt, Kb, Tk, Mf) itself and is the Hub for every app (Resolve, Livegrade, Silverstack; no other Element apps). Without the Micro it takes the Element only while the menu switch "Element through Panel Hub" is on (off by default; off = Tangent Hub as before). With the Micro plugged in, the Element always goes through Panel Hub (it used to be dead then). Tangent Hub comes back on unplug, quit or crash, same 20 s grace.
- A preset per panel per app (Micro preset, Element preset). Shift and Fine separate per panel. Banks are a general feature for any panel, Micro included, with a bank picker in Mapping.
- Resolve: everything passes through unchanged by default (Element = what it does today). No Shift by default (the A keys keep their Resolve functions). A control can be remapped to anything a Micro control can do plus any control of any Element panel. Remapped slots on the displays show the display name or the action's name cut to 10 characters (Mapping warns when too long); other slots keep Resolve's text. Shift and banks relabel the displays with the shifted / bank functions (no "SHIFT" tag; unshifted controls keep their label).
- Livegrade and Silverstack: faithful to Pomfort's Element maps (definitions/<app>/element-*-map.xml): A key = Alt = our Shift, banks, names and live values on the displays. Capture Tangent Hub with Livegrade first (tools/hub_spy) to copy its display layout.
- Mapping: Element drawing in Thomas's desk order Bt, Kb, Tk, Mf, panels draggable; Micro / Element switch in the toolbar.
- Element layout (photos, 8 Dec): Bt 12 buttons (4 x 3) + A (12) + B (13). Kb 12 knobs (4 x 3, push = button n) + A + B. Tk: A (0), per ball a dot and a ring button above it (1/2, 3/4, 5/6), B (7). Mf: 12 buttons (4 x 3), dot and ring above its ball (19/20, assumed from order), bottom row A (12), < (13), stop (14), > (15), |< (16), >| (17), B (18). No button lights on the Element.
- Build order, each phase tried by Thomas before the next: 1. Element input, Panel Hub as Hub, Resolve pass-through, displays, the switch. 2. Element drawing, per-panel presets, remapping, display labels, Shift relabelling. 3. Banks. 4. Livegrade and Silverstack from Pomfort's maps with values. Stream Deck Remote port: already 52746 in Remote.swift and the plugin, clear of Tangent Hub's 64246/64247/64249/64250 (only CLAUDE.md said 64247).
- To settle by feel: ignore single-count blips from bumping a Kb knob or not.
- Phase 1 built 8 Dec 2026: Element.swift (ElementPanels: watches the four panels, seizes them only while Panel Hub is the Hub, decodes input, writes display lines from a serial queue, latest text wins, `0d` ping every 5 s). App: "Element through Panel Hub" menu item (UserDefaults elementThroughPanelHub, shown while an Element panel is plugged in), Hub wanted when Micro in or (switch on and Element in), Element grace like the Micro's. Element events go raw to the active link only if it's Resolve (activeLink, not the preset target); a Bt press makes the Mapper forget Resolve's page. Resolve's 0xA1 text (now kept byte for byte, Latin-1) is copied to the panels; other apps get a Panel Hub screen on the Tk. The display log is a snapshot written at most every 2 s (the history file is gone).

- Phase 2 built 9 Dec 2026, not yet tried by Thomas. Element presets: Profile.panel = "element", files in Presets/<App>/Element/, store key "<App> (Element)" (Profile.key, PresetStore.split), active preset per key. ElementMap numbers Element controls on the Micro's names: Kb buttons 0-13 (0-11 = knob pushes), Kb knobs 0-11, Bt buttons 100+, Tk 200+, Mf 300+; balls/rings Tk 0-2, Mf 3. A second Mapper (element = true, own Shift and Fine) handles a control only if the preset remaps it (Mapper.handles); everything else passes through raw to Resolve. Mapper.units converts Element movement to Micro units (ring 8 Element counts = 1 Micro count, knob 1 = 4) so an Element control mapped to an Element control gets its own counts back. Remapped Bt buttons, Kb knobs and Mf buttons 0-11 show their name (Resolve action's part after " · ", cut to 10, centred in its 11-character column) on the displays, the Shift layer's while the Element's Shift is on. Mapping: Micro / Element switch in the toolbar, ElementDrawing.swift (order in UserDefaults element.order, drag a panel's display onto another to swap), touching the other panel switches the drawing. The Resolve page memory is shared between the two mappers.

- Several panels of one kind (9 Dec 2026, Thomas): ElementPanels numbers units 1, 2... per kind by USB serial (ElementUnit). Unit 1 is the one Hub announces and passes through to Resolve; further units only do what their preset remaps. Numbering: buttons + 1000 per unit, knobs + 12, balls/rings + 4 (ElementMap.unitButtons/unitKnobs/unitBalls; knob push = ElementMap.push(ofKnob:)). Mapping's Element drawing follows the photos (flat light grey keys, Micro-style flat knobs in black wells, red balls in grey dishes, displays mirroring the real ones); panels are placed freely by dragging (UserDefaults element.panels, PlacedPanel), added with "Add Panel" (next unit of that kind), removed by right-click.

- Phase 3, banks (9 Dec 2026, not yet tried by Thomas): like Pomfort's Element maps, three bank groups per panel (knobs with their pushes, buttons, balls and rings), each switched by a "Bank" button (next, previous or bank n; one group or all three; on the Element, this panel or all panels). Stored per layout in Layout.banks ("2" -> controls + Shift layer); a control a bank leaves alone does what it does in bank 1. Mapper.banks holds the state per "<panel> <group>" ("micro knobs", "kb2 knobs"). Mapping: Bank menu in the toolbar (pick, Add Bank, Remove Bank), follows the panel when a Bank button is pressed. Element displays relabel with the bank; the on-screen label shows "Knobs: bank 2".

## Design decisions (agreed with Thomas, 2026-12-01)

- Own mapping (not Tangent Mapper's), edited in a GUI. Profile per app, picked by the frontmost app; any app can have one (keyboard-only for apps that don't speak Tangent).
- Inside a profile: a layout per app mode, plus a Shift layer while a chosen button is held.
- A control's action: Tangent parameter, Tangent action, Tangent menu, keyboard shortcut (knobs: one key per direction), or bridge function (Shift, Fine, switch mode, switch profile).
- Balls can be assigned as a set (hue, sat, level) in one click; axes still editable.
- Feel: per-control sensitivity and invert, one acceleration curve per control type, Fine = quarter speed while held.
- Parameter lists come from each app's controls file (path sent in ApplicationDefinition), cached after first connect.
- Mapping window: drawing of the panel; select a control by clicking it or touching it on the panel.
- Presets: ~/Library/Application Support/Panel Hub/Presets/<App>/<Preset>.json, one active per app (UserDefaults `activePreset.<app>`); new, duplicate, rename, delete, import, export from the mapping window.
- One-time import from Tangent Mapper maps as a starting point (fixed Element to Micro pairing, shown).
- Hub hand-off: take over only while the Micro Panel is plugged in; real Hub comes back on unplug, quit or crash. "Pause bridge" menu override. Starts at login.
- Several apps at once: frontmost connected app gets the input.
- Resolve: profile option "Native Micro Panel" (default: release the panel when Resolve is frontmost) or "Through the bridge".
- Menu bar icon: a ball with a ring around it. Grey = no panel, white = panel on, green = app connected. Menu: profile and app mode, Open Mapper, Pause bridge, Quit.
- Built and signed like BackupMonitor, same self-updater once it has a GitHub repo.

## App baseline (same as BackupMonitor / CardRename)

- Dock icon while any window (Mapping, Feel, About) is open: `DockPresence` in About.swift. Main menu (app/Edit/Window) for Cmd-W and text editing. About window with the Oz Color logo. Icon from `tools/make_icon.swift` (`zsh ./build.sh icon`).
- Not yet: self-updater (needs a GitHub repo for BlackTangent).

## Mapping window (step 2, built 2026-12-01)

- MapperWindow.swift: panel drawing (positions from Blackmagic's top view, 1630 x 820), select by click or touch, inspector per control. Delete/Backspace clears the selection. No hex IDs shown anywhere (Thomas: "I don't care about them").
- Reset a ball resets its X and Y only; Reset a ring is separate. Starter: Reset Lift/Gamma/Gain = ball, Shift + same key = ring.
- Each app's controls.xml path is remembered in UserDefaults (`controlsPath.<app>`) when it connects; the window reloads it on open and on every connect.
- Resolve on hold (Thomas has no Element to record). While Resolve runs with its Micro Panel setting, it also reacts to the panel, even in the background.

## Mapping window, 0.2.0

- Dark, fixed appearance. Toolbar: App, Preset menu, Mode (if the app has several), Normal/Shift, "Balls & rings" sets (Lift/Gamma/Gain, CDL Offset/Power/Slope, offered when the app has those bindings), overall sensitivity popover (balls, rings, knobs; replaced the Feel window).
- A ball takes one colour wheel (an app binding): left/right and up/down always use the same wheel (Thomas: "they all do the same thing"). One sensitivity for the ball, invert per axis.
- After switching from another Hub (real or ours), the port can stay refused for a minute or two while dead connections (Livegrade, Resolve's fuscript) clear; the listener retries every second.
- Resolve connects to the Hub too (name "DaVinci Resolve", empty controls path).

## Build order

1. Menu bar app, panel, fake Hub, Hub hand-off, Livegrade driven by a starter profile file.
2. Mapping window.
3. Keyboard shortcuts, profiles for any app.
4. Resolve native hand-over.
5. Tangent Mapper import, Silverstack check, Export/Import.
6. Later: Daylight, LED feedback, on-screen labels.

## Next steps (agreed with Thomas, 2026-12-01)

Order: keyboard shortcuts, then LEDs, then on-screen overlay, then Silverstack XT and Livegrade Frontier (same Pomfort driver; Frontier starts as a copy of the Livegrade preset). Dropped: Resolve native hand-over (Resolve only goes through Panel Hub) and Tangent Mapper import. Daylight parked until installed.

- Keyboard: buttons send a shortcut (key down/up follow the button, so holding repeats); knobs and rings one key per direction, sensitivity = counts per key; balls never send keys. Works in Tangent apps too. "Add App…" in the mapping window lists running apps plus "Other…"; non-Tangent presets match the bundle ID. Preset "Any Other App" (empty at first). Which preset: the front app's own preset if it has one; else the last Tangent app that was in front; "Any Other App" only when no Tangent app is connected. Record a shortcut by pressing it; ask for Accessibility the first time one is assigned.
- LEDs: Panel Hub's own state only (Shift, Fine, current mode, flash while pressed), since apps don't report states over Tangent. Shift and Fine: hold (default) or toggle, LED when latched. Find which button carries each LED by test first.
- Overlay: pill with the action name only (no values, Thomas 2 Dec 2026), fades 1.5 s after the last touch, never takes focus, stays while the mouse is over it, draggable, position remembered as a spot on the screen and used on the front app's screen; menu items to turn it off (on by default) and reset its position. No full cheat sheet for now. Built 2 Dec 2026 in Overlay.swift: balls show their wheel name (X and Y alternate); position in UserDefaults overlay.x / overlay.y (fraction of the visible frame), on/off in "overlay".

## Menu commands (2 Dec 2026)

- A button can press any item of its app's macOS menu bar ("Menu command"): Menus.swift reads the menu tree through Accessibility (same permission as sending keys) when the editor shows, stored as a title path (`menuPath`), pressed with AXPress in the preset's app (bundle ID, else name prefix), even in the background and with its menus closed. Tangent "Menu" is something else: lists an app publishes over Tangent (Livegrade has none).
- `open -a "Panel Hub" --args --mapping` opens the mapping window at launch, to check it after a build.
- Mapping window toolbar stays under the title bar: SwiftUI controls placed in the transparent title bar band don't get clicks (tried 2 Dec 2026).

## Pomfort variants, status, focus (2 Dec 2026)

- A Tangent app with no preset starts from a copy of the app whose name begins its own (PresetStore.adopt): Livegrade Frontier got Livegrade's Default (same controls.xml, checked). The front app picks the longest matching link name, so Frontier isn't taken for Livegrade.
- Mapping toolbar shows the panel and its battery (charging bolt). The sensitivity popover is per app (it always was: stored in the app's preset).
- Does menu shows only what the app offers (Thomas: hide empty ones): Parameter/Reset need parameters, Action actions, Menu menus, Switch app mode 2+ modes, Resolve action only for Resolve. Reset parameter/ball/ring are one "Reset" entry with a Parameter/Ball/Ring switch. A control keeps its current kind listed. No "Parameter list" warning for Resolve.
- Nothing may be highlighted when a window or menu opens (Thomas, all projects): toolbar menus and the menu's pause button are `.focusable(false)`, and the mapping window clears its first responder on show.
- A short panel drop (Bluetooth, Mac sleep) used to restart the Hub server, and Livegrade/Frontier never reconnect after that. Now the Hub stays ours for 20 s after the panel drops (App.dropGrace); only a longer absence gives it back to Tangent Hub.

## Changes 2 Dec 2026 (Thomas)

- Open at Login lives in the mapping window's settings popover, not the menu bar menu.
- Mapping follows the app the panel drives whenever another app comes forward; when Panel Hub itself comes forward (editing) it stays put. Opening Mapping from Panel Hub's own menu uses the last other app.
- Fine speed per preset (Profile.fineSpeed, 5 to 90 %, default 25 %), slider on the Fine button's card. Acceleration goes up to 5.
- The settings popover rebuilds its content 0.05 s after opening (.id(popoverDrawn)): it's its own window and gets its dark look late, so sliders drawn first kept hollow knobs until touched. preferredColorScheme(.dark) alone didn't fix it. Any new popover with sliders needs the same.
- Holding Cmd alone in Mapping shows the panel's own printed labels and hides the mapping (MapperModel.peek), to see which button is under an action (Thomas).
- Keyboard Shift shows the Shift layer only when pressed alone (Cmd+Shift+M or Cmd+Shift+4 used to blank the drawing).
- Resolve balls show and pick Lift / Gamma / Gain (Tk encoders 3w, 3w + 1). The app's icon sits left of the App menu.
- Double-click a slider row (slider or value) resets it to its default (resetOnDoubleClick in MapperWindow.swift).
- Pause puts the panel to sleep: Panel.active = false releases it (backlight 0, LEDs off, its 60 s timer runs out); resume grabs it again. Kept across relaunch. While paused, touch-to-select in Mapping does nothing.
- Label per preset: Profile.label (off = no label for that app) and labelBallsRings (off = knobs and buttons only), toggles in the settings popover; the menu bar toggle is the global switch.

## Updates and releases

- Repo: github.com/Oz-Color/PanelHub (moved from Briantoma/PanelHub on 2026-12-01). Updater.swift and Installer.swift are BackupMonitor's, without notifications: checks GitHub's latest release at launch and daily, and from "Check for Updates…" (menu bar menu and app menu). A newer version shows at the top of the menu bar menu; it installs in place after checking bundle ID, newer version, Oz Color Developer ID and Gatekeeper.
- The check reads the public GitHub API without login, so it only works while the repo is public.
- Release: bump CFBundleShortVersionString and CFBundleVersion in Info.plist, `zsh ./build.sh dmg` (notarized with the `oz-color-notary` keychain profile), then `gh release create vX.Y.Z build/PanelHub.dmg -R Oz-Color/PanelHub`. The tag must match the version.

## Changes 4 Dec 2026 (Thomas)

- Mapping undo: Cmd-Z / Cmd-Shift-Z, snapshots of the edited preset (MapperModel.edit), edits under 0.7 s apart on one preset are one step. Preset create/rename/delete aren't undoable.
- Mapping keyboard Shift: a tap of Shift alone locks / unlocks the Shift layer (was: shown while held). Cmd (peek) no longer drops it.
- Keyboard shortcut on a held button repeats like a keyboard key (KeySender, the Mac's key repeat delay and rate, autorepeat flag). Repeats stop when the panel disconnects or Panel Hub pauses.
- Wheel speed: a button kind (`speed`, `ball` = wheel or nil for all, `speed` factor, default x2, toggle by default) that multiplies its wheel's ball and ring, on top of Fine. LED while on.
- Display name: a button (or knob push) can carry Assignment.title, shown instead of the action's name on the drawing and the on-screen label; display only, kept when the kind changes.
- One Shift state: while Mapping shows the app the bridge drives, Mapping's Shift layer, the bridge's Shift and the panel's Shift LED always agree, whichever changes it (panel button, toolbar switch, Shift key tap, Stream Deck). App.syncMapperShift / mapperShifted. Before, Mapping toggled its own and could end up reversed.
- Light All LEDs: menu bar menu item shown only while Option is held, for testing (all 48 bits of report 4). Not saved.

## Handover (4 Dec 2026): where things stand

Work moves to Thomas's Mac Studio. Clone github.com/Oz-Color/PanelHub there; this file is the whole context (memory from the old Mac doesn't follow).
- Not yet tried on the real panel: wheel speed, key repeat, Mapping undo, Shift lock, Light All LEDs (all from 4 Dec). Ask Thomas how they feel before tuning.
- Silverstack starter preset: built, not yet tested with Silverstack XT.
- Stream Deck: see "Stream Deck (5 Dec 2026)" below.
- Building on the Mac Studio: build.sh signs with the first "Developer ID Application" identity in the keychain, else Apple Development, else ad hoc. For a notarized `build.sh dmg`, export the Oz Color Shop Developer ID certificate (with its private key) from the old Mac's keychain and run `xcrun notarytool store-credentials oz-color-notary` once.
- Presets and settings live in ~/Library/Application Support/Panel Hub and UserDefaults (fr.oz-color.tangentemulator); they don't travel with the repo. Use Export / Import in Mapping.
- After every install, relaunch Livegrade (it never reconnects to a restarted Hub).
- Replies to Thomas: no bold, no em dashes. Commit or push only when he asks.

## Emulate Panel (5 Dec 2026, Thomas; first called "Use as a panel")

- Mapping footer switch "Emulate Panel" (MapperModel.emulate, not saved): the drawing becomes a panel. Click a button = press while the mouse is down; drag a ball = X/Y (2 counts a point, up = +Y); drag around a ring = 300 steps a turn, clockwise +; drag a knob up = clockwise (8 counts a point); click a knob without moving = push. PanelEmulator in MapperWindow.swift.
- Events go through App.route(_:to:) with the app Mapping shows as target (not the app in front, which is Panel Hub). Keyboard shortcuts are dropped from the drawing: they would land in Mapping itself. Menu commands and Tangent messages work. Ball and knob scales are first guesses.

## Stream Deck (5 Dec 2026)

- Part 1, plugin: StreamDeck/fr.oz-color.panelhub.sdPlugin (plain Node 24, no packages), installed from the menu bar ("Install/Update Stream Deck Plugin", shown when the bundled version differs). It talks to Panel Hub on 127.0.0.1:52746 (Remote.swift, newline JSON). Not 64247: the real Tangent Hub uses 64246, 64247, 64249, 64250. Keys: Tangent action, reset, mode, menu, menu command (any preset app's menu bar), Resolve action; nudge keys; SD+ dials; Panel Hub functions. Not yet tried on a real deck.
- Part 2, Micro buttons fire Stream Deck actions: button kind "Stream Deck action" (`streamDeck`, `id` = the MCP Deck action's ID, `name`). StreamDeckMCP.swift talks straight to Stream Deck's socket /tmp/elgato-mcp-streamdeck.sock (newline JSON {method: "call_tool", toolName, arguments, id}; tools get_executable_actions and execute_action {id}), no Node, no Elgato package. Needs "Enable MCP Deck" on in Stream Deck's preferences, and the actions put on the MCP Deck. Tested 5 Dec: listing and firing a Website action work. If an ID stops working (restart?), the action with the same name fires; ID stability across restarts not checked.

- Emulate Panel counts as a plugged-in panel (App.update `emulating`): Panel Hub takes over from Tangent Hub while it's on, without the Micro. Closing Mapping turns it off. Pomfort apps only connect at launch, so open them after switching it on.
- Emulate Panel = a locked mode (Thomas, 5 Dec 2026): inspector replaced by a note, Preset menu, Balls & rings and settings disabled, Delete and Cmd-Z do nothing, nothing gets selected; the control under the mouse lights only while held (MapperModel.held). The App menu and Normal/Shift stay usable. MapperHostingView accepts the first click while emulating, so Resolve can stay in front between presses.
- Resolve reacts to Tangent input in the background (checked 5 Dec 2026 through the Remote port with another app in front, and from the drawing: a Contrast knob turn switched Resolve to its Primary page).
- "Doesn't work with Resolve" (5 Dec 2026) was the connection, not the drawing: Resolve takes ~20 s to connect after the Hub starts, and switching Emulate Panel off stopped the Hub at once, so clicks went nowhere. Now switching off gets the same 20 s grace as a panel drop (App.panelChanged), and the panel note and toolbar show whether the app is connected (MapperModel.connectedApps). Found with a file trace; NSLog lines from Panel Hub don't show in `log show` here, and in zsh `log` is a builtin: use /usr/bin/log.
- While the app isn't connected, the Emulate Panel note shows a yellow warning to start or restart the app (Thomas): apps connect to the Hub when they start.
