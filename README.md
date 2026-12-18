# Junction

A macOS app (SwiftUI, Liquid Glass) for making virtual audio devices and routing apps, system audio, microphones and
interfaces into them, each on its own node-and-cable canvas, and for calibrating headphones and speakers so they sound
flat or the way you like them.

**New to Junction? Read the [user guide](docs/GUIDE.md)**: installing, making devices, wiring them up, and streaming
without your voice chat, step by step.

- **Virtual devices** (sidebar): create, rename, set 1–64 channels and a sample rate, and switch each one on or off.
  Each one can also show apps only one side (**input only**: a microphone; **output only**: a speaker), be hidden
  from apps' device lists, name its channels, and pick an icon (shown in Junction and in Audio MIDI Setup). Its volume and mute per
  side are the ones Sound settings and the volume keys change; Junction shows and sets them in the inspector.
  Every app sees an enabled device as both a microphone and a speaker. Anything sent into it comes back out, so a
  streaming, call or recording app can record what Junction (or another app) plays into it. An app never gets its
  own sound back: a DAW that uses one device as both input and output records what others play there, not its own
  click or monitoring, so it can't feed itself. A device apps see as a
  speaker can also take the Mac's alert and interface sounds (Sound settings' **Play sound effects through**).
- **A canvas per device**: pick a virtual device in the sidebar to see its canvas. Sources on the left feed it;
  outputs on the right (headphones, speakers) let you hear it. An audio interface with inputs and outputs is two
  nodes, its inputs on the left and its outputs on the right, each with its own level and mute, so no cable
  loops back across the device. Add them from the sidebar (click ⊕, or drag them onto
  the canvas: they land where you drop them, and dropped on a cable they join its channels), **+** in the toolbar, or
  by right-clicking the canvas (the node lands where you clicked); a new node is wired to the device straight away. Drag
  from a channel on the right of a node to a channel on the left of another to change the wiring; the bar beside a
  node's title connects all channels at once. To move or remove a cable, drag it off the channel it plugs into: drop
  it on another channel to move it, or on empty canvas (it turns red) to remove it. Clicking a cable and pressing
  Delete works too (⇧- or ⌘-click, or a box across cables, selects several), and right-clicking a node offers
  **Disconnect From** for each node wired to it. Meters show levels;
  cables glow with the audio they carry; dashed cables carry nothing right now (an end is missing or routing is off).
- **Calibration** (⌘3): makes headphones or speakers sound flat, or the way you like them. A calibration is an EQ
  placed on the canvas between the virtual device and some of an output's channels, so one audio interface can have
  speakers on outputs 1–2 and headphones on 3–4, each with its own (see below). It is edited in a view of its own
  beside the canvas and the mixer, whose menu picks the calibration (it follows the selection on the canvas). A new
  calibration is an EQ of your own: five bands (a low shelf, three bells, a high shelf) ready on the graph, switched
  off and flat. A correction goes under your filters: **Headphones** use a parametric EQ preset, chosen
  from a library of thousands of ready-made presets (**Choose Headphones…**, below) or read from a text file
  (**Import EQ File…**; the usual "Preamp: …" and "Filter 1: ON PK Fc … Gain … Q …" lines, with bells, shelves and
  12 dB/octave low and high cuts). **Speakers** are measured in the room: **Calibrate Speakers…** opens a guided
  sheet. Pick the measurement microphone, its input channel and its calibration file (or go on without one, with a
  note on what that costs in accuracy) and the speakers to measure, named as the output names its channels; after a
  level check, Junction plays a sine sweep on each speaker at 1 to 9 listening positions (7 by default: ear height
  where you sit first, then within about 30 cm), with a diagram of where to put the microphone, progress, **Redo
  Last** and dropping a position. The results show, per speaker, the average and each position, the target, the
  correction and the predicted result; tilt, bass and treble shelves, the range (dragged on the graph), the most
  boost, the number of filters and lining the speakers up (delay and level) refit at once from the saved
  measurements, and a **Before/After** switch compares with the correction off at matched loudness. The sweep
  plays on the device outputs the calibration is wired to (outputs 3–4 on an interface, say). **Save** puts the
  profile into the calibration (undoable); **Adjust Measurement…** reopens the results later without measuring.
  - **The graph** fills most of the view: the preset, your target and the correction that plays (headphones), or
    the measurement, the target, the correction and the predicted result (speakers), from 20 Hz to 20 kHz.
  - **Range**: drag the graph's two edges to limit the correction (only the bass, say); outside them the sound
    stays as it is, and the graph shades it. A speaker correction is fitted again from its measurements within the
    range, a preset to its own curve; **Whole Range** puts it back as it came. The ⓘ beside "Range" explains it.
  - **Target**: what the output should sound like. A tilt about 1 kHz, bass and treble shelves (with their
    frequencies) and up to ten filters of your own (bells, shelves, low and high cuts) shape it. Filters are edited
    on the graph like an EQ: double-click to add a bell (or use **Add Filter**), drag a point to change its
    frequency and gain (cuts move sideways only), scroll over it or ⌥-drag to make it narrower or wider, and
    right-click it to change its type, turn it off or delete it (Delete works too). The bar under the graph takes
    exact values for the selected filter. On headphones the target plays on top of the preset; a speaker
    correction is fitted again to reach it. The **Target** menu shows Flat, a saved target's name or Custom;
    **Save Target…** (the save button beside it) keeps the current one by name, to use on any calibration, and the menu
    renames and deletes them. Saved targets live in `targets.json` beside the setup.
  - **Amount** scales the correction with its tilt and shelves (your filters always play in full), the switch turns
    it off, and **Export EQ File…** saves it as text (per channel for speakers), target included. The footer credits
    a preset's author, warns when the calibration now plays on another device than the profile's (Default Output
    follows Sound settings), and counts the filters in use and the preamp. **Remove Correction** goes back to your
    own EQ.

  **Calibrations on the canvas**: right-click an output and choose **Calibrate…** (by channel pair when the device
  plays into several): a new calibration goes into those cables, levels kept, and the view opens on it. The sidebar's
  **Calibrations** section lists them with where they play; drag one onto a device-to-output cable, or click **+**,
  to place it. A calibration sits only between the virtual device and outputs, alone or chained with Effects nodes
  in any order. Its node shows a line under its channels (the dot turns it on or off, the name opens the view); its
  inspector renames it and sets On, Amount, the node's level and mute (MIDI too) and its channel count, with a small
  graph; the mixer
  shows a chip per calibration on the output strip it plays into. The same calibration can be placed on several
  canvases: it is one EQ, and On and Amount apply everywhere. Removing its node, or deleting it, wires the device
  straight to those outputs again at the same levels. It plays where it sits in the chain; the correction is a
  cascade of minimum-phase filters, so it adds no delay. Where calibrations are wired is part of a scene; their EQ is
  not. Everything runs inside Junction: the only download is the headphone library's, when you ask for it.
