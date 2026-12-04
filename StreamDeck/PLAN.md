# Stream Deck support for Panel Hub

## Context
Thomas wants Stream Deck to work with Panel Hub both ways:
1. A Stream Deck plugin ("Panel Hub") whose keys and Stream Deck+ dials drive Tangent apps through Panel Hub (Livegrade, Frontier, Resolve...), with the app's actions and parameters picked by name in Stream Deck's own key editor.
2. Micro Color Panel buttons firing actions from any Stream Deck plugin.

Facts found:
- Stream Deck 7.6.1 is installed, with a Stream Deck+, an XL, an MK.2 and an original in its profiles. Stream Deck keeps Node 20 and 24 in ~/Library/Application Support/com.elgato.StreamDeck/NodeJS/. Homebrew Node 26 is also installed.
- Panel Hub has no IPC besides the Tangent Hub port 64246. Everything goes through `Mapper.handle` (Sources/Core.swift ~508-632) and `AppDelegate.route`/`target()`/`sendKeys()` (Sources/App.swift ~126-193).
- 5 installed plugins are encrypted (OBS, Control Center, Volume, Companion, MIDI). That's why part 2 uses Elgato's official MCP Deck (Stream Deck 7.4+) rather than hosting plugins.

Decisions (Thomas, 3 Dec 2026):
- Part 2 uses the MCP Deck.
- Each Stream Deck key picks its app, or "App in front" (the same rule as the Micro panel).
- The plugin offers: Tangent action keys, Stream Deck+ dials for parameters, nudge keys, and Panel Hub function keys.

## Part 1: Stream Deck plugin

### 1a. Engine: run one assignment directly (Sources/Core.swift)
- Split `Mapper.handle`: the layout lookup stays in `handle`, and the rest moves to a new `mutating func run(_ a: Assignment, control: Control, event: PanelEvent, profile:, mode:, controls:) -> [Data]`. `handle` calls `run`, so the Micro's behaviour is unchanged.
- A new `Assignment.nudge: Double?` holds the percent of the parameter's range to add on a button press (a negative value goes down). In `run`, a `.parameter` on a button press with a nudge sends one ParameterChange of range × nudge / 100.
- Tests in tests/main.swift:
  - handle and run give the same frames
  - a nudge sends the right increment
  - a negative nudge goes down

### 1b. Local server in Panel Hub (new Sources/Remote.swift)
- NWListener on 127.0.0.1:64247, loopback only. Same style as HubServer.swift: retry loop, main queue.
- Newline-delimited JSON. Every request carries an `id` and gets one reply.
  - `apps`: connected Tangent apps, then apps that have presets, then "App in front".
  - `items {app, kind}`: names and IDs.
    - parameters, actions, modes and menus come from the link's or the saved `AppControls` (controlsPath.<app>, as MapperModel.refreshControls does)
    - Resolve uses `ResolveAction.all(ResolveCatalog.load())`
    - Panel Hub functions are a fixed list
  - `press {app, assignment, down}`, `turn {app, assignment, ticks}`.
  - `value {app, id}`: name, value and range, for the touch strip. The value comes from `AppLink.values`.
  - `function {name}`: next/previous preset of the Micro's current app, Shift, Fine, Pause, Open Mapping.
- AppDelegate gets `perform(app:assignment:event:)`:
  - resolves the link (by name, or `target()` for "App in front")
  - runs a separate `Mapper` kept for Stream Deck, so its Shift/Fine state is apart from the Micro's
  - sends the frames, and sends keys through the existing `sendKeys()` path
- Dial ticks become knob events: ticks × 360 × 8 raw, about 1/512 turn per tick. To be tuned with Thomas, like the Micro was.

### 1c. The plugin (new folder StreamDeck/fr.oz-color.panelhub.sdPlugin)
- Plain JavaScript for Node 24 (`"Nodejs": {"Version": "24"}`), with no npm packages:
  - the built-in WebSocket client talks to Stream Deck
  - `node:net` talks to Panel Hub, reconnecting every 2 s
  - while Panel Hub is unreachable, the plugin calls showAlert
