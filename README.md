# Junction

A macOS app (SwiftUI, Liquid Glass) for making virtual audio devices and routing apps, system audio, microphones and
interfaces into them, each on its own canvas of items and cables, and for calibrating headphones and speakers so they
sound flat or the way you like them.

**New to Junction? Read the [user guide](docs/GUIDE.md)**: installing, making devices, wiring them up, and streaming
without your voice chat, step by step.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/canvas-light.png">
  <img src="docs/screenshots/canvas-dark.png" alt="Junction routing system audio without Discord and a microphone into a stream device">
</picture>

## What it does

- **Virtual devices**: each with 1–64 channels, a sample rate, channel names and an icon. Every app sees one as a
  microphone and a speaker, so a streaming, call or recording app can pick it up like any other device. A device can
  also be input only, output only or hidden from apps.
- **A canvas per device**: sources on the left (apps, System Audio, microphones, an interface's inputs) feed the
  device; outputs on the right (headphones, speakers) let you hear it. Drag cables between channels; every item and
  cable has its own level and mute, with meters.
- **Leave apps out**: System Audio without your voice chat or macOS's alert sounds, and apps heard only where you
  route them.
- **Templates**: **Stream Without Chat** (your desktop audio for OBS, without the Discord call), **Podcast**, **DAW
  into a Call** and **Call into the DAW**, each built in one step.
- **Effects**: gain, pan, mono and a noise gate built in, Apple's high-pass filter, equalizer, compressor and limiter,
  and any Audio Unit effect installed on the Mac, chained in Effects items on the cables into or out of a device.
- **Calibration**: headphones from a library of thousands of ready-made EQ presets (an open headphone EQ database,
  credited in the app) or an EQ file; speakers measured in your room with a guided sine-sweep sheet; and a target and
  filters of your own on top.
- **Mixer** (⌘2): the canvas as channel strips with faders, pan, mute, solo and meters, plus a headphone monitor per
  device, so you can hear yourself differently from the stream.
- **Scenes**: save the whole setup and switch back to it in one step from the menu bar, the Routing menu or ⌃⌘1…⌃⌘9.
- **MIDI control**: cable levels, mutes, effect bypass, device switches and scenes from any MIDI controller, with MIDI
  Learn, and pick-up so levels never jump.
- **Editing**: undo and redo for every edit, copy and paste between canvases, Tidy Up, zoom and a minimap, wiring from
  the keyboard and VoiceOver labels.
- **No feedback loops**: devices never feed each other, and Junction refuses wiring that would loop.
- **In the menu bar**: routing keeps running when the window is closed; Junction can open at login and hide its Dock
  icon.
- **When something goes wrong**: a Routing Log of what the router did and why, a diagnostic report to copy into a bug
  report, and opt-in crash reports.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/stream-template-light.png">
  <img src="docs/screenshots/stream-template-dark.png" alt="The Stream Without Chat sheet" width="60%">
</picture>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/mixer-light.png">
  <img src="docs/screenshots/mixer-dark.png" alt="The Stream Mix mixer: strips for System Audio, Music through DJ Deck, the microphone, the device and the headphones, with the microphone soloed on the monitor">
</picture>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/calibration-view-light.png">
  <img src="docs/screenshots/calibration-view-dark.png" alt="The Calibration view on the Headphones calibration: a large graph of the preset, the target and the correction, with the range, filter and target controls under it">
</picture>

*Screenshots show a made-up set of devices; GitHub shows the light or dark set to match your theme.*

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

Then press **Install Driver…** in the sidebar to add Junction's audio driver (see the guide's
[Install the audio driver](docs/GUIDE.md#2-install-the-audio-driver)): macOS asks for an administrator password, and
all sound stops for a moment while Core Audio restarts.

## Build and run

```sh
./build.sh                       # builds build/Junction.app (universal, ad-hoc signed) with the driver inside
open build/Junction.app
```

Needs macOS 26 (Liquid Glass and app capture by bundle ID) and Xcode 26 or newer: the scripts use Xcode's toolchain,
and the Command Line Tools alone aren't enough.

The first time, the sidebar and canvas offer **Install Driver…**: macOS asks for an administrator password, the driver
is copied to `/Library/Audio/Plug-Ins/HAL/JunctionDriver.driver` and Core Audio restarts (all sound stops for a
moment). By hand: `sudo sh scripts/install-driver.sh build/JunctionDriver.driver`; remove it with **Routing ›
Uninstall Driver…** or `sudo sh scripts/uninstall-driver.sh`. **Junction › Settings… › Uninstall Junction…** removes
the driver, both helpers and the login item, and on request the saved setup (`~/Library/Application Support/Junction`)
and both apps' preferences, then quits; you move the app to the Bin.

With ad-hoc signing macOS asks for the Microphone and System Audio Recording permissions again after every rebuild;
build with `SIGN_IDENTITY="Apple Development: …" ./build.sh` (or the older `JUNCTION_SIGN_IDENTITY`) to keep them. A
Developer ID identity also turns on the hardened runtime with `Resources/Junction.entitlements` (audio input), as
notarization requires.

Two optional parts ship in every build but stay off, release builds included, until they have been tried on a real
Mac: `ROUTING_HELPER=1` routes in **Junction Helper**, which can keep routing after Junction quits, and
`DRIVER_DAEMON=1` installs, updates and removes the driver through **Junction Driver Installer**, without a password,
once Junction is allowed in System Settings › General › Login Items & Extensions. See
[Build options](docs/ARCHITECTURE.md#build-options).

## How it works

Three parts, five with the helpers. [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) has the details.

1. **Driver** (`Driver/JunctionDriver.c`): a Core Audio HAL plug-in loaded by `coreaudiod` that publishes up to 32
   loopback devices. What apps play into a device comes back out of its input; each app's own output can also be
   read on its own.
2. **Planner** (`Sources/JunctionCore/Planner.swift`): turns the setup into one plan per destination: a private
   aggregate device with its sources and a process tap per app or System Audio item, Effects and calibration items as
   buses, and the routes between them. It drops anything that would loop.
3. **Router** (`Router.swift` and the C kernel in `Sources/JunctionKernel`): builds the taps and aggregate devices and
   runs one IOProc per destination, with no locks or allocation on the audio thread: gains that glide, meters,
   sample-rate conversion, effect chains, and a cross-fade whenever a destination is rebuilt.
4. **Junction Helper** (`ROUTING_HELPER=1` builds): runs the planner, the router and MIDI control in the background,
   over XPC, so routing can go on after Junction quits.
5. **Junction Driver Installer** (`DRIVER_DAEMON=1` builds): a root launch daemon that installs only the driver inside
   its own Junction.app, after checking its signature.

The setup is saved in `~/Library/Application Support/Junction/graph.json`.

## Development

```sh
./test.sh                                        # engine tests, kernel stress test + driver harness (sanitizers), installs nothing
build/Junction.app/Contents/MacOS/Junction --self-test   # bundled driver, helper and installer, planning, kernel, XPC, saving, inspector and Calibration view sizes
build/Junction.app/Contents/MacOS/Junction --list        # driver status, devices, apps using audio, apps on Junction's devices
build/Junction.app/Contents/MacOS/Junction --diagnose [file]   # bug report: versions, devices, plan, events, setup
build/Junction.app/Contents/MacOS/Junction --loopback-test   # with the driver installed: tone in, tone out
build/Junction.app/Contents/MacOS/Junction --device-test     # with the driver installed: add, rename, reshape, remove
build/Junction.app/Contents/MacOS/Junction --driver-delay [frames]   # how far reads from the devices lag writes; set it
```

`--loopback-test` plays through a temporary device and needs microphone permission for the app running it
(Terminal); `--device-test` opens no audio. [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) is the developer reference:
the parts in detail, the setup file and how older ones are converted, what each test covers, the build options, and
what has been tried on a real Mac. Keep it in step with the code.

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

An app update replaces Junction.app only. The driver inside it is versioned separately (`Driver/VERSION`) and offered
with **Update Driver…** only when that went up. A Developer ID build with the hardened runtime hasn't been tried yet:
check microphone and system-audio permissions and **Install Driver…** with the first one.

## Known limits

Junction is a preview. Routing real audio (apps, system audio and microphones into a virtual device) has been run on a
real Mac, and so have calibration and MIDI control; several parts haven't been confirmed on a real Mac yet, among
them sample-rate conversion with real devices, the other effects and third-party plugins, measuring speakers, the
headphone monitor, several apps on one device, Junction Helper and Junction Driver Installer. The details are under
[Tried on a real Mac, and known limits](docs/ARCHITECTURE.md#tried-on-a-real-mac-and-known-limits).

- Virtual devices can't feed each other; to use the same source in two devices, add it to both canvases.
- Routing stops when Junction quits; closing the window keeps it running from the menu bar.
- Sample-rate conversion covers devices only: app and System Audio sources follow the rate of the device they play
  into. A converted device adds under 1 ms plus about one buffer of each device. With conversion off, devices must be
  set to the same rate.
- Web audio (Safari's, and web views in other apps) comes from shared web-engine helpers, which Junction gives to the
  app responsible for them; helpers it can't place stay grouped as "Safari & Web Views".
- An Effects item in front of a virtual device processes what Junction sends into it, not what apps play into the
  device directly. Pan is a balance and does nothing on a mono source. A plugin that takes only mono can't run on a
  stereo pair, and one that takes only stereo runs on one pair of a wider output. Music effects and instruments
  aren't listed.
- Calibration corrects level, not timing: it can't fix a room's reflections or deep dips, and a profile belongs to the
  device, room and listening spot it was made for. Without a measurement microphone's calibration file, the
  microphone's own response is in the result. Headphone presets are one curve for both ears, and most aim at a
  researched preference target rather than flat. Cuts are 12 dB/octave only.
- MIDI control reads MIDI 1.0 messages only, and any connected controller that sends a mapped message drives it.
- The headphone monitor hears sources before their effects, solo/listen doesn't silence the other strips in the
  device's mix, and scenes don't include monitors.
- Other apps (Audio MIDI Setup, a DAW) can change a virtual device's sample rate. Junction keeps its own rate for a
  few seconds after you create, turn on or change a device, and otherwise goes along with the outside change.

## Licence

Junction is open source under the GNU General Public License, version 3 or later (`LICENSE`). Copyright (C) 2026 omso.