- **Effects nodes**: effects live in Effects nodes, each a chain on 1 to 64 channels with its own level, mute and
  MIDI. Between sources and the virtual device one processes what is wired into it before the mix: one source (a gate
  on a microphone) or a sub-mix of several sharing one chain and one fader. Between the device and an output it
  processes part of what that output plays: the speakers on an interface's outputs 1–2 can be muted from a MIDI pad
  while the headphones on 3–4 play on, or get a compressor of their own. Effects and calibration nodes chain in any
  order on one side of the device. Effects live only in Effects nodes: the sidebar's **Effects** item dropped on a
  cable goes into that cable's path, and **Add Effect** in its inspector or context menu fills it. Gain, pan, mono and
  a noise gate are built in; a high-pass filter, a three-band equalizer, a compressor and a limiter are Apple's Audio
  Units. Each effect can be bypassed and moved up or down; the inspector shows the levels after the chain and the
  delay it adds (also counted in the destination's delay), and each effect's CPU share and delay while it runs. On the
  canvas an Effects node lists its effects in a row under its channels; clicking one bypasses it or turns it back on.
- **Headphone presets**: **Choose Headphones…** (in the Calibration view, or a calibration node's context menu)
  opens a library of thousands of ready-made parametric EQ presets from a bundled copy of
  an open headphone EQ database, credited in the app. Search by brand or model and filter by type; each result shows
  its brand, model, type and number of presets. The chosen headphones' presets show their authors first, with their
  details and links, and are compared as curves on one graph. **Use** loads one into the calibration (undoable), and the
  sheet reopens on the preset in use; the Calibration view credits its author. The library updates only when you click
  **Update Library** (in the sheet or Settings, with progress, Cancel and errors), which keeps the current copy if the
  download fails its checks. Settings › Headphone Library shows the copy in use and the licences of its data and code.
- **Audio Unit plugins**: **Add Effect › Audio Unit…** lists every effect Audio Unit installed on the Mac by maker,
  with a search field. A plugin opens its own window (**Open Window**) in the process that routes, runs in a process
  of its own where macOS allows it, and is saved with the setup, settings made in its window included. One that keeps
  holding up the audio thread is offered for bypass; each destination counts its overloads. A plugin that isn't
  installed shows as missing, passes the audio through and keeps its saved settings. The Routing Log shows each
  plugin loading (where it runs, how long it took), failing or closing, and what the list read from macOS found.
- **Mixer** (⌘2): the shown canvas as channel strips, one per source, the device and each output, with faders, pan,
  mute, solo and meters (Effects and calibration nodes stay on the canvas), editing the same graph as the canvas; plus
  a **headphone monitor** per device with its own levels, and solo/listen on any strip or port that doesn't change the
  device's mix.
- **Navigation**: zoom about the pointer with a pinch or ⌘-scroll, or with ⌘+, ⌘−, ⌘0 (actual size) and ⌥⌘0 (fit);
  scroll or drag empty canvas to move around; the canvas has no edge (nodes can go anywhere, and scrolling stops
  only before the last of them would leave the view). A minimap shows the whole canvas and where you are; click it to
  go there.
- **Keyboard and VoiceOver**: nodes, channels, cables and meters have VoiceOver labels and values. To connect from
  the keyboard, select a node, press → or ← to reach its channels, press Return, pick the other channel from the list
  and press Return.
- **Editing**: click anywhere on a node to select it and drag anywhere on it to move it (channels, the bar beside the
  title and the buttons keep their own clicks). To rename a node, click the title of the selected node (or choose
  **Rename** from its context menu, or click the inspector's title), type and press Return; Esc cancels, and an empty
  name brings back the device's or app's own. Renaming a virtual device renames the device. Select several nodes with
  a ⌘-drag box or ⇧- or ⌘-click, move them together, and cut, copy, paste or duplicate
  (⌘D) them with the cables between them, onto the same canvas or another device's (cables plug into that device;
  ones it doesn't allow are left out). **Tidy Up** (⌃⌘T) lays a canvas out: sources, device, outputs. Every canvas
  and virtual-device edit can be undone and redone (⌘Z, ⇧⌘Z).
- **No feedback**: every cable runs into the canvas's virtual device or out of it, so devices never feed each other.
  Junction also refuses (or, if Sound settings change later, mutes) a device sent to Default Output while Sound
  settings play through that same device, and Default Input into the device it stands for. A System Audio node
  feeding one of Junction's devices leaves out the apps using that device right now: those playing straight into it
  (they'd come out twice; unless it plays **Only through Junction**) and those recording from it (a DAW or voice chat
  would hear itself). When the device is Sound settings' output, the node says why it adds little.
- **Inspector**: level and mute per node and per cable (Option- or Command-click a fader to put it back to 0 dB), the
  virtual device's settings, the apps a System Audio node leaves out, and any problem a node has. A node's
  **Connections** are one row per node it's wired to: the wiring in a few words ("1–8 → 1–8", "1 → L R"), Disconnect,
  and one fader for all those cables (the loudest follows it, the others keep their distance, a cable turned all the
  way down stays down). Opened, a row shows a patch grid of the two nodes' channels (up to 16 a side; click a square to
  connect or disconnect them, a new cable at the loudest one's level) and each cable's fader, MIDI Learn and
  Disconnect; closed, a tinted keyboard button says MIDI drives one of its cables. A row is open in both nodes'
  inspectors; rows aren't saved. A cable shows its
  approximate delay; a receiving node (virtual device or output) has a buffer size (64–1024 frames, or automatic) and
  a sample-rate conversion setting.
- **Sample-rate conversion**: a device running at another rate than the virtual device it feeds or plays is
  converted, and its node shows it ("44.1 kHz, converted to 48 kHz"). **Automatic** is the default; **Off** combines
  the devices as they are, which needs them set to the same rate.
- **Routing** (toolbar power button, menu bar, ⇧⌘R) starts and stops everything. Junction keeps routing from the menu
  bar when the window is closed. **Settings** (⌘,) can open Junction at login (`SMAppService`; it then starts in the
  menu bar without its window) and hide its Dock icon so it lives in the menu bar only. Quitting stops routing, so
  while something plays ⌘Q asks first and offers **Close Window** instead (`QuitPrompt` in JunctionCore decides;
  **Ask before quitting** in Settings, or "Don't ask again", turns it off). It never asks when macOS logs out,
  restarts or shuts down, or when Junction quits by itself (an update relaunching it, uninstalling, snapshot mode).
- **Routing in the background** (builds made with `ROUTING_HELPER=1`; off by default, release builds included, until
  it has been tried on a real Mac): routing runs in **Junction Helper**, a small helper without a Dock icon inside
  Junction.app. Settings says "Routing runs in the background" and has **Keep routing after quitting Junction**: with
  it on, routing goes on after Junction quits and starts again at login; with it off (the default) the helper stops
  with Junction. To turn the helper off altogether, switch Junction off in System Settings › General › Login Items &
  Extensions; Junction then routes by itself, as plain builds always do.
- **Routing Log** (Routing › Show Routing Log, ⌥⌘L): what the router did and why (started, rebuilt, failed, trying
  again, tap membership). It also notes when Junction's window stops responding for a second or more (how long, and
  after 5 s while it lasts) and Junction's memory each time it passes another gigabyte, with how long Junction had
  been running (`FreezeWatch`). Events are also appended to `events.log` next to `graph.json`. **Copy Report** (or
  `Junction --diagnose`) makes a plain-text report for bug reports; it names your devices and apps.
- **Driver installs without a password** (builds made with `DRIVER_DAEMON=1`; off by default, like the helper): once
  Junction is allowed in Login Items, its driver installer installs, updates and removes the driver with no password
  prompt, and only the copy inside Junction, signed like it. **Settings** shows whether it's allowed.
- **Crash reports** (opt-in in Settings): after a crash, the next launch shows the whole report (the diagnostic
  report and macOS's crash log) and offers **Send Report** in release builds, or **Copy Report**.
- **Uninstall Junction…** (Settings): removes the driver, both helpers and the login item, and on request the saved
  setup and settings.

| Node | Left side (receives) | Right side (provides) |
| --- | --- | --- |
| Virtual device | what you send into it | what comes out of it (also what apps play into it) |
| Audio device / interface: its outputs | its playback channels | |
| Audio device / interface: its inputs | | its input channels |
| Default Output / Default Input | follows the device chosen in Sound settings | |
| App | | that app's sound (stereo, helpers included) |
| *App* through *virtual device* | | what that app plays into another of Junction's devices, on its own (up to 8 channels) |
| System Audio | | everything apps play, except the apps you leave out and Junction itself |

App and System Audio nodes can take their audio away from the speakers it normally plays on (**Only through
Junction**), so it is heard only where you route it.

**Per-app capture through a virtual device**: when an app plays into one of Junction's virtual devices, the sidebar's
Apps section and the + menu offer "*app* through *device*" on the other devices' canvases: just that app's sound
from that device, taken in the driver before the device mixes its apps together. An app is offered from when it first
plays into the device until it closes it; macOS's own services (Control Center, the login window…) aren't offered. It
counts as the device's own audio for the feedback rules. It needs Junction Driver Installer, so only builds made with `DRIVER_DAEMON=1` can hear it.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/canvas-light.png">
  <img src="docs/screenshots/canvas-dark.png" alt="Junction routing system audio without Discord and a microphone into a stream device">
</picture>

### Stream without chat

**Stream Without Chat…** (File menu, the + menu, the empty canvas's and inspector's Templates menu) builds the common setup in one step: a virtual device
("Stream Mix") fed by System Audio with Discord (or any chat app) and macOS's alert sounds left out. It offers the
apps using audio and the chat apps installed on your Mac; **Choose App…** adds any other. In OBS add an Audio Input Capture source
for "Stream Mix": viewers hear the desktop, music, games and DAW; the people in the call don't hear themselves. Your
own monitoring is unchanged.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/stream-template-light.png">
  <img src="docs/screenshots/stream-template-dark.png" alt="The Stream Without Chat sheet" width="60%">
</picture>

### More templates

Next to it, three more sheets build a virtual microphone (an input-only device) in one step:

- **Podcast…**: two microphones and a call into a recorder device, each on a channel pair of its own (microphone 1
  on channels 1–2, microphone 2 on 3–4, the call on 5–6), so the recording app gets every voice on separate tracks.
  Two inputs of one interface share its node.
- **DAW into a Call…**: what a music app plays (optionally with your microphone) as the call app's microphone.
- **Call into the DAW…**: the call app's audio as an input the music app records.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/podcast-template-light.png">
  <img src="docs/screenshots/podcast-template-dark.png" alt="The Podcast sheet" width="60%">
</picture>

### Scenes

A **scene** is a saved copy of the setup to switch back to in one step: which virtual devices are on, their volumes
and mutes, and every canvas with its cables, levels, mutes and Effects nodes, calibration nodes and their wiring included.
Where nodes sit, their names and what a calibration does (its EQ, On and Amount, which belong to the speakers or
headphones) don't count: changing them keeps you in the scene, and switching leaves them as they are. **New Scene from Current Setup…** (Routing menu, the sidebar's Scenes section) saves one; switch
between them from the **Routing** menu (⌃⌘1…⌃⌘9), the **menu bar** icon or the sidebar, where a scene's context menu
also updates, renames or deletes it. Changes made after switching show the scene as changed, with **Update** to keep
them in it. Switching changes only the canvases that differ: sinks that stay the same keep playing (with their new
levels) and the others are rebuilt with the usual cross-fade. Devices made after a scene are left as they are; a
deleted device leaves every scene.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/scene-menu-light.png">
  <img src="docs/screenshots/scene-menu-dark.png" alt="The Routing menu listing the Streaming and Recording Only scenes" width="60%">
</picture>

### MIDI control

Any MIDI controller can drive a cable's level, a node's mute, an effect's bypass, a virtual device's on/off switch and
scene switching. Click the keyboard button beside a control (or **Learn MIDI Control** in a scene's context menu) and
move a fader, knob, encoder, pad or key, or send a program change. Faders and knobs **pick up** a level before moving
it, so it never jumps; endless encoders (three common kinds) nudge it. **Settings › MIDI** lists the controllers and
mappings, sets how each control's values are read and removes mappings. MIDI is read wherever routing runs, so with
routing in the background it keeps working after Junction quits.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/midi-learn-light.png">
  <img src="docs/screenshots/midi-learn-dark.png" alt="MIDI Learn waiting for a control for the microphone's mute" width="60%">
</picture>

### Mixer and headphone monitor

**View › Show Mixer** (⌘2, or the Canvas/Mixer switch in the toolbar) shows a device's canvas as a mixing desk: a
strip per source, the device and each output, with a fader, a pan knob where the cables have a left and a right,
mute, solo and meters. It edits the same levels, mutes and cables as the canvas (⌘1 goes back); Effects and
calibration nodes are edited on the canvas. The **Monitor** strip plays the device's sources on headphones or
speakers at levels of its own, before their faders, so you can hear yourself differently from the stream. **S** on a
strip, or **Listen on Monitor** in a port's context menu on the canvas, sends just that to the monitor, without
changing the device's mix.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/mixer-light.png">
  <img src="docs/screenshots/mixer-dark.png" alt="The Stream Mix mixer: strips for System Audio, Music through DJ Deck, the microphone, the device and the headphones, with the microphone soloed on the monitor">
</picture>

*Screenshots show a made-up set of devices; GitHub shows the light or dark set to match your theme.*

Junction is open source under the GNU General Public License, version 3 or later (`LICENSE`). Copyright (C) 2026 omso.

## Download

Download the newest preview from the [Releases page](https://github.com/kitedrake/junction/releases): the
`Junction-<version>.zip` file under **Assets**. It needs macOS 26 or later and runs on
both Apple silicon and Intel Macs.

**Preview build.** Junction isn't signed or notarized by Apple yet, so macOS warns about it the first time you open
it. To open it anyway:

1. Unzip the download and move Junction to your Applications folder.
2. Open Junction. When macOS says it can't verify the app, click **Done**.
3. Open **System Settings › Privacy & Security**, scroll down to **Security** and click **Open Anyway** next to the
   message about Junction. The button shows for about an hour after you tried to open the app.
4. Confirm with **Open Anyway** and your password or Touch ID when macOS asks. From then on, Junction opens normally.

On current macOS, right-clicking the app and choosing **Open** no longer skips this warning. If you prefer Terminal:
`xattr -dr com.apple.quarantine /Applications/Junction.app`

Then press **Install Driver…** in the sidebar to add Junction's audio driver (see [Install and run](#install-and-run)): macOS asks for an administrator password, and all sound stops for a moment while Core Audio restarts.

## Install and run

```sh
./build.sh                       # builds build/Junction.app (universal, ad-hoc signed) with the driver inside
open build/Junction.app
```

The first time, the sidebar and canvas offer **Install Driver…**: macOS asks for an administrator password, the driver
is copied to `/Library/Audio/Plug-Ins/HAL/JunctionDriver.driver` and Core Audio restarts (all sound stops for a
moment). By hand: `sudo sh scripts/install-driver.sh build/JunctionDriver.driver`; remove it with **Routing ›
Uninstall Driver…** or `sudo sh scripts/uninstall-driver.sh`. Builds made with `DRIVER_DAEMON=1` install, update and
remove it without a password through **Junction Driver Installer** once the user allows Junction in System Settings ›
General › Login Items & Extensions (see "How it works"); until then, and in every other build, they ask for the
password as above.

**Junction › Settings… › Uninstall Junction…** removes the driver, Junction Helper, the driver installer and the login
item, and on request the saved setup (`~/Library/Application Support/Junction`) and both apps' preferences, then
quits; the user moves the app to the Bin.

Each copy of Junction carries its own driver, versioned separately from the app (`Driver/VERSION`, bumped only when
the driver changes, so an app update doesn't ask for the driver again). When it is newer than the installed one,
the sidebar, the menu bar and the Routing menu offer **Update Driver…** with both versions; an older copy of Junction says so and doesn't offer to go
back. Whenever Core Audio restarts (a driver install or update, or a crash), Junction rebuilds its routing by itself.
It also rebuilds a single device's routing when a device it uses changes sample rate or channels, or when its audio
stops moving (checked every 2 s, e.g. after sleep). Routing that fails to start is tried again after 2, 4, 8… up to
60 seconds, and the node says why and when.

macOS asks for two permissions the first time routing needs them, for the process that routes (Junction, or Junction
Helper when routing runs in the background; the prompts and the banner name it): **Microphone** (reading any input, including
Junction's own devices) and **System Audio Recording** (App and System Audio nodes). Junction asks for Microphone
access itself as soon as routing needs it; if it's refused, a banner opens the right System Settings page, and
routing is rebuilt once it's allowed. macOS offers no way to check System Audio Recording, so an App or System Audio
node that hears nothing for 8 s while the apps it captures are playing shows a hint with a button to that page
instead. With ad-hoc signing macOS asks
again after every rebuild; build with `SIGN_IDENTITY="Apple Development: …" ./build.sh` (or the older
`JUNCTION_SIGN_IDENTITY`) to keep them. A Developer ID identity also turns on the hardened runtime with
`Resources/Junction.entitlements` (audio input), as notarization requires.

Junction's bundle ID is `com.kitedrake.junction`, and its helper, driver installer and driver use
`com.kitedrake.junction.*`. Builds before 0.1.1 used `local.junction.*`: the first launch of a newer build copies
their settings across, and it offers **Install Driver…** again, which replaces the older driver.

Requires macOS 26 (Liquid Glass and app capture by bundle ID) and Xcode 26 or newer; the scripts use Xcode's toolchain.

## How it works

Three parts (five with the helpers):

1. **Driver** (`Driver/JunctionDriver.c`): a Core Audio HAL plug-in (AudioServerPlugIn) loaded by `coreaudiod`. It
   publishes up to 32 loopback devices. The app sends it the list of enabled devices through a custom property on the
   plug-in object (`jcfg`: uid, name, channels, sample rate); the driver adds, renames, reshapes (through the host's
   configuration-change path) and removes devices to match, and saves the list in Core Audio's own storage so the
   devices exist after a restart even when Junction isn't running. Audio written to a device's output lands in a ring
   buffer indexed by sample time and is read back by its input. Core Audio runs a separate IO cycle for every app
   that plays or records (Junction's aggregate device, a DAW, a browser), each with its own buffer size, so every
   frame of the ring is stamped with the sample time it was written for: cycles writing the same frames add up,
   reads leave the ring as it is (any number of apps can record), and a frame from an older lap reads as silence
   (driver 0.3.3; before, the last app to write replaced the others and the first to read took the audio away from
   the rest, which garbled a device that a DAW used as both input and output while Junction fed it). An app's reads
   leave out its own sound (driver 0.3.4): for each app client (not Junction's own, with a bundle ID, up to 8 per
   device) the driver keeps what it plays in a ring of its own, takes it as being in the mix once that app's own
   `WriteMix` has added it (at the gain that `WriteMix` applied, ramp included), and subtracts it from that app's
   `ReadInput`. Output that never reached the mix is never subtracted, so if a host mixed apps before `WriteMix`
   the app would simply hear itself, as before. Every device labels channels 1-2 left and right in its preferred
   channel layout and the rest discrete (before 0.3.4 only a 2-channel device did): macOS's stereo mixdown for a
   System Audio tap spread an unlabelled device's channels over both sides, so it got quieter the more channels the
   device had. Before that mix, the driver copies each client's
   output (`ProcessOutput`, keyed by the pid and bundle ID `AddDeviceClient` reported) into a ring of its own in one
   shared memory region (layout: `Sources/JunctionKernel/include/JunctionCaptureRing.h`): 32 client slots of 8192
   frames and up to 8 channels, indexed by the device's sample time, one writer and any number of readers, lock-free
   (a seqlock on the frames: readers get silence, never a mix of two laps, for frames overwritten while they read; a
   cycle longer than the ring keeps its end). Junction's own processes and clients without a bundle ID aren't
   captured. The plug-in's `jcli` property lists the captured clients and announces changes. The region reaches
   Junction only through Junction Driver Installer: the driver sends it (an XPC shared memory object) to the daemon's
   second Mach service, `com.kitedrake.junction.driverd.capture`, which `AudioServerPlugIn_MachServices` in the driver's
   Info.plist lets it reach from coreaudiod's sandbox; the daemon accepts it only from Apple's Core Audio processes
   (code-signing requirement, user `_coreaudiod`) and maps it only for Junction and Junction Helper signed by its own
   team. The router's IOProc reads an app's rings (all its processes on that device, mixed) into a sample-rate
   converter on the driver's clock, like a converted device.
2. **Planner** (`Sources/JunctionCore/Planner.swift`): turns the graph into one plan per destination ("sink"): a
   private aggregate device whose first sub-device is the sink (the clock), followed by every source device (with
   drift compensation) and one process tap per App/System Audio node. A source device at another nominal sample rate
   stays out of the aggregate when the sink's conversion is Automatic and is listed as converted instead; the set of
   converted devices is part of the sink's structure, so a change rebuilds it. It drops cables that would feed a
   virtual device back into itself (for example via Default Output set to that device), and notes missing devices and,
   with conversion off, sample-rate mismatches. Each source gets a slot of lanes in its sink, one per channel its
   cables use, after all the input channels; routes read the lanes. Only Effects nodes hold effects, so the slots' and
   the sink's own chains stay empty (the kernel still runs them when given). Effects and calibration nodes aren't
   sinks: each one a sink plays becomes a bus of that sink (`BusPlan`, upstream first), a sub-mix with lanes of its
   own after the slots'. Routes into a bus come from sources (at the source's level and mute times the cable's) or
   from earlier buses (at that node's level and mute times the cable's); the bus runs its chain (an Effects node's
   effects, or the calibration's correction, channel k on calibration channel k), and later buses or the sink's own
   routes read it. Only the sink's own routes get its master gain. A bus nothing live feeds is dropped and its cables
   are idle, and so is a calibration channel nothing feeds; an Effects node after the device reaches one output, so
   its plugins run in one sink. The bus layout and which lanes routes read and write are part of a sink's structure;
   effects aren't.
3. **Router** (`Router.swift` + the C kernel in `Sources/JunctionKernel`): builds the taps and aggregate devices and
   runs one IOProc per sink. The IOProc is plain C (no Swift reference counting, locks or allocation on the audio
   thread): it copies aggregate input channels to sink output channels with gains that glide over one buffer, and
   keeps peak meters. Each converted device runs its own IOProc outside the aggregate, writing into a lock-free
   single-producer, single-consumer ring; the sink's IOProc reads it through a 64-tap polyphase windowed-sinc
   resampler (Kaiser window, 256 interpolated phases, passband to 91 % of the lower Nyquist frequency). The ratio
   follows both clocks' rates, measured from their IO time stamps, and is nudged by at most 0.25 % to hold the ring at
   its target fill, counted at the sink's current time (`inNow`, not its output time, which lies a buffer ahead);
   underruns and overruns fade out and back in over 64 frames instead of clicking. The converter's
   buffering and filter delay (32 input frames) count in the sink's delay estimate. Gain and mute changes don't
   rebuild anything; adding or removing cables rebuilds only the sinks they touch. Each IO cycle runs the source
   slots, then each bus in order (its lanes cleared, its routes mixed with their glide, its chain, peaks before and
   after it), then the sink's routes with the master gain; a route can only read buses that already ran
   (`jk_renderer_create_buses` refuses anything else). A rebuilt sink is built next to the running one, then the two
   cross-fade over 25 ms, so edits don't leave a gap or click. When apps start or quit, taps are updated in place.
   A System Audio tap feeding a Junction device also leaves out processes whose devices (`kAudioProcessPropertyDevices`)
   include that device, output side unless it mutes them, input side always; the router listens to each process's
   devices and IO state while such a tap runs, so a switch updates the tap at once. These go by process object only,
   never bundle ID, so an app's other helpers stay in and nothing sticks after the app moves.
   **Effects** (`Effects.swift`, `JunctionEffects.c`): a chain is an ordered list of stages for a fixed number of
   non-interleaved channels. Gain, pan (a balance), mono, a noise gate and Calibration's correction (see below) are
   built into the kernel; the high-pass filter (AUHighPass), equalizer (AUNBandEQ, three bands), compressor
   (AUDynamicsProcessor) and limiter (AUPeakLimiter) are Apple's Audio Units, created and initialised on the router's
   queue (non-interleaved float at
   the sink's rate, `MaximumFramesPerSlice` 4096, input callback and buffers made there) and rendered by the kernel
   with `AudioUnitRender`. A slot without effects passes its channels through without a copy. Bypass and the built-in
   effects' parameters are atomics; Audio Unit parameters go through `AudioUnitSetParameter`. Any other change builds
   a new chain and swaps it in with one atomic pointer exchange; the old chain is freed once every IO cycle that
   began before the swap has finished (counted by the IOProc), or once the IOProc is gone. Units live in a pool keyed
   by effect (before or after the mix), so a rebuilt sink and a new chain reuse them with their state; a unit two
   sinks reach during a cross-fade is rendered by one at a time (a try-lock; the other passes the audio through).
   A chain before the mix has the source's channels its cables use; after the mix, all of the sink's outputs. A unit
   that refuses that count (most plugins take only mono or stereo: `kAudioUnitErr_FormatNotSupported`, -10868) is
   set up again with the outputs the cables play into, then the first two of those, or a single channel fed to both
   sides of a stereo unit (`EffectUnit.channelChoices`). The kernel renders it on just those channels
   (`jk_chain_add_unit_channels`: copied in and back, a shared channel averaged); the others pass through it, and
   when that leaves out channels that carry sound, the effect's box says which and offers the others (pairs for a
   stereo unit, single channels for a mono one, `EffectFit`) under **Runs on**; the choice is kept in
   `Effect.channels` and tried after the channels that carry sound, and ignored once they no longer do.
   **Calibration** (`CalibrationEffect.swift`, the correction stage in `JunctionEffects.c`): per channel, a cascade
   of up to 32 biquads in direct form I with double-precision state, then a delay of up to 50 ms (its buffer is made
   with the chain), the channel's level and the preamp. Its settings are an immutable block of coefficients made for
   the chain's sample rate on the router's queue whenever the profile or Amount changes (Amount scales the filters'
   gains in dB, and the preamp with them), swapped in with one atomic exchange without rebuilding the sink; the
   audio thread runs the old and new settings side by side for one buffer and cross-fades between them, the new
   filters starting from the old ones' signals. An old block is freed once a cycle that began after the swap has
   finished. A calibration stage's map says which calibration channel each output channel plays (or none: it passes
   through with no filters, delay or level change); a profile with one channel corrects every mapped channel, one
   with several (speakers) channel by channel; a map change swaps the block like any other change. The stage reports
   no delay of its own.
   Each chain's `kAudioUnitProperty_Latency` is added to the sink's delay estimate (along the longest path through
   buses) and shown on its node. Meters on sources and sinks are taken after their effects, and on Effects and
   calibration nodes before (inputs) and after (outputs) their chain. Effects run wherever routing runs (Junction Helper or the app).
   **Plugins** (`Plugins.swift`, `PluginWindows.swift`): the picker lists `kAudioUnitType_Effect` components from
   `AVAudioUnitComponentManager`. A plugin is an effect with its component codes, name and maker; its unit is made
   with `AudioComponentInstantiate(…, kAudioComponentInstantiation_LoadOutOfProcess)` (waited for on the router's
   queue, given up after 10 s), and in process only when macOS can't host it out of process. Apple's units Junction
   offers itself load in process. A plugin's window opens in the process that runs its unit (the app asks Junction
   Helper over XPC, `openPluginWindow`): the unit's view controller (`kAudioUnitProperty_RequestViewController`,
   which also serves units hosted out of process), its Cocoa view (`kAudioUnitProperty_CocoaUI`), or Apple's
   `AUGenericView`. While it is open, and when it closes, the unit's ClassInfo is read back (every 2 s, sent only
   when it changed) and the app saves it into the effect's `state`. The kernel times every chain stage and every IO
   cycle with `mach_absolute_time` (atomics only): a stage taking over half its buffer's duration counts a stall, a
   cycle taking over 90 % an overload of its sink. Every 2 s the router turns the counts into each effect's CPU share,
   peak and delay and each sink's overloads (carried across rebuilds), and `StallWatch` offers an effect for bypass
   after three stalls within 10 s, or one render longer than a whole buffer while its sink overloaded (never a
   bypassed one). A plugin whose component isn't installed is left out of its chain (the audio passes through) with
   its saved state untouched; the plan still lists it, so it comes back once installed. `EffectPool` writes each
   plugin it loads (out of process or not, load time, format, sink), each failure (once until the reason changes,
   with the component codes) and each plugin it lets go of to the routing log; the router adds plugin windows opened
   (own view or generic), and the app the list the picker read (count, time, what's new or gone).
4. **Junction Helper** (`Sources/JunctionHelper`, `RoutingService.swift`, `RoutingClient.swift`, `RoutingXPC.swift`):
   in builds made for it, the planner and router run in a UI-element app (no Dock icon) at
   `Junction.app/Contents/Library/LoginItems/JunctionHelper.app`, which Junction registers with
   `SMAppService.agent` (launch agent `Contents/Library/LaunchAgents/com.kitedrake.junction.helper.plist`). launchd starts it
   at login and when the app connects to its XPC service, `com.kitedrake.junction.helper`. The helper reads `graph.json` at
   launch, plans and routes, and follows Core Audio restarts, wake and device changes itself. The app stays the
   editor: it saves `graph.json`, sends every change to the helper, and receives statuses, meters, routing events
   (the helper writes them to `events.log` too) and the helper's Microphone permission; it can also ask for a
   rebuild or for the permission, and hold sinks while it measures speakers (protocol 4; they come back when it
   resumes them or goes away). Messages are Codable values sent as JSON over one `NSXPCConnection` method each
   way; each side checks the other's code signature (bundle identifier, and the team when there is one). Without
   "keep routing", the helper stops routing and quits when no app is connected. The app routes in its own process
   when the build doesn't use the helper, in tests, in snapshot mode, when the helper is turned off in Login Items,
   and when it can't reach the helper (it then logs why).
   **MIDI control** (`MIDI.swift`, `MIDIInput.swift`) runs in the same process as routing: a CoreMIDI client listens to
   every source (reconnecting as controllers come and go) and reads MIDI 1.0 channel messages out of CoreMIDI's
   Universal MIDI Packets. `MIDIControl` turns each message into `MIDIAction`s using the graph's mappings, with
   pick-up and button state kept per mapping, and makes MIDI learn's new mapping. The helper makes the changes,
   replans (levels and mutes only change route and master gains through the kernel's atomic setters, as a fader in
   the inspector does) and sends them to the app, which makes them too and saves; with no app connected, the helper
   saves `graph.json` itself and publishes the devices when a switch turned one on or off. MIDI learn is asked of
   the helper over XPC (protocol 3).
5. **Junction Driver Installer** (`Sources/JunctionDriverDaemon`, `DriverDaemon.swift`): in builds made for it, a
   launch daemon at `Junction.app/Contents/Library/HelperTools/JunctionDriverDaemon` (plist
   `Contents/Library/LaunchDaemons/com.kitedrake.junction.driverd.plist`), registered with `SMAppService.daemon` when the app
   starts. Once the user approves it, **Install Driver…**, **Update Driver…** and **Uninstall Driver…** go to it over
   XPC (`com.kitedrake.junction.driverd`) instead of the administrator prompt. It runs as root, started on demand, and quits
   after a minute without requests. Requests name no paths: it installs only the driver inside its own Junction.app,
   copies it into a root-owned staging folder first, and installs that copy only when its signature is intact, has
   the driver's identifier and the daemon's own team (so the app's); then it restarts Core Audio. It keeps a newer
   installed driver unless the user picked **Install Older Driver…**. It accepts connections only from
   `com.kitedrake.junction` signed by the same team; an ad-hoc signed daemon accepts none. The app falls back to the
   administrator prompt when the daemon isn't approved or can't be reached, but not when it refuses (a driver whose
   signature doesn't check out is reported, not installed another way).

The graph is saved to `~/Library/Application Support/Junction/graph.json` (schema 5: nodes belong to a device's
canvas, receiving nodes can set a buffer size and sample-rate conversion, named scenes are kept in `scenes`, and a
source can be an app through a virtual device, `appThroughDevice`, which older files can't contain; nodes keep their
effect chains in `effects`: each effect's four-character `type`, `subtype` and `manufacturer`, `bypass`, the
`parameters` set in Junction, and an Audio Unit's `state`, its `kAudioUnitProperty_ClassInfo` as a base64 binary
property list, restored when its unit is made; a plugin also keeps its `name` and `vendor`, so it can be named while
missing; codes with bytes that aren't printable are written as `0x` and eight hex digits; a Calibration effect keeps
its `calibration` profile: name, kind, date, device, per-channel filters, delay and level, preamp, target, limits,
measured curves and, for measured speakers, `alignment` (each channel's arrival and whether the channels are lined
up; optional, so profiles without it still load and refit from their delays); new in schema 5, so schema 4 files load unchanged with none).
Schema 6 adds, both optional, a library preset's `library` credit and a headphone profile's `adjustment` (tilt and
shelves on top of the preset); schema 5 files load unchanged, and any a development build wrote there are dropped.
Schema 7 adds, both optional, a profile's `customFilters` (the user's bells and shelves) and a ranged preset's
`fullRange` (its filters and preamp as they came); schema 6 files load unchanged, and a development build's are put
back as they came, without custom filters.
Schema 8 gives a hardware device's node its side, `role` (`source`: its inputs; `output`: its outputs). Before, one
node was both: a schema 7 file's node wired on one side becomes that side, an unwired one its outputs (its inputs if
it has no outputs), and one wired on both sides is split. It stays as the inputs, keeping its ID (so monitor sends
still find it), and a new node becomes the outputs, with the cables into it, its Calibration and copies of its level,
mute, settings and other effects, which had worked on both sides. The new node's ID, its effects' copies and twins of
MIDI mappings of its mute and those effects' bypass are derived from the originals, so scenes split into the same
nodes. Each half goes to its own side of the virtual device, below the nodes there.
Schema 9 adds, both optional, a node's own `name` (a virtual device keeps its name on the device) and low cuts
(`highPass`, 12 dB/octave) among a profile's filters; schema 8 files load unchanged, and a development build's names
and low cuts are dropped. Schema 10 adds `activeScene`, optional: the scene last switched to, saved or updated, so
a setup changed since shows as that scene changed (dropped when its scene is gone), and an effect's optional
`channels`, the chain channels chosen for a plugin that doesn't take them all; schema 9 files load unchanged.
Schema 11 makes Calibration a node: `calibrations` lists them (each a Calibration effect, which keeps the ID MIDI
mappings and fader keys use, with a `name` and `channels`), and a `calibration` node points to one by ID. Each
output's Calibration effect in an older file becomes a calibration named after the output and a node spliced into the
output's device cables, in the setup and in every scene (which keep the Calibration the setup has, as switching did),
calibration channel k being the output's k-th wired channel, with per-channel profiles renumbered to match; a second
Calibration on an output, one on another node, or one on an output nothing plays into becomes an unwired calibration
node. IDs are derived from the originals, so the setup and its scenes make the same ones.
Schema 12 adds Effects nodes (`effects`, with its `channels`): from then on only they hold `effects`. Each node's own
effects in an older file move into an Effects node of their own, in the setup and in every scene: a source's after
it, on the channels its cables use (those cables now leave the Effects node), the virtual device's and an output's in
front of it (after any calibration), on the channels cables play, and one on an unwired node beside it, unwired.
Sources go first, then devices, then outputs, so the chains run in the same order; effects keep their IDs (MIDI, fader
keys, plugin state and chosen channels carry over), and node and cable IDs are derived from the originals. A source's
level now comes before its effects, a device's or output's after them. Changed canvases are tidied up. Saved targets are kept apart, in `targets.json` beside it: each one's name, tilt and
shelves, and filters; a file that can't be read is put aside as `targets.json.unreadable`. A schema 1 file from the
shared-canvas versions is converted on load: each node moves to the canvas of the device it was wired to (unwired
ones to the first device), and cables between devices are dropped. Schema 2 files load with automatic buffer sizes;
schema 2 and 3 files get sample-rate conversion set to Automatic and start with no scenes and no effects (a schema 4
file without `scenes`, `effects` or `midi` has none either); parts of a scene naming a deleted device are dropped on load.
MIDI mappings are kept in `midi`: each one's `target` (a cable's level, a node's mute, an effect's bypass, a virtual
device's switch or a scene, by ID), its `trigger` (a controller, note or program number and its channel), its `mode`
(`absolute`, `toggle`, `relative`, `relativeOffset` or `relativeSigned`) and the `controller` it was learned from.
Mappings whose target is gone (and no scene holds it) are dropped on load and with every edit.
Headphone monitors are kept in `monitors`, at most one per virtual device: its `device`, its `output` (a `device` by
UID, or `defaultOutput`; absent when it plays nowhere), `gainDB`, `isMuted`, a `sends` entry per source whose
monitor level was changed (`node`, `gainDB`, `isOn`; others are heard at 0 dB) and `listening`, the ports solo/listen
sends to it (saved, since the helper gets the graph this way, but cleared on load). Older files and schema 4 files
without `monitors` have none; a deleted device's monitor is dropped. The mixer has no state of its own: a strip's pan
is the level of its cables to the left and right channels (`Mixer.panCables`: a source's own cables when each reaches
only the device's channel 1 or 2, through Effects nodes; else, if it alone feeds them, its Effects nodes' cables).
The planner adds a monitor as one more sink after the canvas's own (using the ID of the monitor), fed by copies of
the cables into the device at the monitor's levels, without the sources' levels, mutes or effects (through Effects
and calibration nodes, without theirs either); it never plays into one of Junction's devices (`Rules.monitorProblem`,
also checked by the planner while Default Output points at one), so it can't close a loop.

A hardware device is saved by its Core Audio UID, with its name and channels. A device can come back under another
UID: macOS builds a USB device's UID from its serial number or, without one, from the port it is plugged into. When a
device the setup names is missing and one device that wasn't there before appears under its name, unused by the
setup, `Graph.returnedDevices` matches them and `Graph.adopt` points the nodes on the canvases and in scenes, the
monitor and calibrations made for it at the new UID (logged in the Routing Log). A name that two missing or two newly
appeared devices share is left alone, and while Junction runs, an identical device that was already plugged in isn't
taken over (at launch every device counts as new). Undo keeps the new UID while the old one stays missing.

Faders (levels, pan, monitor sends, effect settings, device volumes, and MIDI controllers' levels) don't change the
graph while they move: changing it redraws most of the window, about 100 ms, which capped a fader at about ten steps a
second. `AppModel.moveFader` keeps each move in `FaderMoves`, sends the router and the helper the graph with the moves
applied, and shows the value in the controls reading `AppModel.fader(key)`. The graph changes once when the fader is
let go (`endEditing`, one undo step; a MIDI controller's moves aren't undo steps), or after a second without a move.
Dragging nodes works the same way: `NodeDrag` holds where the dragged nodes started and how far they moved, the nodes'
places, the cables and the minimap read it, and the graph gets the new places when the drag ends (`endNodeDrag`).

## Development

```sh
./test.sh                                        # engine tests, kernel stress test + driver harness (sanitizers), installs nothing
build/Junction.app/Contents/MacOS/Junction --self-test   # bundled driver, helper and installer, planning, kernel, XPC, saving, inspector and Calibration view sizes
build/Junction.app/Contents/MacOS/Junction --list        # driver status, devices, apps using audio
build/Junction.app/Contents/MacOS/Junction --diagnose [file]   # bug report: versions, devices, plan, events, setup
build/Junction.app/Contents/MacOS/Junction --loopback-test   # with the driver installed: tone in, tone out
build/Junction.app/Contents/MacOS/Junction --device-test     # with the driver installed: add, rename, reshape, remove
```

The kernel stress test (`Tests/KernelHarness/stress.c`) runs the sample-rate converter and the renderer under
address and undefined-behaviour sanitizers with random buffer sizes, stalls on either side and every pair of common
rates, then swaps effect chains (random built-in effects, before and after the mix) from one thread while another
renders through them, so a chain freed too early shows up as a use-after-free. The plugin-channel tests register a
stand-in Audio Unit that takes only stereo and check it runs on an interface's played outputs, on a mono source (both
sides, averaged) and on two of four played outputs (with the note), leaving the other channels as they were. The
device-side tests split an old
setup's interface wired both ways (cables, effects, level, MIDI, monitor send, scene, places without overlaps) and
check the plan routes the same cables, with Calibration no longer on the inputs. The returning-device tests bring an
interface back under a new UID (nodes, scene, monitor, Calibration, the plan) and check that names shared by two
devices, devices already plugged in or in use, and Junction's own devices are left alone. The calibration-node tests
put two calibrations on one four-output interface (routes, buses, placement), multiply levels (the floor stays
silent), check every wiring refusal and the loop guard through a calibration, bridge the outputs when a node or a
calibration goes, and convert schema 10 setups (renumbered profiles, MIDI, scenes still current, the same result
twice). The Effects-node tests cover sub-mixes, chains on either side, idle cables, every shape rule, the loop
guard through processing nodes, random wiring checked against both the editor's rules and Tidy Up, removal,
monitors, the router's bus chains, Add Effect, dropping one on a cable, the mixer's strips, and schema 12 conversions
(every kind of node, scenes, the same result twice, paste). The kernel tests mix into buses in order, glide their
routes, refuse a route back to a bus that already ran and keep buses silent for oversized cycles; the stress test
swaps bus chains while rendering. The engine tests drive chains with a
fake effect (order, bypass, swapping while rendering, no allocation on the rendering thread, counted through
libmalloc's logging hook) and render Apple's four units, which needs no permission. Calibration's tests compare the
correction stage's response (an impulse through the kernel, read at the grid's frequencies) with the profile's
computed curve within 0.1 dB at 44.1, 48 and 96 kHz, at several Amounts and with low, high-Q filters at 96 kHz; check
the delay and level sample by sample, that extra channels are left exactly as they were, that settings switched every
buffer don't step, that changing them doesn't allocate on the audio thread, and the profile through `graph.json` and
schema 4 files. The target tests check the low cut against the cookbook formulas, EQ files with low and high cuts
read and written, your own cuts (no gain, a gentle Q), the target of a headphone profile (its tilt, shelves and
filters) and of a measured one (fitted again, keeping your filters), saved targets (put on any profile and
recognised, saved again under the same name, renamed, deleted, an unreadable file put aside), dragged range edges
(rounded, snapped to the ends, kept apart), node names (shown everywhere, cleared, saved) and the schema 8 to 9
upgrade. The stress test also swaps correction blocks while another thread renders through them, and starts
and stops measurement takes while another thread runs the measurement IOProc with random buffers and lost ones. The plugin tests use Apple's
units as stand-ins for third-party ones: the picker's list (AUDelay among the installed effects) and its search, a
setting made directly on AUDelay surviving its state through `graph.json`, a missing component left out of its chain
with its state kept, overloads counted per sink and stalls per stage (a fake effect that sleeps through its buffer),
the cost read from two timings, when `StallWatch` offers a bypass, when `FreezeWatch` notes a freeze or memory (with
a stand-in clock and memory, and once with the main thread really held), and the routing log's plugin lines (loaded,
reloaded for a new rate, a missing one logged once, closed, the picker list's changes). They also print what AUDelay costs as a plugin
(where it ran, load time, CPU share at 256 frames, latency); `--self-test` prints the same for a 512-frame buffer. The driver harness (`Tests/DriverHarness/harness.c`) loads the driver into a test process with a stand-in Core Audio
host and checks the device list, properties, configuration changes, saved state across a simulated restart (also a
list saved by driver 0.1), bit-exact loopback, the volume and mute controls with their ramp, directions and their
hidden companions, channel names, icons, hidden devices, property-change notifications, the shared clock (same
clock domain and identical zero time stamps over many periods, also for a device added later or reformatted), and
per-app capture: two fake clients play different signals and each ring holds only its own, Junction's own and
nameless clients get no ring, nor do clients that never start IO, a client keeps its ring while stopped, clients come
and go (a reader of one that left is told, a new one gets a fresh ring), gaps read as silence, an overlong cycle and a
reader that fell behind are handled, a reader racing the writer never sees a torn frame, clients past 32 aren't
captured while all 32 play, and a client starting IO then takes the ring of the one stopped longest ago. It also
checks that an app recording from the device it plays into gets everyone but itself (Junction's own and nameless
clients get the whole mix), also during a volume ramp, after a channel change, when its `WriteMix` didn't happen,
when it starts IO twice, leaves without stopping, or is past the 8 apps per device, and when its device is removed
while it runs; and that channels 1-2 are labelled left and right. The harness reaches the region through
`JunctionDriver_CaptureRegion`, an exported function coreaudiod never calls. The Swift tests read a fake region written
with the driver's own functions, pump it through the kernel into a converter, hand it from the daemon's broker to
Junction over XPC (in one process) and plan and loop-check the new source. The
driver's device icons are drawn by `scripts/make-driver-icons.swift` into `Driver/Icons`; `build.sh` copies them
into the driver bundle. `--loopback-test` is the real-system check: it adds a temporary device, plays 997 Hz into it,
records its input, and restores the device list. It needs microphone permission for the app running it (Terminal).
`--device-test` checks that Core Audio follows the driver (a temporary device appears, is renamed, changes channels
and rate, reports a rate set from outside, disappears and returns); it opens no audio and needs no permission.

**Speaker and headphone calibration**: calibration nodes run profiles, load headphone EQ presets and measure
speakers through the Calibrate Speakers sheet, which plays its sweep on the device outputs the calibration is wired
to. JunctionCore has the maths, without device access
(`Calibration*.swift`): an exponential sine sweep (20 Hz to 20 kHz or 0.45 × the rate)
with its regularised inverse and deconvolution to an impulse response, arrival-time detection, the response on a
fixed 240-point log grid through a frequency-dependent window, 1/3-, 1/6- and 1/12-octave smoothing, level-matched
power averaging of listening positions, microphone calibration files and measurement text exports, a target (flat,
tilt, shelves), a fitter (peaking and shelving filters within boost and cut limits, narrow deep dips left alone, a
preamp keeping the curve at or below 0 dB, per-channel delay and level), cookbook biquad coefficients for any rate
(peaking, shelves and second-order low- and high-passes), parametric EQ preset import and export, and
`CalibrationProfile`. The
tests use simulated rooms (known filters, delay, noise, clock drift).

**Headphone library**: `HeadphoneLibrary` (JunctionCore) reads the bundled copy of an open headphone EQ database
(`Resources/HeadphoneLibrary`, JSON Lines compressed with LZMA, credited in the app; `build.sh` copies the folder into
`Contents/Resources`). It decompresses it with Foundation, reads brands, models and parametric EQ presets, ignores
entry types and fields it doesn't know, and counts lines it can't read and presets whose model or brand is missing.
A preset's bands become Calibration filters (peaking, shelves with their Q, 12 dB/octave low- and high-passes); one with a band
type Junction doesn't have is listed as unavailable with the reason and never half loaded. The index is built once,
off the main thread; search ignores case, accents and spacing, ranks prefix matches first and filters by the styles
the data has (over-ear, in-ear, earbuds…). A preset becomes a headphone `CalibrationProfile` named after the brand and
model that keeps the preset's id, author, details and link (`library`, new in graph.json schema 6).
`HeadphoneAdjustment.swift` adds a headphone profile's tilt and shelves on top of its preset (`adjustment`, a
`CalibrationTarget`, also new in schema 6): extra cookbook shelves after the preset's filters (the tilt as five
shelves two octaves apart, within about 0.3 dB per dB/octave of a straight slope from 20 Hz to 20 kHz), at most seven
sections, played only when they fit beside the preset in the correction stage's 32, with the preamp lowered when they
need more room. Amount scales the adjustment's gains with the preset's, and exports write its filters too.
`CalibrationRange.swift` limits a profile to a range: a measured one is refitted with the fitter's range set, its
filters kept inside it and the response outside held flat; a preset's own response is fitted again within the range
(`CalibrationFitter.fitBand`, no more filters than it had) and to no change outside, keeping the preset in
`fullRange` to start each new range from and to put back for the whole range. A range is fitted off the main thread,
and the Calibration view shows the picked range at once (`CalibrationLimits.dragged` rounds a dragged edge to two
significant digits, snaps it to the ends and keeps the bottom at most two thirds of the top). The same file holds
custom filters (bells, shelves, low and high cuts; cuts have no gain and a Q of 0.5 to 2): played after the
adjustment at full strength, only as many as fit in the 32 sections, with the preamp lowered for their boosts.
`CalibrationTargets.swift` presents the adjustment and custom filters as a target: a profile's target curve (no
preamp), `retargeted` to change it (a measured profile is fitted again to the new target, a preset gets it as its
adjustment), and `TargetLibrary`, the saved targets in `targets.json`, which knows which one a profile is on. The tests use
made-up JSON Lines fixtures and the bundled file itself, and `--self-test` checks the bundled copy loads.

The library updates only on request: `HeadphoneLibraryCache` (`HeadphoneLibraryUpdate.swift`) downloads the database
from the project's mirror through a transport protocol (URLSession in the app) into a temporary file in
`~/Library/Application Support/Junction/HeadphoneLibrary`. It keeps the download only if it ends with a complete line,
nearly every line parses, it lists at least 1,000 models and 1,000 presets, and it is at least half the bundled
copy's uncompressed size. The database then goes in under its SHA-256, and `library.json` (its date, size and
SHA-256) is replaced by a rename, so a failed or cancelled update leaves the current copy as it was.
`HeadphoneLibrary.loadPreferred` uses the downloaded copy when its file matches its record and passes the same checks,
otherwise the bundled one, and `summary` says which, with its date and counts. The tests use a fake transport and
temporary folders. To refresh the bundled copy, run `sh scripts/update-headphone-library.sh`: it downloads the mirror's
file, checks every line parses, compresses it with `compression_tool` and updates `SOURCE.md`, then lists the
constants and test counts to update.

