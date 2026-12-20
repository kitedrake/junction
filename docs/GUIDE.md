# Junction user guide

Junction makes **virtual audio devices** on your Mac and lets you decide what goes into them. Every app sees a
virtual device as a microphone and as a speaker, so a streaming, recording or call app can pick it up like any other
device. You fill it with whatever you choose: the sound of your Mac, single apps, microphones and audio interfaces.

The most common use: **stream your desktop audio without your voice chat**, so viewers hear your music, games and
videos, and the people you're talking to on Discord don't hear themselves on stream.

**Contents**

1. [Install Junction](#1-install-junction)
2. [Install the audio driver](#2-install-the-audio-driver)
3. [The window at a glance](#3-the-window-at-a-glance)
4. [Make a virtual device](#4-make-a-virtual-device)
5. [Feed it and listen to it](#5-feed-it-and-listen-to-it)
6. [Change the wiring](#6-change-the-wiring)
7. [Levels and muting](#7-levels-and-muting)
8. [Calibrate headphones and speakers](#8-calibrate-headphones-and-speakers)
9. [Leave apps out](#9-leave-apps-out)
10. [Stream without your voice chat (OBS and Discord)](#10-stream-without-your-voice-chat-obs-and-discord)
11. [Podcast, DAW and call templates](#11-podcast-daw-and-call-templates)
12. [Scenes](#12-scenes)
13. [MIDI controllers](#13-midi-controllers)
14. [Turning routing on and off](#14-turning-routing-on-and-off)
15. [Permissions](#15-permissions)
16. [No feedback loops](#16-no-feedback-loops)
17. [Updating or removing the driver](#17-updating-or-removing-the-driver)
18. [Troubleshooting](#18-troubleshooting)
19. [Shortcuts](#19-shortcuts)

## 1. Install Junction

Junction needs **macOS 26** or newer and runs on both Apple silicon and Intel Macs.

Download the newest preview from the [Releases page](https://github.com/kitedrake/junction/releases) (the
`Junction-<version>.zip` file under **Assets**), unzip it and move Junction to your Applications folder. The preview
isn't signed or notarized by Apple yet, so macOS warns about it the first time you open it:

1. Open Junction. When macOS says it can't verify the app, click **Done**.
2. Open **System Settings › Privacy & Security**, scroll down to **Security** and click **Open Anyway** next to the
   message about Junction. The button shows for about an hour after you tried to open the app.
3. Confirm with **Open Anyway** and your password or Touch ID when macOS asks. From then on, Junction opens normally.

On current macOS, right-clicking the app and choosing **Open** no longer skips this warning. If you prefer Terminal:
`xattr -dr com.apple.quarantine /Applications/Junction.app`

Or build it yourself from this repository with **Xcode 26** installed:

1. Download or clone the repository.
2. In Terminal, inside the repository folder, run `./build.sh`.
3. Open `build/Junction.app` (you can move it to your Applications folder first).

## 2. Install the audio driver

Virtual devices come from a small audio driver that Junction installs into macOS. The first time you open Junction,
the sidebar and the canvas offer **Install Driver…**.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/no-driver-light.png">
  <img src="screenshots/no-driver-dark.png" alt="Junction before the driver is installed: an Install Driver button in the sidebar and above the canvas">
</picture>

- macOS asks for your administrator password.
- All sound on the Mac stops for a moment while macOS's audio system restarts. That is normal.
- In a Junction built with its driver installer (not yet the standard Junction) you can skip the password from then
  on: macOS lists **Junction** under System Settings › General › **Login Items & Extensions** (Allow in the
  Background). Allow it there, and Junction's driver installer installs, updates and removes the driver without asking
  for your password. **Junction › Settings…** shows **Driver installs: Without a password** once it's allowed, or
  **Waiting for your approval** with an **Open Login Items** button. It only ever installs the driver inside your copy
  of Junction, and only when that driver is signed like Junction itself.
- After that, your virtual devices exist for every app, even when Junction isn't running (they're silent until
  Junction routes something into them or an app plays into them).

## 3. The window at a glance

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/canvas-light.png">
  <img src="screenshots/canvas-dark.png" alt="The Junction window: sidebar, the Stream Mix canvas, and the inspector">
</picture>

- **Sidebar** (left): your **virtual devices**, each with an on/off switch, and your **scenes** (section 12). Below
  them, everything you can add: **Sources** (System Audio, your input devices), **Apps** that have played sound,
  **Outputs** (speakers, headphones, interfaces) and **Calibrations** (section 8). To close a section, hover over its
  title and click the arrow next to it; click it again to open it. Junction remembers which sections are closed.
- **Canvas** (middle): every virtual device has its own canvas. Click a device in the sidebar to see it. Sources sit
  on the left and feed the device; outputs sit on the right and let you hear it. An audio interface with inputs and
  outputs appears as two items, its inputs on the left and its outputs on the right.
- **Inspector** (right): settings and levels for whatever you select. Show or hide it with the button at the top
  right (⌥⌘I).
- **Toolbar**: **Canvas**, **Mixer** and **Calibration** switch between the canvas, the mixer (section 7) and the
  Calibration view (section 8); the power button turns all routing on or off; **+** adds things to the canvas.

## 4. Make a virtual device

Click **New Virtual Device** (in the sidebar, in the **+** menu, or press ⌘N). It gets its own, empty canvas:

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/new-device-light.png">
  <img src="screenshots/new-device-dark.png" alt="A new virtual device alone on its canvas, with a hint to add sources and outputs">
</picture>

Click the device on the canvas to see its settings in the inspector:

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/device-light.png">
  <img src="screenshots/device-dark.png" alt="The inspector showing a virtual device's name, channels and sample rate">
</picture>

Each setting is a line with its name on the left and its choice on the right; the ⓘ beside a name explains it.

- **On**: when off, the device is taken off the Mac: apps can't use it and its canvas doesn't route, but its
  settings and canvas are kept. The sidebar switch does the same.
- **Name** (the title at the top): what apps call it. Click it to rename the device, type, and press Return, or
  right-click the device in the sidebar and choose **Rename…**. Pick something you'll recognise in OBS or Discord,
  like "Stream Mix".
- **Channels**: 2 is stereo. Use more to keep things apart, for example 4 channels with your mic on 1–2 and a call
  on 3–4.
- **Sample rate**: 48 kHz suits streaming and video. Devices running at another rate are converted (see
  "Sample rates" in section 7), so you don't have to match them.

In other apps the device appears under its name, both as a microphone (what Junction sends into it) and as a
speaker. Anything an app plays into it comes back out of it too. It can also take the Mac's alert and interface
sounds: pick it under **Play sound effects through** in System Settings › Sound (or leave that on **Selected sound
output device** while the Mac plays through it). Those sounds then come out of it with everything else, so a stream or
recording made from it includes them. Below those settings:

- **Apps see it as**: **Input and output** (the default), **Input only** (apps list it as a microphone only, for a
  recording or call app), **Output only** (apps list it as a speaker only, for an app you want to capture) or
  **Hidden** (apps don't list it at all; Junction still routes it, handy for a device you only use between Junction
  canvases or for monitoring). Inside Junction its canvas works the same either way. Apps that had picked it keep it
  after a change; macOS may take a moment to update their lists.
- **Icon**: the picture for it in Junction (the sidebar, its node on the canvas and the mixer) and in apps that show
  device pictures, such as Audio MIDI Setup.
- **Volume**: one slider and **Mute** per side apps see: what is played into it and what is recorded from it. These
  are the same controls Sound settings and the keyboard volume keys change (when the device is the Mac's output), so
  a change made there shows up here too.
- **Channel names**: name the channels (for example "Voice" and "Chat L"). The names show on the canvas and in apps
  that list channels, such as Audio MIDI Setup and DAWs.

The sidebar shows "input only", "output only" or "hidden" under a device's name. Right-clicking a device there turns
it on or off, renames it (type the new name and press Return; Escape keeps the old one) and offers the same **Apps See
It As** choices.

To delete a device, right-click it in the sidebar and choose **Delete Virtual Device…**. Its canvas goes with it.

## 5. Feed it and listen to it

Add things to the canvas you're looking at in any of these ways:

- click **⊕** next to an item in the sidebar (or double-click the item);
- **drag** an item from the sidebar onto the canvas. It lands where you let go;
- use the **+** menu in the toolbar;
- **right-click** an empty spot on the canvas. The new item lands where you clicked.

A new item is **connected to the device straight away**: sources into it, outputs out of it.

Drop an item **on a cable** to put it on that cable's channels: a source dropped on the cables into the device feeds
the same device channels, and an output dropped on the cables out of the device plays the same channels. Dragging an
item that has no cables yet onto a cable does the same. When the rules don't allow it (an output dropped on a cable
into the device, or a connection that would feed the device back into itself), the item is connected the usual way
and the bottom of the canvas says why. Dragging the canvas's own device from the sidebar moves it to where you let
go; other virtual devices can't be dropped there, because devices never feed each other.

| Source | What it carries |
| --- | --- |
| System Audio | Everything apps play, except the apps you leave out (and Junction itself) |
| An app | That one app's sound, including its helper processes (for Safari, the web pages it plays) |
| Safari & Web Views | Web content macOS can't tie to an app you could pick, such as web views in macOS's own apps; an item made with an earlier version also carries Safari and every app's web content |
| Default Input | The microphone chosen in System Settings › Sound, following any change you make there |
| A microphone or interface | That device's input channels |
| *App* through *device* | What one app plays into one of your other virtual devices, on its own (see below) |

| Output | Why you'd add one |
| --- | --- |
| Default Output | Hear the device on whatever System Settings › Sound plays through |
| Headphones, speakers, an interface | Hear the device on that particular device |

An audio interface or sound card with both inputs and outputs is listed twice in the sidebar: under **Sources** for
its inputs and under **Outputs** for its outputs. On the canvas each is an item of its own, the inputs on the left and
the outputs on the right, so your microphones can feed the device and the device can play on the same interface
without cables crossing it. Each side has its own level and mute, and its own effects (in an Effects item, see
section 7); calibrations (section 8) go before the outputs.

Setups from earlier versions of Junction had one item for both sides; they are converted when Junction opens them.
An interface wired only one way becomes that side. One wired both ways becomes two items: its inputs where it was,
and its outputs on the other side of the device, below what is there. Both keep the level, mute and effects the one
item had (they used to work on both sides; remove any you don't want on one side), except **Calibration**, which
goes to the outputs only (section 8 says how older setups' Calibration is converted). MIDI controls of its mute and
effects work on both.

### Two ways to bring in your Mac's sound

There are two ways to get what your Mac plays into a virtual device. Choose one for each device.

**A. Make the device the Mac's output.** In System Settings › Sound, pick the device under **Output** (and, for
alert sounds, under **Play sound effects through**). Every app then plays straight into it. Add your headphones or
speakers to its canvas to hear it.

```
apps and alerts ──▶ Mac Mix ──▶ calibration, effects ──▶ speakers
```

**B. Capture apps with System Audio or app items.** Leave Sound settings on your speakers or headphones and add
**System Audio** (or single apps) to the device's canvas. Apps keep playing where they did, and Junction sends a
copy of their sound into the device. This is what **Stream Without Chat…** sets up (section 10).

```
apps ──▶ speakers  (as before)
  └───▶ System Audio, without Discord ──▶ effects ──▶ Stream Mix ──▶ OBS
```

| | A. The device is the Mac's output | B. System Audio or app items |
| --- | --- | --- |
| Good for | Running everything you hear through Junction: calibration, effects, the outputs you choose | Streaming and recording: leaving apps out, mixing apps with microphones, effects on one app |
| Leave some apps out | No, everything goes in | Yes |
| Volume keys change | The device | Your speakers |
| Permissions (section 15) | Microphone | Microphone and System Audio Recording |
| When routing stops | Silence until you pick your speakers again in Sound settings | Apps play on your speakers as usual |

**Don't use both on one device.** When a device is the Mac's output, apps already play into it, so System Audio on
its canvas leaves them out (it would bring them in a second time) and adds only apps you set to play through another
device. The System Audio item says so.

With B, if you also listen to the device on the speakers apps already play on, you hear everything twice there as
well: the apps themselves, then the device. Turn on **Only through Junction** on System Audio (section 9) so the apps
are heard only through the device.

### An app through another virtual device

When an app plays **into one of Junction's virtual devices** (you picked that device as the app's output, for
example a "DJ Deck" speaker for your music player), the sidebar's **Apps** section and the **+** menu also offer
**"Music through DJ Deck"**: only that app's sound, as it plays it into that device, before the device mixes it with
everything else. Add it to another device's canvas like any source. It is offered on every canvas except that
device's own, from when the app first plays into the device until it quits or picks another output; then the node
says "Not playing into DJ Deck" and its cables turn dashed until it plays again. macOS's own services (Control
Center, the login window and the like) aren't offered.

This needs the Junction driver and **Junction Driver Installer** (allowed in System Settings › General › Login Items &
Extensions; see section 17): the driver keeps each app's sound in a buffer of its own and the installer hands it to
Junction only. The installer only works in a Junction signed with a developer account and built with it turned on.
Other builds (the standard Junction, for now) don't offer these items; one added before stays on its canvas, silent,
and the device says why.

You don't need an output for a device that another app records (like OBS): add one only when you want to listen
to it yourself. If apps already play on those headphones, you may hear some sounds twice.

Several devices can use the same source: add it to each canvas. Here a second device, "Recording", keeps the mic on
channels 1–2 and Discord on 3–4, so a recording app gets them as separate tracks:

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/second-canvas-light.png">
  <img src="screenshots/second-canvas-dark.png" alt="The Recording canvas: the microphone through its Voice Effects item on channels 1 and 2, Discord on channels 3 and 4">
</picture>

## 6. Change the wiring

Each cable joins a channel on the right of one item to a channel on the left of another.

- **Add a cable**: drag from a channel dot on the right side of a node to a channel dot on the left side of another.
- **Connect all channels at once**: drag the small bar beside a node's title onto the other node.
- **Move a cable**: grab it where it plugs in (the dot on the left side of the node it goes into) and drop it on
  another channel.
- **Remove a cable**: grab it the same way and let go on empty canvas. The cable turns red while it's over empty
  space. You can also click a cable and press Delete, or select several cables (below) and delete them together.
- **Unplug an item from another**: right-click it and choose **Disconnect From** › the other item, or **Everything**
  for all its cables.
- **Remove an item** from the canvas: right-click it › **Remove from Canvas**, or select it and press Delete.

Every cable goes into the canvas's device or out of it. Junction refuses anything else and tells you why at the
bottom of the canvas.

### Wiring in the inspector

A selected item's inspector lists its **Connections**: one row for each item it's wired to, however many cables run
between them. A row names the other item (← for one that plays into it, → for one it plays into) and sums up the
wiring: **1–8 → 1–8** for eight channels side by side, **1 → L R** for a mono channel into both sides, **L R → 1** for
both sides into one, or how many cables there are when they cross. Its fader moves all of those cables together: the
loudest goes where you put it and the others keep their distance from it, so a balance you've set stays. When the
cables' levels differ, the row shows the range ("−6.0 to 0 dB"). A cable you've turned all the way down stays down.
The **ⓧ** on the row disconnects all of them.

Click the row's name to open it:

- A **patch grid** shows which channels connect: the other item's channels (or this one's) down the side, the
  receiving item's along the top, and a dot where a cable joins them. A ring is a cable turned all the way down.
  Point at a square to see its channels and level; click it to connect or disconnect those two channels. A new cable
  plays as loud as the loudest one already in the row. If a connection isn't allowed, the reason shows under the
  grid. Items with more than 16 channels on a side are wired on the canvas instead.
- Under the grid, **each cable** has its own fader, MIDI Learn button and ⓧ. A closed row whose cables include one
  driven by MIDI shows a coloured keyboard button beside its fader; click it to open the row.

A row stays open when you select the item at its other end. Rows aren't saved: they're all closed when Junction
starts.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/connections-light.png">
  <img src="screenshots/connections-dark.png" alt="An eight-channel Stage Box selected: its inspector lists two connections, channels 1–2 into the Vocals Effects item and 3–8 into Band Mix, the second opened on a patch grid with a dot for each of its six cables and a fader for each cable under it">
</picture>

### Select, copy and tidy up

- **Select an item**: click anywhere on it, and drag anywhere on it to move it. Its channels, the bar beside its title
  and its buttons keep their own clicks.
- **Rename an item**: click the title of the selected item (or right-click it › **Rename**, or click the title at the
  top of the inspector), type the new name and press Return; Escape keeps the old one. Clearing the name brings back
  the device's or app's own name. Renaming a virtual device renames it for every app.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/node-rename-light.png">
  <img src="screenshots/node-rename-dark.png" alt="The headphones' name being edited in place on the canvas">
</picture>

- **Select several items**: hold ⌘ and drag a box over empty canvas (⇧-drag adds to the selection), or hold ⇧ or ⌘
  and click items to add or take them out of the selection. ⌘A selects everything on the canvas. Drag any selected
  item to move them all; the inspector lists them.
- **Select several cables**: ⇧- or ⌘-click cables, or drag a box that crosses cables but touches no item. Delete
  disconnects them all.
- **Copy, cut, paste and duplicate** (Edit menu, or right-click an item): copied items take the cables between them
  along, including their cables to and from the device. Paste onto the same canvas, or pick another device in the
  sidebar and paste there: the cables then plug into that device. Cables that wouldn't be allowed there (a channel
  the device doesn't have, or one that would feed a device back into itself) are left out. **Duplicate** (⌘D) copies
  and pastes in one step. The device itself is never copied; each canvas has just its own.
- **Delete** removes every selected item and its cables, or the selected cables. It acts on the canvas you last
  clicked, even after the inspector changed. The device stays: delete it from the sidebar.
- **Tidy Up** (Edit menu, ⌃⌘T, or right-click the canvas) lines the canvas up in the order the sound flows: sources
  on the left, then the Effects items before the device, the device, the calibrations and Effects items after it, and
  the outputs on the right, none on top of another.
- **Undo and redo** (⌘Z, ⇧⌘Z) take back any change to canvases and virtual devices: adding, moving, wiring, levels,
  device settings, even deleting a device. The Edit menu names the step. Turning routing on or off isn't undone.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/multi-select-light.png">
  <img src="screenshots/multi-select-dark.png" alt="Three sources selected together, and the inspector listing them">
</picture>

### Zoom and move around

- **Zoom** with a pinch on the trackpad, ⌘-scroll, or **View › Zoom In / Zoom Out** (⌘+ and ⌘−). Pinching and
  ⌘-scrolling zoom about the pointer; the menu zooms about the middle of the canvas. **Actual Size** (⌘0) goes back
  to 100 %, and **Zoom to Fit** (⌥⌘0) shows every item. Names and labels stay sharp at every zoom; while you pinch or
  ⌘-scroll they soften a little and sharpen again as soon as you stop.
- **Move around** by scrolling, or by dragging empty canvas. To draw a selection box instead, hold ⌘ (or ⇧ to add to
  the selection) while you drag. The canvas has no edge: you can drag items anywhere, in every direction, and
  scrolling only stops before your items would leave the view entirely.
- The **minimap** in the bottom right corner shows the whole canvas and frames the part you're looking at. Click or
  drag in it to move there; its buttons zoom out, back to actual size (the percentage), in, and to fit. **View ›
  Hide Minimap** puts it away.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/zoomed-light.png">
  <img src="screenshots/zoomed-dark.png" alt="The Stream Mix canvas zoomed to 150 %, with the minimap framing the part in view">
</picture>

### Keyboard and VoiceOver

Every item, channel, cable and meter on the canvas has a VoiceOver label: an item says what it is, how many channels
and cables it has and whether it is muted or running; a channel says what it is connected to; a cable says where it
runs and its level; a meter reads its level in dB.

To **connect from the keyboard**: select an item and press → (or Return) to reach its first output, or ← for its
first input. ↑ and ↓ move through the channels, ← and → switch sides. Press **Return** on a channel to list every
channel it may connect to, pick one with ↑ and ↓, and press **Return** again to connect. Escape closes the list, or
takes you from the channels back to the canvas. With VoiceOver, the channel's action (VO-Space) opens the same list.

## 7. Levels and muting

Select an item or a cable to see its level in the inspector:

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/cable-light.png">
  <img src="screenshots/cable-dark.png" alt="A selected cable and its level fader in the inspector">
</picture>

- **Level** on an item changes everything it sends (for a source) or receives (for an output).
- **Level** on a cable changes just that cable, so you can turn the mic down in one device only.
- **Level** on a connection row (in an item's inspector) moves every cable between the two items together, keeping
  their balance (see "Wiring in the inspector" in section 6).
- **Reset** a fader to 0 dB: Option-click or Command-click it (double-click works too).
- **Mute**: the speaker icon on a node, or **Mute** in the inspector.

What the canvas shows:

- The bars inside each node are **level meters**.
- Cables **glow** with the sound they carry.
- **Dashed** cables carry nothing right now: routing is off, the device is turned off, a device is unplugged, or
  the cable would cause a loop.
- A **green dot** on a node means it's running. A **yellow triangle** means there's a problem: hover over it, or select
  the node to read it in the inspector. If something fails to start, Junction tries again by itself, and the node
  says why and when.

### Effects

Effects live in **Effects** items on the canvas. Each one holds a chain of effects, with its own level and mute (MIDI
can work both), on as many channels as you give it, 1 to 64: each channel comes out where it went in. Put one where
the sound should be processed:

- **Between sources and the virtual device**, it processes what is wired into it before the mix. Wire one source into
  it for that source alone (a high-pass filter and a noise gate on a microphone), or several for a sub-mix that shares
  one chain, one fader and one mute (a limiter on system audio and music together).
- **Between the virtual device and an output**, it processes part of what that output plays. On an interface with
  speakers on outputs 1–2 and headphones on 3–4, an Effects item on outputs 1–2 alone can mute the speakers from a
  MIDI pad while the headphones keep playing, and another can run a compressor on the headphones only.

Effects items and calibrations (section 8) chain in any order, as long as they stay on one side of the device; one
after the device plays into one output.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/effects-light.png">
  <img src="screenshots/effects-dark.png" alt="The Mic Effects item selected, with a high-pass filter and a noise gate in the inspector">
</picture>

To add effects:

- Drag **Effects** from the sidebar onto a cable: it goes into that cable's path, on as many channels as there are
  cables between those two items. Dropped on empty canvas, it waits to be wired. With an item selected, the sidebar's
  **+** puts one on that item.
- Then select the Effects item and click **Add Effect** in its inspector (or right-click it on the canvas).

Effects live only in Effects items: sources, the device and outputs have no effects of their own, in the inspector or
in the mixer.

Removing an Effects item wires what went into it straight to where it played, at the same levels.

The effects to choose from:

- **Built in**: **Gain** (a level), **Pan** (moves a stereo source left or right), **Mono** (both sides get the same
  sound) and **Noise Gate** (silences everything below its threshold, such as a quiet hum or keyboard noise between
  words).
- **Audio Units** from macOS: **High-Pass Filter** (removes rumble below its cutoff), **Equalizer** (low, mid and high
  bands), **Compressor** (evens out loud and quiet parts) and **Limiter** (stops peaks going over the top).

Effects run from top to bottom. Each one has a switch to turn it off for a moment (bypass), arrows to move it up or
down, and a remove button; double-click a slider to put it back to its default. The meters under the list show the
levels after the effects (the meters on the canvas do too). Some effects, such as the limiter, look ahead and add a
little delay: the box says how much, and the delay under **Delay** includes it. Effects are saved with the setup and
with scenes, and they keep working when Junction routes in the background.

Calibration isn't an effect: it is an item of its own on the canvas, with its own view (section 8).

On the canvas, an Effects item lists its effects under its channels, in order: a green dot when an effect is on, struck
through when it's bypassed. Click one to bypass it or turn it back on. When they don't all fit, the names get shorter,
then the last ones show as **+2** (or the item says **4 effects**): click that to select the item and see them all in
the inspector.

Setups from Junction 0.1.4 and earlier kept effects on the items themselves. Junction moves them into Effects items
when it opens such a setup, in the setup and in every scene, with the same settings, MIDI mappings and plugin
channels, in the same order: a source's after it, the device's in front of it, an output's in front of it after any
calibration. One thing changes: a source's own level now comes before its effects, and the device's or an output's
after them, which only matters for effects that react to how loud the sound is (gate, compressor, limiter, some
plugins). Older versions of Junction can't open the setup once it is converted.

Under each effect the box shows what it costs while it runs: how much of the Mac's processor it uses ("CPU 1.2 %"),
the delay it adds, and "own process" for a plugin macOS runs on its own.

### Audio Unit plugins

Any effect Audio Unit installed on your Mac (from another maker, or one of Apple's not listed above) can join a chain.
Choose **Add Effect › Audio Unit…**: the list shows every installed effect by maker. Type in the search field to
narrow it down by name or maker, then pick one and click **Add** (or double-click it).

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/plugin-picker-light.png">
  <img src="screenshots/plugin-picker-dark.png" alt="The Add an Audio Unit window listing installed effects by maker, with a search field" width="72%">
</picture>

- **Open Window** shows the plugin's own controls (or a slider for each setting when it has no window of its own).
  The window belongs to whatever routes: Junction itself, or **Junction Helper** when routing runs in the background,
  so it can appear in front of Junction as another app. It opens while the plugin runs (routing on, its item
  connected). Whatever you change there is saved with your setup.
- Where macOS allows it, a plugin runs in a **process of its own**: if it crashes, the sound passes through it
  unprocessed instead of stopping Junction.
- Most plugins take only **mono or stereo**. On an interface's outputs, a plugin that can't take all of them runs on
  the outputs your cables play into (outputs 3–4 for headphones there, say); a mono source goes through a stereo
  plugin on both sides. If there are more channels than the plugin takes, it processes the first two, its box says
  which pass through unprocessed, and **Runs on** lets you choose the pair (or, for a mono plugin, the channel) it
  processes instead. **Automatic** goes back to the first.
- A plugin that keeps **holding up the audio** (it takes more than half of the time each buffer lasts, three times
  within ten seconds) is flagged in its box with **Bypass** and **Keep Running**. Bypass it if you hear dropouts.
  The virtual device's or output's **Delay** box counts **overloads**: buffers its routing didn't finish in time.
- If a plugin is **missing** (removed, or the setup came from another Mac), its box says so, the sound passes through
  it, and its settings stay in the setup, so it works as before once it is installed again.
- The **Routing Log** (⌥⌘L) shows what Junction does with plugins: how many effects macOS listed each time the list
  opened (and which are new or gone), each plugin loaded (in its own process or inside Junction, how long it took,
  for which device or output), its window opened, plugins closed when no longer used, and why one couldn't start,
  with its codes for checking it with `auval -v`.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/missing-plugin-light.png">
  <img src="screenshots/missing-plugin-dark.png" alt="The microphone's Voice Effects item, whose Vocal Rider plugin isn't installed: the inspector says the sound passes through and its settings are kept">
</picture>

### Delay and buffer size

A selected cable shows roughly how long sound takes to travel through it. Select the virtual device or an output to
change its **Buffer size** under **Delay** (the ⓘ beside the title sums this up). Smaller buffers mean less delay but
more work for the Mac. If you hear crackles, choose a bigger buffer. **Automatic** leaves the choice to macOS.

### Sample rates

Device nodes show the rate they run at, for example "Scarlett 2i2 USB · 48 kHz". When a device runs at another rate
than the virtual device it feeds or plays, Junction converts between the two and the node says so on a line of its own: a
source shows "44.1 kHz, converted to 48 kHz", an output "44.1 kHz, converted from 48 kHz". Conversion keeps the
pitch right and follows the small differences between two devices' clocks. It adds a little delay (under 1 ms for
the filter, plus about one buffer of each device), which the delay shown in the inspector includes.

Select the virtual device or an output to change **Conversion** under **Sample rate**. **Automatic** (the usual
choice) converts any device at another rate. **Off** combines them as they are, as Junction did before conversion
existed: the node then shows a yellow triangle, and you should set both to the same rate.

To change the rate a microphone, interface or speaker runs at, select its node and choose **Device rate** under
**Sample rate**. The menu lists the rates the device supports. This is the same setting as in Audio MIDI Setup: it
changes for every app that uses the device, and macOS keeps it. A device that doesn't switch (an app such as a DAW may
hold it at its own rate) is reported; change the rate in that app instead. A virtual device's rate is set on the
virtual device itself.

### The mixer

Click **Mixer** in the toolbar (or choose **View › Show Mixer**, ⌘2) to see the device's canvas as a mixing desk.
**Canvas** (⌘1) goes back. Each source has a strip on the left, then the virtual device, then each output. Effects
items and calibrations aren't in the mixer: edit them on the canvas (calibrations also in the Calibration view).

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/mixer-light.png">
  <img src="screenshots/mixer-dark.png" alt="The Stream Mix mixer: strips for System Audio, Music through DJ Deck, the microphone, the device and the headphones, with the microphone soloed on the monitor">
</picture>

- The **fader** is the item's level, and **M** its mute: the same ones as in the inspector. Double-click,
  Option-click or Command-click a fader for 0 dB.
- **Pan** is the knob above the fader, with the pan inside it (C, L 30, R 100). Drag up or right to pan right, down
  or left to pan left; double-click, Option-click or Command-click it to center. It appears where the item's cables
  reach both a left and a right channel: a source into the device's channels 1 and 2, straight or through Effects
  nodes, and an output's channels 1 and 2. It turns down the cables on one side, so you'll see their levels change
  on the canvas too. A source going into an Effects node it shares with others pans with its own cables into that
  node; a mono source through its own mono Effects node pans with that node's cables to the device.
- The **meters** show what the item sends (sources, the device) or receives (outputs).

Everything you change in the mixer changes the canvas, and the other way round, with the same undo.

### Headphone monitor and solo

The **Monitor** strip on the right is a separate mix for your headphones. Choose where it plays from the menu at the
bottom of its strip (headphones, speakers, or Default Output; never one of Junction's own devices). It plays the
device's sources as they are wired into it, at **levels of its own**: the headphone button and slider at the bottom of
each source strip. Those levels apply before the source's fader and mute, so you can turn your microphone down or mute
it in the stream and still hear it, or leave the music out of your headphones while the stream keeps it. The monitor
has its own fader, mute and meters. It hears sources before their effects, and before the levels and mutes of Effects
items and calibrations.

**S** (solo) on any strip sends just that item to the monitor instead of its mix: a source, the device's own sound
(what apps recording it hear), or what an output receives. You can also right-click any channel on the canvas and
choose **Listen on Monitor** to hear that one channel alone. Solo and listen never change the device's mix or what
your outputs play. Click **S** again, or **Stop Listening** in the Monitor strip, to go back to the monitor's mix.
Solo isn't kept when Junction restarts, and scenes don't change the monitor.

## 8. Calibrate headphones and speakers

**Calibration** makes headphones or speakers sound flat, or the way you like them. A calibration is an EQ you place
on the canvas between the virtual device and an output. It starts as an EQ of your own; you can then correct
headphones with a parametric EQ preset for your model, chosen from the headphone library that comes with Junction or
read from a file, or speakers with a measurement in your room with a measurement microphone. Then you shape the
**target**, what they should sound like, with a tilt, bass, treble and filters of your own, right on the graph.
Everything happens inside Junction: the only download is the headphone library's, and only when you ask for it.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/calibration-light.png">
  <img src="screenshots/calibration-dark.png" alt="Stream Mix playing into an audio interface through two calibrations, Speakers on its outputs 1–2 and Headphones on 3–4, the Headphones calibration selected and its inspector showing its place, On, Amount, channels and a small graph">
</picture>

### Calibrations on the canvas

A calibration sits between the virtual device and some of an output's channels: the device's cables go into it, and
it plays into those outputs. One audio interface can have speakers on outputs 1–2 with one calibration and headphones
on outputs 3–4 with another, on the same output item.

- **Calibrate…**: right-click an output on the canvas. When the virtual device plays into more than one pair of its
  channels, pick the pair: **Outputs 1–2**, **Outputs 3–4**… A new calibration goes into those cables (their levels
  stay), named after the output, and the Calibration view opens on it. It sounds the same as before until you switch
  on a band, or choose headphones or measure speakers. **Calibrate Output** in the Calibration view does the same.
- The sidebar's **Calibrations** section lists every calibration with where it plays. **New Calibration** makes one
  that isn't placed yet. Drag one onto a cable from the virtual device to an output to put it into that cable's pair
  of channels, or anywhere else on the canvas to wire it yourself. Its **+** places it on the canvas you are looking
  at: into the selected output's first pair of channels the virtual device plays into straight, or beside the outputs.
  Double-click it to open it in the Calibration view.
- **Wiring by hand**: a calibration takes cables only from the virtual device, and plays only into outputs. An output
  channel that a calibration plays into plays only that calibration: to change what it plays, connect into the
  calibration instead. Cables keep their levels: a cable into the calibration and one out of it multiply.
- A calibration's item shows a line under its channels: the dot turns it off or on, and the name (the correction's,
  or **Own EQ**) opens the Calibration view. Its context menu has **Edit in Calibration View**, **Choose
  Headphones…** and **Calibrate Speakers…**.
- Its **inspector** renames it, turns it on or off, sets **Amount** and how many channels it has (two by default), and
  shows a small graph with **Edit in Calibration View**. **Remove from Canvas** takes the item away and keeps the
  calibration; **Delete…** deletes the calibration from every canvas.
- **One calibration, several places**: the same calibration can be placed on several canvases (or copied and
  pasted): it is one EQ, so a change shows everywhere it is placed, and so do On and Amount.
- Removing a calibration's item, or deleting the calibration, wires the virtual device straight to the outputs it
  played, at the same levels: you keep hearing them, uncorrected.
- Calibration is controlled by MIDI like an effect: map its **On** switch in the inspector. Its inspector also has
  the item's **Level** and **Mute**, which MIDI can work too: mute the speakers' calibration from a pad, and the
  headphones on the same interface keep playing.

Setups from earlier versions of Junction had Calibration as an effect on an output. They are converted when Junction
opens them: each output's Calibration becomes a calibration named after the output, placed between the virtual device
and the output, in the setup and in every scene, sounding the same. A Calibration that wasn't the first on its output,
or wasn't on an output, becomes a calibration that isn't wired, so nothing is lost. A converted calibration now plays
before the output's other effects.

### The Calibration view

Click **Calibration** in the toolbar (or choose **View › Show Calibration**, ⌘3). You can also get there from a
calibration's item or chip (in the mixer), **Edit in Calibration View** in its inspector, or the sidebar.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/calibration-view-light.png">
  <img src="screenshots/calibration-view-dark.png" alt="The Calibration view on the Headphones calibration: its menu, Amount and On along the top, the correction and target menus, a large graph of the preset, the target and the correction with two filter points, and the range, filter and target controls under it">
</picture>

The menu at the top left shows the calibration and where it plays. It follows the calibration you select on the
canvas (or the first one playing into a selected output), and lists the others to pick instead (those on this canvas
first); it also has **New Calibration**, **Calibrate Output**, **Rename…** and **Delete…**.

Along the top:

- **Amount** sets how much of the correction you hear: 100 % is the whole correction, 50 % half of every boost and
  cut, 0 % none. It scales the tilt, bass and treble too; your own filters always play in full. A low or high cut has
  no boost or cut to scale: it stays whole above 0 %.
- **On** turns the calibration off and back on, to compare.
- **Correction** shows the correction's name, or **None**. Its menu chooses one (**Choose Headphones…**, **Calibrate
  Speakers…**, **Import EQ File…**), opens a speaker measurement's results again (**Adjust Measurement…**), saves the
  correction as a text file (**Export EQ File…**) or takes it off (**Remove Correction**: your own filters, tilt, bass
  and treble stay).
- **Target** shows what the calibration aims for: **Flat**, a saved target's name, or **Custom** (see below). The save
  button beside it keeps the current target.

**Your own EQ.** A new calibration has no correction: it is an EQ of your own, with five bands ready on the graph, all
switched off and flat (a low shelf at 100 Hz, bells at 250 Hz, 1 kHz and 4 kHz, a high shelf at 8 kHz). Switch one on
and drag it (see [Target and your own filters](#target-and-your-own-filters)), or add others. When you later choose
headphones, measure speakers or import an EQ file, the correction goes under your filters: they stay.

The graph shows the curves its legend names, from 20 Hz to 20 kHz:

- **your own EQ**: your **Target** (dashed) and what plays;
- **headphones**: the **Preset** as it came (faint), your **Target** (dashed) and the **Correction** that plays;
- **speakers**: what was **Measured**, the **Target**, the **Correction** (one per speaker where they differ) and the
  **Result** it should give.

Under the graph are the range (with a correction), your filters and the target's tilt, bass and treble. The bottom
line credits a preset's author, warns when the calibration now plays on another device than the correction was made
for, and counts the filters in use and the preamp (how far the level comes down to leave room for boosts). **Edit ›
Undo** takes back any change.

### Headphones

1. Choose **Choose Headphones…** to pick a preset for your model from the library (see
   [Headphone presets](#headphone-presets) below), or **Import EQ File…** to read one from a text file with a line
   such as `Preamp: -6.2 dB` and lines such as `Filter 1: ON PK Fc 105 Hz Gain 5.8 dB Q 0.70`. Peaking (PK),
   shelving (LS, HS, LSC, HSC), and 12 dB/octave high-cut (LP, LPQ) and low-cut (HP, HPQ: a cutoff and a Q, no gain)
   filters are read; a file with other filter types is refused and says which line. The preset is kept with your
   setup, so you don't need the file afterwards.
2. The view shows the preset's name and its curve. Shape the target (below) if you'd like it warmer, brighter, or
   with less of a peak that bothers you; the preset's own filters stay as they are, and **Reset** plays it exactly as
   it came.

A correction is made for one device. When the calibration plays on another one (for example into **Default Output**
after you pick other headphones in Sound settings), the view warns you; choose the preset for those headphones (or
measure those speakers) instead.

### Speakers

You need a measurement microphone (one made for measuring, ideally with its own calibration file) on a stand or
something steady, and a quiet room.

1. Put a calibration in front of the speakers (right-click their output and choose **Calibrate…**). Then choose
   **Calibrate Speakers…** in the Calibration view's **Correction** menu, or in the calibration item's context menu.
   Junction measures the outputs the calibration plays into: on an interface with speakers on outputs 3–4, it plays
   its tones on outputs 3 and 4. (When the same calibration is placed on several outputs, the sheet says which one it
   measures.)
2. **Setup**: choose the microphone and, for an interface, the input it's plugged into. Click **Load…** beside
   **Calibration file** and pick the text file that came with your microphone (frequency and dB lines); without one,
   the microphone's own response is measured too, which matters most in the deep bass and the treble. Choose the
   speakers to measure (named as the output names its channels, such as **Left and Right**) and how many listening
   positions to measure (1 to 9; 7 is a good balance). Pause music, videos and calls: anything else playing ends up in
   the measurement. Click **Continue**; the first time, macOS asks whether Junction may use the microphone.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/calibrate-setup-light.png">
  <img src="screenshots/calibrate-setup-dark.png" alt="Calibrate Speakers, Setup: the microphone, its input and calibration file, the speakers to measure, seven listening positions and a reminder to pause other audio">
</picture>

3. **Measure**: Junction first plays a soft hiss on the first speaker and checks what the microphone hears. It needs
   the sound well above the room's noise and the microphone not overloaded; if not, it says what to change (turn the
   speakers or the microphone's gain up or down, make the room quieter) and **Check Again** tries again. While it
   measures, Junction stops its own routing to these speakers and from the microphone, and starts it again afterwards.
4. Put the microphone where your head is when you listen, at ear height, and click **Measure Position 1**. Each
   speaker plays a rising tone in turn; keep quiet and still. Then move the microphone to the next spot on the
   diagram, within about 30 cm of the first and at the same height, and measure again until every position is done.
   **Redo Last** measures the last position again (if something made a noise), and **Drop** leaves out any position.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/calibrate-measuring-light.png">
  <img src="screenshots/calibrate-measuring-dark.png" alt="Calibrate Speakers, Measure: the level check passed, three of seven positions measured, and a diagram of the listening positions around the first">
</picture>

5. **Results**: click **See Results**. For each speaker the graph shows the measured average (**Show each position**
   adds every position's measurement), the target, the correction and the result it should give. Change the target's
   **Tilt** (a gentle downward tilt often sounds more natural in a room), **Bass** and **Treble**, which frequencies are
   corrected (drag the graph's edges, as in the Calibration view below; **Whole Range** corrects them all again), the
   **Most boost**, the number of **Filters**, and **Line up speakers** (delays the nearer speakers and lowers the
   louder ones so all arrive together, equally loud). Every change fits the correction again at once, from the
   measurements already made.
6. While the results show you hear the correction. Switch **Before/After** to compare: **Before** turns the correction
   off and plays at the same loudness, so neither sounds better just for being louder.
7. Click **Save**. The correction goes into the calibration, under your own filters, with its measurements; **Edit ›
   Undo** takes it back. Later, **Adjust Measurement…** in the **Correction** menu opens the results again without measuring. The
   target, range and filters can also be changed straight in the Calibration view: the correction is fitted again
   from the same measurements.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/calibrate-results-light.png">
  <img src="screenshots/calibrate-results-dark.png" alt="Calibrate Speakers, Results: the measured average, target, correction and predicted result for the left speaker, with the target, range, boost, filter and alignment controls and the Before/After switch">
</picture>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/calibration-view-speakers-light.png">
  <img src="screenshots/calibration-view-speakers-dark.png" alt="The Calibration view on measured speakers: the measurement, the target, the correction and the predicted result">
</picture>

A correction fixes how loud each frequency is, not echoes: a room's reflections, and deep narrow dips where sound
cancels itself at your listening spot, can't be fixed with EQ (Junction leaves those dips alone rather than boosting
them). A correction belongs to the speakers, room and listening spot it was measured in.

### Range

The correction works only between the graph's two **edges**, the vertical lines at its ends. Drag one to limit it:
drag the top edge to 200 Hz to fix only the room's bass and leave everything above it alone, for example. Outside the
range the sound stays exactly as it is, and the graph shades it. Edges move to round frequencies, snap to the ends of
the graph when you bring them close, and stay a little apart. The line under the graph shows the range; its ⓘ
explains it in short.

A speaker correction is fitted again from its measurements within the range (with the bottom edge at the far left,
it starts where the speakers do); a preset is fitted to its own curve within it. **Whole Range** puts it back as it
came. Fitting takes a moment ("Fitting…"). Your own filters play over the whole range, and on headphones so do the
tilt, bass and treble.

### Target and your own filters

The **target** is what the output should sound like. It starts **Flat**; change it with:

- **Tilt**, in dB per octave about 1 kHz (negative is warmer, positive brighter), and **Bass** and **Treble** shelves
  with their gain and the frequency they turn at. **Reset** takes them off; your filters stay. On headphones they
  play as extra filters on top of the preset (a preset with more than 25 filters leaves no room for them in the
  correction's 32, and the view says so); on speakers the correction is fitted again to reach them.
- **Your own filters**, up to ten, edited on the graph like an EQ. They play after the correction on every channel.
  - **Add** one: double-click the graph for a bell at that spot, or choose a **Bell**, **Low shelf**, **High shelf**,
    **Low cut** or **High cut** from **Add Filter**.
  - **Select** one: click its numbered point (it gets a ring, and its own curve shows faintly). The bar under the
    graph then shows its type, frequency, gain and **Q** (higher is narrower) to type exact values, switch it off or
    delete it. Click empty graph to deselect.
  - **Move** it: drag the point to change its frequency and gain while you listen, or use the arrow keys (← → a
    twelfth of an octave, ↑ ↓ half a dB). A cut only moves sideways: its height is its Q, which sets how much it
    peaks at the cutoff (0.5 to 2; about 0.7 doesn't peak).
  - **Make it narrower or wider**: scroll over the selected point, or ⌥-drag it up or down.
  - **Change its type, switch it off or delete it**: right-click the point. Delete removes the selected one.
  - With VoiceOver, each point reads its filter, adjusts with up and down, and has actions to make it narrower or
    wider, switch it off and delete it; the range edges adjust the same way.

Boosts bring the preamp down to make room. If the correction already uses most of its 32 filters, the ones that
don't fit don't play, and the view says so.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/calibration-view-filters-light.png">
  <img src="screenshots/calibration-view-filters-dark.png" alt="The Calibration view with a filter selected: its ring and faint curve on the graph, the range limited to 2 kHz and shaded above, and the filter's type, frequency, gain and Q under the graph">
</picture>

**Saved targets.** Click the save button beside **Target** and give the target a name: it keeps the tilt, bass,
treble and your filters, to use on any calibration (another pair of headphones, the speakers).
Saving under a name you already have replaces that target. The **Target** menu then lists it: choose it to put it on
the calibration you're looking at, or **Flat** to take everything off. **Rename** and **Delete** in the same menu tidy
the list; a calibration using a deleted target keeps sounding the same. When you change a saved target on a
calibration, the menu says **Custom** until you save it again.

**Export EQ File…** saves the correction at full amount, with the target and your filters as extra filters after it,
as a text file in the same format, to use elsewhere or keep. A speaker correction with different filters per channel
asks which channel to export.

Calibration adds no delay. It plays where it sits: an Effects item after it processes the corrected sound. A headphone preset corrects every channel of
the calibration alike; a speaker correction made per channel corrects each speaker on its own channel.

### Headphone presets

Junction comes with a library of ready-made parametric EQ presets for thousands of headphones, from an open headphone
EQ database (credited in the app). Each preset was made by someone who measured those headphones, and the library
names them.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/headphones-presets-light.png">
  <img src="screenshots/headphones-presets-dark.png" alt="Choose Headphones: the search results on the left, and on the right one model's two presets with their authors, both drawn on the graph">
</picture>

1. Choose **Choose Headphones…** in the Calibration view's **Correction** menu, or in a calibration item's context menu
   (put a calibration in front of the headphones first: right-click their output and choose **Calibrate…**).
2. Type your headphones' brand or model in the search field (case, accents and spaces don't matter: "studio40"
   finds "Studio 40"), and narrow the list with the type menu (over-ear, in-ear, earbuds…) if you like. Each result shows the
   brand, the model, its type and how many presets it has.
3. Click your headphones. Their presets are listed with their **authors** first, then what each was made from or
   for, and a link to the author's page when there is one. The selected preset's correction is drawn on the graph;
   tick others to draw them too (dashed) and compare them. A preset Junction can't run (one with a filter type it
   doesn't have) says why and can't be used.
4. Pick a preset and click **Use**. It goes into the calibration, under your own filters, named after the headphones;
   **Edit › Undo** takes it back out. **Amount** works as for any other preset.

The Calibration view then shows who made the preset, its details, a link to the author's page and where it came from.
Open **Choose Headphones…** again and it starts on the preset in use, marked **In use**.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/calibration-library-light.png">
  <img src="screenshots/calibration-library-dark.png" alt="The Calibration view with a library preset: the correction named after the headphones, its curve, and the preset's author, details and links in the bottom line">
</picture>

Most presets aim at a researched target curve (what listeners have been found to prefer from headphones) rather than
flat, so a preset can sound warmer or brighter than "neutral"; comparing two authors' presets shows how much they
differ. A preset has one curve for both ears.

**The library updates only when you ask.** The sheet's bottom line, and **Settings › Headphone Library**, show which
copy is in use (the one that came with Junction, or the one you downloaded, with its date) and how many headphones and
presets it has. **Update Library** downloads the latest copy and uses it once Junction has checked it is complete; it
shows its progress and can be cancelled, and if the download fails or doesn't check out, Junction says why and keeps
the copy it had. **Settings › Headphone Library › Show Licences…** shows the licences the library's data and code come
with.

## 9. Leave apps out

Select a **System Audio** node to see its **Leave out** list in the inspector.

- **Leave Out an App** lists the apps using sound right now and the chat apps installed on your Mac.
- **Choose App…** picks any other app from your Applications folder.
- **Alert Sounds** (in the same menu) leaves out macOS's own sounds: alerts, notification sounds and interface sounds
  like the screenshot click. Sounds an app plays itself, like a chat app's message sound, go with that app.
- Remove an app from the list with the **⊖** button next to it.

Junction keeps the list up to date as apps start and quit, so a chat app opened after routing started is left out
too.

**Only through Junction** (on System Audio and app nodes) takes that sound away from your speakers while Junction
captures it, so you hear it only where you route it.

System Audio also leaves out, without being asked, apps that use its own device right now:

- apps that already play straight into that device: they're there already, and would come out twice;
- apps that record from it (a DAW, a voice chat): they would hear themselves, which makes an echo or a feedback loop.

It goes by what each app is doing at that moment, so an app that switches devices is left out or brought back at
once. With **Only through Junction** on, apps playing into the device stay in (System Audio takes away their direct
sound, so they're heard once); apps recording from it are still left out. If the device is the Mac's output in Sound
settings, every app already plays into it, so System Audio adds only apps set to play elsewhere, and its node says so.
Section 5 ("Two ways to bring in your Mac's sound") explains when to use which.

## 10. Stream without your voice chat (OBS and Discord)

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/stream-template-light.png">
  <img src="screenshots/stream-template-dark.png" alt="The Stream Without Chat window with Alert Sounds and Discord ticked" width="72%">
</picture>

1. Choose **Stream Without Chat…** (File menu, the **+** menu, or the **Templates** menu on the empty canvas).
2. Keep the name **Stream Mix** (or pick your own), tick your chat app (Discord is ticked if it's installed), and
   click **Create**. You get a "Stream Mix" device fed by System Audio with your chat app left out. **Alert Sounds**
   is ticked too, so macOS's alerts and notification sounds stay off stream.
3. In **OBS**: add an **Audio Input Capture** source and choose **Stream Mix**. Remove or mute any other
   desktop-audio source in OBS, or the desktop will be recorded twice. Add your microphone in OBS as usual.
4. In **Discord**: nothing changes. Keep your usual microphone and headphones.
5. In **System Settings › Sound**: nothing changes either. Keep the output you listen on. Stream Mix gets a copy of
   what apps play and takes nothing away from your headphones or speakers, so there's nothing to mute.

Check it: play a video and talk on Discord. OBS's meter for Stream Mix should move with the video, not with the
voices from Discord.

### What you hear while you stream

The stream gets the same sound whichever you choose:

- **Everything, as usual** (what the template sets up): you hear every app, Discord included, on your usual output.
- **Exactly what viewers hear**: select System Audio on Stream Mix's canvas, turn on **Only through Junction**, and
  add your headphones as an output there. Apps then reach you only through Stream Mix. Discord, left out of it, still
  plays on your headphones as usual, so you hear each sound once.
- **Nothing in the room**: turn on **Only through Junction** and add no output. Apps are heard only on stream.
  Discord still plays on the Mac's output; turn it down in Discord if you need to.

**If your Mac already plays through a Junction device** (one that calibrates your headphones and speakers, say),
keep it as the Mac's output and leave its canvas as it is: don't add System Audio there (see "Two ways to bring in
your Mac's sound" in section 5). Stream Mix is a second device. Apps play into yours once and reach Stream Mix once
through System Audio, so nothing is doubled, and viewers don't hear your calibration: System Audio takes the apps'
sound before it.

What System Audio does and doesn't bring to the stream:

- **Alert sounds** stay off stream while **Alert Sounds** is in System Audio's **Leave out** list (the template puts
  it there). Sounds an app plays itself, like a message sound in Slack, go with that app: leave the app out too.
- **Microphones and audio interface inputs** don't: System Audio carries what apps play. Add your microphone in OBS as
  usual, or add the interface's inputs to Stream Mix's canvas (an instrument, say).

## 11. Podcast, DAW and call templates

Next to **Stream Without Chat…** (File menu, the **+** menu, and the **Templates** menu on the empty canvas and in the
inspector) are three more templates. Each makes a virtual microphone, a device apps see as an input only, and wires it
on its canvas. Choosing the same name again reuses that device (and turns it on).

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/podcast-template-light.png">
  <img src="screenshots/podcast-template-dark.png" alt="The Podcast window: two microphones and a call app" width="72%">
</picture>

- **Podcast…**: pick two microphones (any input of any device, or the default input) and the call app. Each gets a
  channel pair of its own on the **Podcast** device: microphone 1 on channels 1–2, microphone 2 on 3–4, the call on
  5–6, with the channels named to match. In your recording app choose **Podcast** as the input and record three
  stereo tracks, so every voice can be edited on its own. Leave a microphone or the call at **None** to skip it.
- **DAW into a Call…**: pick your music app and, if you want to talk over it, a microphone. The **DAW to Call**
  device carries what the music app plays; choose it as the microphone in the call app, and turn off the call app's
  noise suppression and echo cancellation so music comes through. You keep hearing the music app as usual.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/daw-into-call-template-light.png">
  <img src="screenshots/daw-into-call-template-dark.png" alt="The DAW into a Call window" width="72%">
</picture>

- **Call into the DAW…**: pick the call app. The **Call to DAW** device carries the call's audio; choose it as an
  input in your music app and record channels 1–2 on a stereo track.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/call-into-daw-template-light.png">
  <img src="screenshots/call-into-daw-template-dark.png" alt="The Call into the DAW window" width="72%">
</picture>

The apps on offer are the ones using audio now and the known chat or music apps installed on your Mac; **Choose
App…** picks any other.

## 12. Scenes

A scene is a saved copy of your setup that you can switch back to in one step. Make one for each way you use your
Mac. For example:

- **Streaming**: Stream Mix is on, with the mic, game and music in it.
- **Recording Only**: Stream Mix is off, and the mic goes only to the recorder.

Switching from one to the other changes all of that at once.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/scene-menu-light.png">
  <img src="screenshots/scene-menu-dark.png" alt="The Routing menu listing the Streaming and Recording Only scenes, Streaming checked" width="60%">
</picture>

**What a scene saves**: which virtual devices are on, their volumes and mutes, and every canvas with its nodes,
cables, levels, mutes and effects.

**What it leaves as it is**, so changing these never takes you out of a scene:

- where nodes sit on the canvas, and the names you gave them;
- what a **calibration** does: its EQ, correction, On and Amount belong to your speakers or headphones, not to one
  setup, so switching never changes them. Where calibrations are placed and wired is part of the scene, like any
  other item;
- a device's name, channels, sample rate and direction, and the headphone monitor.

**Using scenes**:

- **Save one**: **Routing › New Scene from Current Setup…**, or **New Scene** in the sidebar's **Scenes** section.
  Give it a name and click **Save**.
- **Switch**: choose it in the **Routing** menu (the first nine also with ⌃⌘1…⌃⌘9), in the **menu bar** icon's menu,
  or click it in the sidebar. A MIDI control can switch too (section 13). The scene you are in is checked.
- **Keep changes**: changes you make after switching aren't saved into the scene by themselves. The scene you were
  in shows as changed: **Streaming (changed)** in the menus, and **Changed** with an **Update** button in the
  sidebar. **Update** keeps the changes in the scene; clicking the scene instead puts it back as it was saved.
- **Change one**: right-click it in the sidebar for **Update from Current Setup**, **Rename…** and **Delete Scene**.
  Switching, saving, updating, renaming and deleting can all be undone (⌘Z).

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/scene-changed-light.png">
  <img src="screenshots/scene-changed-dark.png" alt="The Routing menu with Streaming (changed) and Update “Streaming” from Current Setup" width="60%">
</picture>

Switching changes only what differs. A destination whose wiring is the same in both scenes keeps playing and just
takes the scene's levels; the ones that change are rebuilt next to the running ones and cross-faded, without a gap.
Turning a device off in a scene takes it away from apps while that scene is on.

A virtual device made after a scene stays as it is when you switch to that scene; deleting a device removes it from
every scene.

## 13. MIDI controllers

Any MIDI controller can work Junction's levels and switches: faders, knobs, endless encoders, buttons, pads and keys,
and program changes. Plug it in (USB, Bluetooth or a network session) and map its controls with **MIDI Learn**:

1. Click the **keyboard button** (a small piano keyboard) beside what you want to control:
   - a **cable's level** (in the cable's inspector, or in a node's inspector: beside each cable of an opened
     connection row, or on a row with just one cable),
   - a node's **Mute** (sources, devices, outputs, Effects items and calibrations),
   - an effect's switch, to **bypass** it,
   - a virtual device's **On** switch,
   - or, for a **scene**, right-click it in the sidebar and choose **Learn MIDI Control**.
2. A banner above the canvas asks you to move a control. Turn a knob, push a fader, press a pad or send a program
   change: that control now drives it, and the keyboard button is highlighted (point at it to see which control). **Cancel** (or Esc) stops listening.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/midi-learn-light.png">
  <img src="screenshots/midi-learn-dark.png" alt="MIDI Learn waiting for a control for the microphone's mute, with a banner above the canvas">
</picture>

How controls behave:

- **Levels** take faders, knobs and endless encoders. A fader or knob **picks up** the level first: if it isn't where
  the level is, moving it does nothing until it reaches (or passes) the level, so the sound never jumps. The same
  happens after you change the level on screen. Two thirds of the way up (100 of 127) is 0 dB; the top is +12 dB, the
  bottom silence. An encoder nudges the level by 0.5 dB a step from wherever it is.
- **Mutes, bypasses and device switches** flip with each press of a button, pad or key, or with a program change.
  Read as a knob, the top half is on (muted, bypassed, available) and the bottom half off; an encoder turned up turns
  it on, down off.
- **Scenes** switch on a press, a key, a program change, or a knob passing halfway.

Learning another control for the same thing replaces the old one. The keyboard button's right-click menu forgets a
mapping.

**Settings › MIDI** lists the controllers Junction hears and every mapping, with what it drives and the control that
drives it. For each knob or fader you can choose how its values are read: **Knob or fader**, **Button**, or one of the
three kinds of **encoder** (endless encoders send different values for up and down; if yours moves the wrong way or in
big jumps, try another). The **−** button removes a mapping; Undo (⌘Z) brings it back.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="screenshots/midi-settings-light.png">
  <img src="screenshots/midi-settings-dark.png" alt="Settings listing a fader on the microphone's level, a pad muting System Audio, a button bypassing the noise gate and program changes switching scenes" width="72%">
</picture>

MIDI works wherever routing runs: with **Keep routing after quitting Junction** on (section 14), your controller keeps
working after you quit Junction, and Junction finds the changes when you open it again. Deleting a node, cable, effect,
device or scene removes the mappings that drive it, unless a scene still holds it: then the mapping works again once
you switch to that scene. Moving a control isn't an undo step (the controller still shows where it is); learning one
is.

## 14. Turning routing on and off

- The **power button** in the toolbar, **Routing › Routing On** (⇧⌘R), or the **menu bar icon** turn all routing on
  or off. When it's off, your virtual devices still exist but stay silent.
- **Closing the window** keeps routing going from the menu bar. **Quitting** Junction stops it, unless routing runs in
  the background with **Keep routing after quitting Junction** on (see below). Your virtual devices stay, but no sound
  passes through them until Junction opens again.
- While something is playing, **⌘Q** (or Quit in the Dock or the menu bar icon) asks first: **Close Window** keeps
  routing from the menu bar, **Quit** (or ⌘Q again) quits, **Cancel** keeps everything as it is. Tick **Don't ask
  again**, or turn off **Ask before quitting** in Settings, to quit straight away. Junction doesn't ask when nothing is
  playing, or when your Mac logs out, restarts or shuts down.
- The menu bar icon also switches scenes and each virtual device on or off, and offers driver updates.
- **Junction › Settings…** (also in the menu bar icon's menu) has **Open at login**, so routing is ready after a
  restart (Junction then starts in the menu bar, without its window), **Show in Dock**: turn it off to keep
  Junction in the menu bar only, and **Ask before quitting**. It also turns crash reports on (section 18) and uninstalls Junction (section 17); in
  a Junction built with its driver installer, it shows whether the driver installs without a password (section 2). Its
  **MIDI** section lists your MIDI mappings (section 13).

### Routing in the background

The standard Junction routes by itself, and routing stops when it quits. A Junction built for it (not yet the
standard one) routes in **Junction Helper** instead, a small helper inside Junction with no Dock icon or window.
Settings then shows **Routing runs in the background**. You don't need to do
anything: Junction starts the helper when it needs it and sends it every change you make.

- **Keep routing after quitting Junction** (Settings): with it on, your devices keep their sound after you quit
  Junction, and routing starts again when you log in, even before you open Junction. With it off (the standard
  setting), routing stops when you quit Junction, as before.
- macOS lists the helper in System Settings › General › **Login Items & Extensions**, under **Allow in the
  Background**, as Junction. **To turn the helper off**, switch Junction off there. Junction then routes by itself
  and stops routing when it quits; Settings says **Routing runs inside Junction** and offers **Open Login Items** to
  switch it back on.
- Permissions belong to the helper: macOS asks for **Junction Helper**, and lists it under Microphone and Screen &
  System Audio Recording. The banners and hints name it too.

If you build Junction yourself, routing runs inside Junction unless you build with `ROUTING_HELPER=1`, and the driver
installs with your password unless you build with `DRIVER_DAEMON=1`.

## 15. Permissions

macOS asks for two permissions the first time Junction needs them. They belong to the process that routes:
**Junction**, or **Junction Helper** when routing runs in the background (see section 14). The prompts and banners
say which.

- **Microphone**: to read any input, including Junction's own virtual devices. Calibrating speakers asks for it
  for **Junction** itself, also when Junction Helper routes.
- **System Audio Recording**: for System Audio and app nodes.

If you said no:

- **Microphone**: a banner at the top of the canvas says so. Click **Open System Settings** and turn Junction (or
  Junction Helper) on. Routing starts again by itself.
- **System Audio Recording**: macOS doesn't tell apps whether this one is allowed. If an App or System Audio item
  hears nothing while the apps it captures are playing, it shows a yellow triangle. Select it and click **Open
  Privacy Settings…**, then turn Junction (or Junction Helper) on under **Screen & System Audio Recording**.

If you build Junction yourself, macOS may ask again after each rebuild.

## 16. No feedback loops

Sending a device's sound back into itself would make it ring louder and louder. Junction prevents that:

- a device can't be connected into itself;
- virtual devices never feed each other: each one has its own canvas;
- a device can't go to **Default Output** while System Settings › Sound plays through that same device, or take
  **Default Input** while that's the same device;
- an app *through* a device counts as that device's sound: "Music through DJ Deck" can't go into DJ Deck, nor into a
  device that already feeds DJ Deck;
- a calibration or an Effects item plays what goes into it, so what comes out of one after a device counts as that
  device's sound too;
- a headphone monitor never plays into one of Junction's devices: if Sound settings point Default Output at one, the
  monitor stops and says why in its strip.

If you change Sound settings later in a way that would close a loop, Junction stops using that cable (it turns
dashed) and explains why on the node.

Junction can't stop every loop that goes through another app. A music app (a DAW) that records from one of your
devices and also plays into it sends whatever it monitors straight back into its own input: with input monitoring
on, or a track armed to record, that's a fast stuttering echo, or a loud noise that keeps going after you stop.
Choose your speakers or headphones as the app's output, or turn its monitoring off. System Audio on that device's
canvas doesn't add to the loop: it leaves out apps that record from its own device (section 9). An App item for the
DAW wired into that device does bring its playback back in, so remove it.

## 17. Updating or removing the driver

- When a new Junction comes with a newer driver, the sidebar and the menu bar show **Driver update available** with
  both version numbers. Click **Update Driver…**: your password, then a short silence while audio restarts.
  Routing starts again by itself.
- An older copy of Junction tells you a newer driver is installed and doesn't offer to replace it.
- To remove the driver: **Routing › Uninstall Driver…**. Your virtual devices disappear from all apps.

Once Junction's driver installer is allowed in Login Items (section 2), installing, updating and removing the driver
don't ask for your password. If the installer refuses (for example because the driver inside Junction isn't signed
like Junction), Junction says why and installs nothing; download Junction again.

### Uninstall Junction

**Junction › Settings… › Uninstall Junction…** removes everything Junction added to your Mac: the audio driver (your
virtual devices disappear from all apps, and sound stops for a moment) and the login item, and Junction Helper and the
driver installer in a Junction built with them. Choose:

- **Uninstall and Keep My Setup**: your devices, canvases and scenes stay, ready if you install Junction again.
- **Uninstall and Remove My Setup**: they go too, with Junction's settings.

Junction then quits. Move Junction to the Bin to finish.

Junction itself updates through **Junction › Check for Updates…** (also in the menu bar menu). The second time you
open it, Junction asks whether to check automatically. Updating the app doesn't touch the driver; a new driver, when
there is one, is offered as above.

## 18. Troubleshooting

| Problem | Try this |
| --- | --- |
| OBS hears nothing from the device | Is routing on (power button)? Is the device switched on in the sidebar? Are its cables solid, not dashed? Check both permissions (section 15). |
| My voice chat is still on stream | Select System Audio and check that the chat app is in its **Leave out** list. Safari's web pages go with Safari: leaving out **Safari** leaves them out. |
| I hear things twice | An output on the device's canvas plays the device on top of what apps already play there. Remove the output, or use headphones that apps don't play on. |
| An app comes out twice in a device | An App item brings in an app that already plays into that device, so it arrives directly and through the item. Remove the item, choose another output in the app, or turn on **Only through Junction** on the item. (System Audio leaves such apps out by itself, section 9.) |
| An item like "Music through DJ Deck" says "Not playing into DJ Deck" while the app plays there, or never shows up | Update the driver (**Update Driver…**): before 0.3.8 the driver captured only the first app to use a device, which is usually Junction itself. A new app shows up within a few seconds of starting to play. Builds without Junction Driver Installer don't offer these items at all (section 5). |
| A device says it can't capture an app through another device | This Junction can't get per-app audio: it needs a Junction signed with a developer account and built with Junction Driver Installer, allowed in Login Items. Remove the item and add the app itself from **Apps** instead. |
| A loud noise that keeps going after playback stops, or a fast stuttering echo | An app records from a device and plays into the same one with monitoring on, so its sound goes round (section 16). Choose another output in that app or turn its monitoring off, and remove any App item for it on that device's canvas. |
| System Audio is quiet although apps are playing | It leaves out apps that play into its own device or record from it (section 9). Set the app to play through your speakers or headphones to bring it in. |
| System Audio is quieter than the apps, more so the more channels their device has | Update Junction. macOS's stereo mixdown folded every channel of the device the apps play into down to two; Junction now hears apps on a device with more than 2 channels from that device's own stream, at full level. A device whose left and right channels (Audio MIDI Setup's **Configure Speakers**) are in two different streams is still mixed down. |
| Garbled sound when a DAW uses a device as input and output while Junction feeds it | Update the driver (**Update Driver…**): drivers before 0.3.3 let the last app to play into a device replace what the others played. |
| Crackles or odd pitch | Crackles usually mean the buffer is too small: select the device or output and choose a bigger **Buffer size**. A node with a yellow triangle about sample rates is combined without conversion: select the virtual device or output it is wired to and set **Conversion** to **Automatic**, or set both devices to the same rate (select a device and choose its **Device rate**). |
| A node says "converted to 48 kHz" | That device runs at another rate than its virtual device, and Junction converts it. Nothing to do; to avoid the small extra delay, set both to the same rate: select the device and choose its **Device rate**, or change the virtual device's **Sample rate**. |
| Converted sound drops out for a moment | The device stopped delivering sound in time (a busy Mac, or a device that paused), so Junction faded it out and back in rather than click. A bigger **Buffer size** helps; the Routing Log shows rebuilds if the device stopped altogether. |
| Dropouts since adding a plugin | Look at the plugin's box: "holding up the audio" means it takes too long; click **Bypass**, choose a bigger **Buffer size**, or try another plugin. The **Delay** box of the device or output counts overloads. |
| A plugin's window doesn't open | It opens while the plugin runs: turn routing on and connect its item. With routing in the background the window belongs to Junction Helper and may be behind other windows. |
| A device or interface shows "Not connected" | It's unplugged or off. Its cables come back to life when it returns, also in another USB port, hub or dock, where macOS may give it a new ID (the Routing Log notes it). Two identical devices plugged back in at once can't be told apart: drag the one you want from the sidebar and wire it again. |
| A virtual device switched sample rate on its own | Other apps (Audio MIDI Setup, a DAW) can set it, and macOS restores the last rate it remembers. Junction follows such changes; set the rate you want in the inspector. |
| Something stops or comes back on its own | Open **Routing › Show Routing Log** (⌥⌘L). It lists what Junction started, rebuilt or retried, and why. |
| Junction's window is slow or stops responding | The Routing Log notes each time the window stopped responding for a second or more, how long it lasted and how much memory Junction used, and Junction's memory each time it passes another gigabyte. Include **Copy Report** when you report it. |

To report a problem, open the Routing Log and click **Copy Report**, then paste it into your report. It lists your
Junction and macOS versions, your audio devices and apps, your setup and recent routing events. It names your
devices and apps, so read it before sharing it.

### Crash reports

Crash reports are off until you turn on **Offer to send crash reports** in **Junction › Settings…**. Then, if
Junction or Junction Helper quits unexpectedly, the next time Junction opens it shows the whole report: the same
report as Copy Report, followed by the crash log macOS wrote. Nothing is sent until you have seen it:

- **Send Report** (in the released Junction) sends exactly what you see, and nothing else.
- **Copy Report** copies it, to paste into a bug report yourself. Copies of Junction built from source can only copy.
- **Don't Send** leaves it. Each crash is offered once; crashes from before you turned the setting on never are.

## 19. Shortcuts

| Action | Shortcut |
| --- | --- |
| New virtual device | ⌘N |
| Routing on/off | ⇧⌘R |
| Switch to scene 1–9 | ⌃⌘1 … ⌃⌘9 |
| Show or hide the inspector | ⌥⌘I |
| Show the canvas / the mixer / Calibration | ⌘1 / ⌘2 / ⌘3 |
| Routing Log | ⌥⌘L |
| Settings | ⌘, |
| Delete the selected cables or items | Delete (after a click on the canvas) or ⌘⌫ |
| Undo / Redo | ⌘Z / ⇧⌘Z |
| Cut / Copy / Paste | ⌘X / ⌘C / ⌘V |
| Duplicate the selected items | ⌘D |
| Select everything on the canvas | ⌘A |
| Add an item or a cable to the selection, or take it out | ⇧-click or ⌘-click |
| Rename the selected item | Click its title; Return keeps the name, Escape doesn't |
| Add a filter in the Calibration view | Double-click the graph |
| Move the selected filter | Drag it, or ← → ↑ ↓ |
| Make the selected filter narrower or wider | Scroll over it, or ⌥-drag it |
| Delete the selected filter | Delete |
| Select with a box | ⌘-drag on empty canvas (⇧-drag adds to the selection); touching no item, it selects cables |
| Move around the canvas | Scroll, or drag empty canvas |
| Zoom in / out | ⌘+ / ⌘−, pinch, or ⌘-scroll |
| Actual size / Zoom to fit | ⌘0 / ⌥⌘0 |
| From a selected item to its channels | → or Return (outputs), ← (inputs) |
| Move between channels | ↑ ↓ ← → |
| Connect a channel from the keyboard | Return, pick a channel, Return |
| Back from the channels to the canvas | Escape |
| Stop MIDI Learn | Escape (while its banner shows) |
| Tidy Up | ⌃⌘T |
| Reset a fader to 0 dB, or center a pan | Option-click, Command-click or double-click |
| Add something where you click | Right-click the canvas |
| Add something where you drop it | Drag it from the sidebar (onto a cable to put it on that cable) |
| Remove a cable | Drag it off its input onto empty canvas |