- manifest.json: SDKVersion 2, Software.MinimumVersion "7.1", OS mac. Four actions:
  - `.button` (Keypad): app, kind (Action, Reset, Mode, Menu next, Resolve action), item. The key's title is the item name.
  - `.nudge` (Keypad): app, parameter, amount in % with a sign. The title is "Sat +1%".
  - `.dial` (Encoder, built-in layout `$B1`):
    - app, a parameter or a Resolve knob, sensitivity
    - turning sends `turn`, pushing (dialDown) resets
    - setFeedback shows the name, the value and a bar: the plugin polls `value` 0.1 s after each turn
  - `.function` (Keypad): one of the Panel Hub functions.
- Property inspector: one plain HTML page per action, styled to match Stream Deck's dark UI.
  - Dropdowns are filled through `sendToPlugin` → plugin → Panel Hub `apps`/`items` → `sendToPropertyInspector`.
  - A search box filters long lists, since Livegrade has hundreds of actions.
  - The chosen app and item are saved with setSettings.
- Icons: plugin and category icons drawn by tools/make_icon.swift (one new output mode), plus simple action icons.

### 1d. Packaging and install
- build.sh zips the plugin folder into build/PanelHub.streamDeckPlugin (that file type is a zip) and copies it into the app's Resources.
- New menu bar item "Install Stream Deck Plugin". It opens the bundled file, and Stream Deck installs it. The item shows only when Stream Deck is installed and the plugin's folder isn't in its Plugins folder yet, or is an older version.
- For development: `streamdeck link` if the Elgato CLI gets installed. Optional.

## Part 2: Micro buttons fire Stream Deck actions (MCP Deck)

### 2a. Spike first (about 1 hour, nothing kept unless it works)
- Read the `@elgato/mcp-server` npm package: its licence, how it reaches Stream Deck 7.6.1, and its tool names and arguments.
- Run it over stdio with Stream Deck's own Node 24. Use JSON-RPC `initialize`, `tools/list`, then call the "trigger" tool on a test action Thomas puts on the MCP Deck (for example an OBS scene).
- Record how actions are named and identified, and whether the IDs stay the same across restarts.
- If it can't trigger actions reliably, stop part 2 and report back.

### 2b. Build (only if the spike works)
- New Sources/StreamDeckMCP.swift:
  - starts the MCP server as a child process (Stream Deck's Node; the package vendored into Resources if its licence allows, otherwise fetched once with npm)
  - speaks JSON-RPC over pipes
  - lists the MCP Deck actions and triggers one
  - restarts the server if it dies
- New `Assignment.Kind.streamDeck` (id and name). The Mapper queues it on press, like `menuPresses`, and AppDelegate sends the queue through StreamDeckMCP.
- Mapping window: a new "Stream Deck action" kind for buttons, in Tangent and keyboard apps alike. It uses the existing `ItemPicker` over the MCP Deck's actions, with the hint "Put actions on the MCP Deck in Stream Deck first". The overlay label shows the action's name.

## Files
- Changed: Sources/Core.swift, Sources/App.swift, Sources/MapperWindow.swift (kind list and editor for part 2), build.sh, tests/main.swift, CLAUDE.md
- New: Sources/Remote.swift, Sources/StreamDeckMCP.swift, the StreamDeck/fr.oz-color.panelhub.sdPlugin/ folder (manifest.json, plugin.js, pi/*.html, icons)
- Reused: `AppControls` and `ResolveAction.all` for the lists, `MapperModel.label` for names, `ItemPicker`, `KeySender`, and HubServer's listener pattern

## Verification
1. `zsh ./build.sh` runs the tests, including the new run and nudge tests.
2. With Panel Hub running: `printf '{"id":1,"cmd":"apps"}\n' | nc 127.0.0.1 64247` lists Livegrade. `items` returns its actions, and `press` on Livegrade's "Stop" stops playback.
3. Install the plugin from the menu, then on the real Stream Deck:
   - a key set to a Livegrade action works
   - a nudge key moves Saturation
   - an SD+ dial on Resolve's Lum Gain turns with the name on the strip, and pushing it resets
   - Next Preset switches the Micro's preset
   - quitting Panel Hub makes the keys show the alert, and relaunching reconnects
4. Part 2: put an OBS (encrypted plugin) action on the MCP Deck, assign it to a Micro button in Mapping, press it, and the action fires.
5. Relaunch Livegrade after every install. Commit only when Thomas asks.