The Choose Headphones sheet's model is in JunctionCore (`HeadphonePicker.swift`), so the tests drive it without a
window: `HeadphoneLibraryStore` holds the library the app uses (read once when first needed, the downloaded copy or
else the bundled one) and its update state (updating, updated, or failed with the reason, Cancel included), shared by
the sheet and Settings. `HeadphonePicker` searches it with a style filter, chooses headphones (selecting their preset
in use, else their first loadable one), keeps the presets compared on the graph and their curves (the profile's own
response at full amount), and **Use** hands a credited `CalibrationProfile` for the output's current device to its
host, which the app applies as one undo step ("Use Headphone Preset"), adding a Calibration effect when the output has
none. `HeadphoneLibraryLicence` reads the bundled licence texts for Settings › Acknowledgements. The tests cover
search, choosing, comparing, Use and Undo, reopening on the preset in use, and the update states through the fake
transport. Snapshot mode uses a made-up library (made-up brands, models and authors) whose Update Library always
fails, so it never downloads.

The measurement engine (`Measurement.swift`) runs in the app's own process behind a device protocol: a noise-floor
check, a level check with pink noise on one channel (it reports the microphone's level and refuses a clipping input,
lowering the level 6 dB, no signal, or less than 30 dB above the noise; the sweeps play at the level it checked), then
one sweep per channel at each listening position, analysed with the maths above into a speaker profile. Before it
opens the devices it asks the router (in the app, or Junction Helper over XPC) to hold every sink that uses the output
or the microphone, and resumes them afterwards; held sinks are stopped and stay down through new plans, rebuilds and
retries. The real devices (`MeasurementDevice.swift`) never change a device's rate or settings: the output is the
clock, and the microphone joins it in a private aggregate device with drift compensation, or runs into the kernel's
sample-rate converter when the rates differ. The kernel's measurement stage (`JunctionMeasure.c`) plays and records in
the same IO cycles, counts lost buffers (a take with one is played again) and fades a cancelled take out within the
next buffer. The tests run it through a simulated output and microphone (a synthetic room with latency, clock wander,
noise, clipping, lost buffers and a microphone that disappears): a three-position measurement reproduces the room
within the maths' tolerances, each error says what went wrong, cancelling frees everything, and the held sinks are
exactly the affected ones, in the router and through the helper's XPC protocol. Measuring needs Junction's own
Microphone permission, asked with the usual prompt.

The Calibrate Speakers sheet's model (`SpeakerCalibration.swift`, in JunctionCore so it can be tested without a
window; the sheet is `CalibrateSpeakersSheet.swift`) runs the engine's blocking steps on another thread and keeps
each position's captures itself, so a position can be redone or dropped. Results are fitted from the curves as they
are saved with the profile (`CalibrationProfile.refitted`), so every change of the controls, and **Adjust Measurement…** on a
saved profile, refits without measuring, and refitting with the same settings gives the same profile. While the
results show, the app plays the fitted correction in the effect without editing the setup (it is added to the graph
that is heard, as a moving fader is); the before/after switch plays the correction off with only its average level
change over 100 Hz–10 kHz made up, and **Save** is one undo step. The sheet's tests drive it with the simulated
devices: the pages in order, redoing and dropping positions, refitting from the saved measurements, saving and
undoing, Adjust Measurement… without measuring and the comparison's level.

The Calibration view (`CalibrationView.swift`, the app's third workspace beside the canvas and the mixer) edits the
output's Calibration effect through `AppModel`: a range or a speaker target is fitted off the main thread
(`AppModel.fit`, which merges changes made while one runs and lands them as one undo step, keeping filters edited
meanwhile), and a filter dragged on the graph plays as it moves and is saved when let go. `FrequencyResponseGraph`
draws every response graph in the app; given range or filter editing it adds the draggable edges and the filter
points (their gestures, the scroll wheel, keys and VoiceOver actions). The window sizes its columns from the view's
own widths (it asks for none, so the sidebar and inspector keep theirs); at the window's minimum size it gets about
410 pt and its rows reflow (menus stack, the footer wraps), and narrower than 400 pt it scrolls sideways.
`--self-test` lays it out in 410 × 508 pt, with a filter selected and with measured speakers, and fails if it needs
more.

`build.sh` always puts Junction Helper and its launch agent into Junction.app; `ROUTING_HELPER` decides whether the
app registers and uses it (`JunctionRoutingHelper` in its Info.plist): `1` routes in the helper, `0` inside the app.
It defaults to `0` in every build, release builds included, until the helper has been tried on a real Mac.
`ROUTING_HELPER=1 SIGN_IDENTITY="Apple Development: …" ./build.sh` makes a development build with the helper. The
tests drive the helper's XPC protocol through an in-process listener with a stand-in router; `--self-test` checks the
helper bundle, its signature and launch agent, and the same XPC round trip.

`build.sh` likewise always puts Junction Driver Installer and its launch daemon plist into Junction.app (signed with
the identifier `com.kitedrake.junction.driverd`); `DRIVER_DAEMON` (`1` or `0`, written to `JunctionDriverDaemon` in
Info.plist) decides whether the app registers and uses it, and defaults to `0` like `ROUTING_HELPER`: builds without
it keep the administrator prompt and register nothing. The tests put the daemon's root actions (stage, check a
signature, install, remove, restart Core Audio) behind the `PrivilegedActions` protocol and check which copy it
installs, the version decisions, every signature verdict, that a copy failing the check is discarded, and the XPC
exchange, including refused callers. `--self-test` checks the daemon's bundle, plist and signature, the verdict it
would reach on the bundled driver (refusal in ad-hoc builds), and an install over XPC with stand-in actions. Nothing
is installed or registered by either.

Crash reports are opt-in (**Settings › Offer to send crash reports**). After Junction or Junction Helper crashes,
macOS writes `Junction-<date>.ips` or `JunctionHelper-<date>.ips` to `~/Library/Logs/DiagnosticReports`; the next
launch finds the ones written since it last looked and shows a report made of the diagnostic report (as
`--diagnose` writes it) followed by each crash log in full. Release builds can send it: `CRASH_REPORT_URL` (https,
release builds only, set together with `UPDATE_FEED_URL`) becomes `JunctionCrashReportURL` in Info.plist, and
**Send Report** POSTs the report as `text/plain` to it. Builds without it offer **Copy Report** instead. Crashes
before the user opted in, and ones already offered, aren't offered again. The tests read a sample crash file
(`Tests/JunctionCoreTests/Fixtures`), check the report's contents and the offer with and without an address.

`omso-build.json` describes the build for omso Builder: `build.sh`, `test.sh`, then `Junction --self-test`;
**Build & Install** copies `Junction.app` to `/Applications/omso`. Installing the driver stays a separate,
password-protected step in the app.

The icon is drawn by `icon/make_icon.swift` as an Icon Composer document, a near-black tile in light and dark mode
alike (`icon/AppIcon.icon`); `icon/make-icns.sh` rebuilds it and compiles it into `Resources/Assets.car` (needs Xcode 26
or later). After changing it, run `xcrun swift scripts/make-driver-icons.swift` too, for the driver's default icon.

## Updates and releases

Released copies update themselves with [Sparkle](https://sparkle-project.org) 2.10.1 (pinned in
`Package.swift`). A plain `./build.sh`, and omso Builder's builds, have no update feed: they never check for
updates and show no update menu items.

A release build gets its feed and key from the environment; the release tool in the `software-site` repository
sets them:

| Variable | What it does |
| --- | --- |
| `UPDATE_FEED_URL` | the update feed, `<site>/updates/junction/appcast.xml` |
| `UPDATE_PUBLIC_KEY` | the EdDSA public key; an update signed with any other key is refused |
| `SIGN_IDENTITY` | codesign identity: a Developer ID for releases (default: ad-hoc) |
| `CRASH_REPORT_URL` | optional: where **Send Report** posts crash reports (https; without it the app offers Copy Report) |

Such a build has **Check for Updates…** and **Check for Updates Automatically** in the app menu, and **Check for Updates…** in the menu bar menu. Sparkle
asks on the second launch whether to check automatically, and sends nothing before that. A check downloads the
feed from the site; the request names the app and its version, and system profiling stays off, so nothing about
the Mac is sent (the server sees the IP address, as with any web request).

To release: bump `VERSION` and push it, then push an annotated tag whose message is the release notes, one note per
line:

```sh
git tag -a v1.2.3 -m "First note" -m "Second note" && git push origin v1.2.3
```

The Release workflow (`.github/workflows/release.yml`) runs `scripts/release-ci.sh` on a GitHub Mac: it builds with
the update feed, runs the tests and the self-test, signs and notarizes the app when the Apple secrets are set, signs
the update when `SPARKLE_PRIVATE_KEY` is set, and publishes a GitHub release with the zip and `update.json` (a
pre-release until it's notarized). kitedrake.com then lists it for download and, once it's signed and notarized, in
the update feed. A push to `main` that changes the workflow or the script does a dry run without publishing.
`scripts/release-ci.sh` is the same file in every Kitedrake app repository: change all copies together. `sh
scripts/test-update.sh junction` in the site repository tests a real update end to end with a throwaway key,
including refusing an update signed with another key. Sparkle's XPC services are left out of the app because
Junction isn't sandboxed.

An app update replaces Junction.app only. The driver inside it is offered separately, as above, and only when
`Driver/VERSION` went up. A Developer ID build with the hardened runtime hasn't been tried yet: check microphone and
system-audio permissions and **Install Driver…** with the first one.

## Known limits

- Routing real audio has been run on a real Mac: apps, system audio and microphones into a virtual device, through
  taps and aggregate devices, with the permission prompts.
- Sources at the sink's rate are kept in step by Core Audio's drift compensation. Sample-rate conversion has only
  been tested with simulated clocks (tones, 0.1 % drift, underruns and overruns), not yet with real devices. It
  converts device sources and outputs only: app and system audio taps follow the sink's rate as before. A converted
  device adds under 1 ms of filter delay plus about one buffer of each device, and a device whose buffer is larger
  than 4096 frames (or whose sink's is) can't be converted. With conversion off, devices at different rates are
  flagged on the node; set them to the same rate.
- Web audio (Safari's, and web views in other apps) plays from the web engine's helper processes, which live in
  WebKit.framework, outside any app. Junction gives each helper to the app macOS holds responsible for it, through an
  undocumented call (`responsibility_get_pid_responsible_for_pid`, looked up at run time), so the Safari item carries
  Safari's pages and Mail's web content goes with Mail. Helpers of apps Junction doesn't offer (macOS's own) and
  other users' stay grouped as "Safari & Web Views"; so would every helper if a macOS update removes the call. Items
  match helpers by process, not bundle ID (that would take in every app's web content); a "Safari & Web Views" item
  still matches them all. Checked here with Safari open: its helpers traced back to Safari. Safari's sound through an
  App item hasn't been listened to yet.
- Cross-fading a rebuilt sink (when cables are added or removed) hasn't been tried with real audio yet.
- Calibration has been heard through real devices; the other effects haven't yet, and Apple's units are rendered
  only in tests. Effects on the
  virtual device process what Junction mixes into it, not what apps play into it directly. A chain needs IO buffers
  of at most 4096 frames (longer ones pass the audio through unprocessed). While a rebuilt sink cross-fades with the
  one it replaces, an Audio Unit both reach renders for one of them at a time; the other passes that buffer through.
  Pan is a balance between pairs of channels and does nothing on a mono source.
- Third-party plugins have been tried on a real Mac after an interface's outputs, where every one failed to
  start (-10868: they took only stereo, and Junction gave them all of the interface's outputs). That is fixed (they
  run on the outputs the cables play into) but not yet confirmed there; since then, a stereo-only stand-in and
  Apple's units have stood in for them, only in tests, where plugin windows don't open. A plugin that takes only
  mono on a stereo pair still can't run (it isn't split into two copies), and one that takes only stereo on four
  or more played outputs renders one pair of them (the first, or the one chosen under **Runs on**): it isn't run as
  a copy per pair. Which plugins macOS hosts out of process (and how their
  views appear from there), how plugins that need a license prompt, network access or a DAW-style host behave, and
  plugins with side chains or MIDI are unverified; a plugin that takes none of the channel counts Junction tries
  shows the error and is left out. Out of process, every buffer makes
  a round trip to the plugin's process. Measured so far only with Apple's AUDelay standing in (on an Apple silicon
  Mac, from `--self-test` and the tests, which print it): macOS hosted it out of process, it took about 0.2 s to
  load, and rendering cost about 30 µs per 512-frame buffer at 48 kHz (0.3 % of the buffer's duration, round trip
  included) with no added delay. A real plugin's own processing comes on top, and the round trip hasn't been timed
  apart from it. Plugin windows open only while the plugin runs, and settings changed in a window
  just before Junction quits may be lost (they are read every 2 s). Music effects (`aumf`) and instruments aren't
  listed. Overload counts are Junction's own measurement of its rendering, not Core Audio's overload notifications.
- Measuring speakers is untried with real hardware: the private aggregate device, drift compensation, the
  sample-rate converter path, the Microphone prompt and real rooms are unverified; only the simulated device layer is
  tested. A sink added while a measurement runs isn't held. Accurate results need a measurement microphone with its
  calibration file; without the file, or with another microphone, the microphone's own response is in the result.
  EQ can't fix room nulls or reflections: deep narrow dips are left alone rather than boosted, and only level is
  corrected, not timing. A profile belongs to the device it was measured on (and the room and listening spot).
- Calibration's filters are minimum phase only (peaking, shelving and
  12 dB/octave low- and high-pass biquads): they correct level, not timing, so a room's reflections and a speaker's phase aren't straightened. A
  profile belongs to the device it was made for: on another one (or when Default Output moves) it still runs, with a
  warning. A preset's filters at or above the output's Nyquist frequency are left out, and only the first 32 per
  channel run. An EQ preset export holds one channel's filters and the preamp (delays and levels aren't part of the
  format). Low and high cuts have no gain for **Amount** to scale: they run whole at any Amount above 0 %. Cuts are
  12 dB/octave only, yours included; presets with other filter types (steeper cuts, band-passes) aren't read.
- Headphone presets: most aim at a researched target curve (what listeners have been found to prefer from
  headphones) rather than flat, so they may sound warmer or brighter than neutral; and a preset is one curve for both
  ears, so differences between your two ears, or between your pair and the one measured, aren't corrected.
- The headphone library updates only when asked: Junction never checks for a newer database by itself. The tests use
  a fake transport; downloading from the real mirror was tried by hand once (26 Nov 2026: into an empty folder and over
  a copy, and cancelled), but slow or interrupted connections and proxies are unverified. Update Library shows that it
  is busy, not how far it has got.
- MIDI control has been used with a real controller. Bluetooth and network sessions, and controllers coming and
  going while Junction runs, are unverified; message handling, learn, pick-up, saving and the helper's side are
  tested with recorded MIDI bytes. Only MIDI 1.0 messages are read (a MIDI 2.0 controller works in its
  MIDI 1.0 mode), any connected controller sending a mapped message drives it, and a mapping can't be limited to one
  controller.
- The headphone monitor hasn't been heard through real devices yet: it is a sink of its own, so its sources join a
  second aggregate device (and taps are made twice), which hasn't been tried with real hardware. It hears sources
  before their effects (an effect runs in one place), and a monitor on the same device as an output on the canvas
  plays alongside it. Solo/listen plays only the listened ports; it doesn't silence the other strips in the device's
  mix, and scenes don't include monitors.
- Routing keeps running from the menu bar when the window is closed. It stops when Junction quits, unless it runs in
  Junction Helper with **Keep routing after quitting Junction** on.
- Junction Helper hasn't been tried on a real Mac yet: registering it with `SMAppService`, launchd starting it at
  login and on demand, the code-signature checks between app and helper with a Developer ID, the permission prompts
  naming it, and routing real audio from it are all unverified. Only its XPC protocol (in one process), the fallback
  to routing inside the app, and the bundle's layout and signature are tested. No build uses it by default, release
  builds included; build with `ROUTING_HELPER=1` to use it. Starting without the window at login relies on macOS
  marking the launch as a login item, also unverified.
- Junction Driver Installer hasn't been tried on a real Mac yet: registering it with `SMAppService.daemon`, the user
  approving it, launchd starting it as root, the code-signature checks on both sides of its XPC connection with a
  Developer ID, and installing, updating and removing the driver through it are all unverified. Its decisions, its
  XPC exchange (in one process, with stand-in actions) and its file steps (in a temporary folder) are tested, and
  the bundle's layout and signature are checked. No build uses it by default, release builds included; build with
  `DRIVER_DAEMON=1` to use it. **Uninstall Junction…** hasn't been run end to end either.
- Crash reports cover Junction and Junction Helper; the driver installer runs as root, so its crash logs land where
  the app can't read them. Sending to a real `CRASH_REPORT_URL` hasn't been tried, and a report is offered only once
  the main window is open (a launch at login shows it when the window is opened).
- A one-sided or hidden device keeps working inside Junction through a hidden companion device (`<uid>.routing`)
  that the driver publishes only for Junction. Whether every app honours the hidden flag and the channel names
  hasn't been checked on a real Mac yet.
- Virtual devices can't feed each other; to use the same source in two devices, add it to both canvases.
- Several apps on one device at once (driver 0.3.3: stamped ring frames, writes mixed, reads non-destructive) is
  tested only in the driver harness, with stand-in IO cycles of different sizes and two threads writing at once, not
  yet with real apps. An IO cycle that can't take the device's lock within 0.2 ms (a configuration change holds it)
  passes silence for that cycle. An app not hearing itself (driver 0.3.4) is likewise tested only in the harness,
  not yet with a real DAW; it relies on Core Audio giving each app's output its own `ProcessOutput` and `WriteMix`
  calls with that app's client ID, and an app that plays and records through two separate connections still hears
  itself. Loops through another app that go through Junction (an App item for a DAW wired into the device it records
  from) can't be seen by Junction; the guide explains them.
- Channels 1-2 labelled left and right on devices with more than 2 channels (driver 0.3.4) should keep System Audio
  at full level from such a device; the harness checks the labels, but the level hasn't been measured on a real Mac.
- System Audio leaving out apps on its own device relies on each process's device list. On a real Mac only a test
  playback was checked (it listed its output device, and starting and stopping announced the change); a DAW, voice
  chat apps and alert sounds (which no longer get a heard-twice warning) haven't been tried. An app playing into an
  aggregate device that contains the Junction device isn't recognised.
- Per-app capture through a virtual device works end to end only with the driver installed and Junction Driver
  Installer installed and allowed (builds made with `DRIVER_DAEMON=1`): the daemon is the only way the region reaches
  Junction, and an ad-hoc signed daemon accepts nobody. It hasn't been tried on a real Mac yet: the driver reaching
  the daemon from coreaudiod's sandbox, the daemon recognising coreaudiod's processes (identifiers
  `com.apple.audio.coreaudiod` and `com.apple.audio.Core-Audio-Driver-Service`, user `_coreaudiod`), the HAL calling
  `ProcessOutput` for every client and the audio itself are unverified. While it holds a region the daemon stays
  running. At most 32 clients and 8 channels per client are captured. A client takes one of the 32 slots when it
  first starts IO on a device, not when it opens it (macOS's services open the default output without playing), and
  keeps it until it closes the device; when every slot is taken, the client that stopped longest ago gives its slot
  up. A client that records from a device also takes a slot. The device's own volume isn't applied to it.
  Junction Helper notices apps starting or stopping on a device within 3 s (the app at once).
- A virtual device's sample rate can also be set by other apps (Audio MIDI Setup, a DAW), and macOS puts back the rate
  it remembers for a device when it appears. Junction insists on its own rate for a few seconds after you create, turn
  on or change a device, and otherwise adopts the outside change rather than fighting it.
