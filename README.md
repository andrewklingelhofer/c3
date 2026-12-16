<div align="center">

<a href="https://otoni.app"><img src="docs/brand/otoni-icon-1024.png" alt="Otoni" width="112" height="112"></a>

# Otoni

**Run your Mac from your pocket.**

Say what you need on your iPhone. Skydive by OpenAI takes over your Mac, clicking, typing and switching apps until it’s done.

[![Website](https://img.shields.io/badge/otoni.app-1d2520?style=flat-square&logo=safari&logoColor=white)](https://otoni.app)
[![Join the beta](https://img.shields.io/badge/join_the_beta-536a48?style=flat-square)](https://otoni.app/?waitlist=1)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-545d55?style=flat-square&logo=apple&logoColor=white)](#try-it)
[![iOS 26+](https://img.shields.io/badge/iOS-26%2B-545d55?style=flat-square&logo=apple&logoColor=white)](#try-it)
[![Tests](https://github.com/creedants/otoni/actions/workflows/checks.yml/badge.svg)](https://github.com/creedants/otoni/actions/workflows/checks.yml)
[![MIT license](https://img.shields.io/badge/license-MIT-545d55?style=flat-square)](LICENSE)

<br>

<img src="docs/brand/hero.png" alt="Otoni on an iPhone, showing a live view of a Mac where Skydive is booking a train ticket." width="720">

</div>

## What changed in this fork

This fork of [Otoni](https://github.com/ayush-goyal/otoni) adds one-handed Mac controls and improves microphone handling on iPhone and iPad. The website and beta links above still point to the original project. [Build from source](#run-from-source) to try these changes.

- The Mac starts its voice session only after the phone has permission and the microphone starts. Stopping or switching Macs cancels a pending request.
- A call or Siri interruption ends the voice session. Tap the mic to start again. If access is denied, the mic control opens Settings.
- In fullscreen, the mic stays visible while you talk and Stop stays within reach while Skydive works.

### Control your Mac without speaking

Connect to your Mac and choose **Trackpad** or **Keys** below the screen. The Mac needs Accessibility permission. These controls work with the existing Mac host and relay.

- **Trackpad** starts with a ring in the center of the display. Slide one finger to move it, tap to click, or hold and move to drag. Slide two fingers to scroll or tap with two fingers to right-click.
- **Keys** lets you review text before tapping **Type**. It types into the focused Mac app without pressing Return. Swipe the key row for arrows, editing shortcuts, app switching and Spotlight. Paste (⌘V) uses the Mac clipboard.
- **Voice** returns to the microphone. End a live voice session before switching modes. Tap the screen for direct touch in fullscreen.

Tap the **scope** on the trackpad for precision movement. In **Keys**, open the sliders menu to choose General, Terminal, Browser or Editor. Hold a key to pin it to the front. **Forward physical keyboard** sends supported keystrokes immediately while that control has focus. Tap the live banner to stop forwarding. System shortcuts can stay on the iPad. In fullscreen, a connected pointer can hover, right-click and scroll.

While Skydive is working, tap **Stop** before taking manual control. On the updated Mac, Stop, Escape and Control-C cancel any remaining text insertion and its pending Return. Already typed characters stay in the app.

The layout takes inspiration from [Nimvo](https://nimvo.cwb.sh/).

### Tune a session

Tap the Mac name, then **Connection & Controls**. See authentication and first-frame timing, network round trip and permissions. Adjust pointer speed or move the precision button to the left. With both apps updated, changing displays reconnects to the selected screen.

- **Direct Only** skips the relay and Cloudflare tunnel on the next connection. Wi-Fi and Tailscale still work.
- **Low Data** starts directly in JPEG snapshot mode. **Adaptive relay video** adjusts the H.264 bitrate and number of frames in flight on an updated Mac. Switch it off for fixed limits.
- **20 ms voice packets** is opt-in. Smaller packets reduce buffering before send and increase message frequency. Default packets are 40 ms.
- After an unexpected connection loss, the phone retries up to five times. Talk must be restarted explicitly. Choose **Disconnect** for a deliberate stop.

[Performance checks and limitations](docs/PERFORMANCE.md) · [Roadmap](docs/ROADMAP.md)

## What it does

- **Say it.** Tap and talk on your iPhone, from the couch, the car or across town.
- **Your Mac moves.** Skydive by OpenAI opens apps, clicks and types for you.
- **Watch it work.** A live view of your Mac on your phone, so you always know what it’s doing.
- **Stop anytime.** Tap Stop to interrupt Skydive from the phone.
- **Works from anywhere.** Same Wi‑Fi, Tailscale or an encrypted relay. Everything between your iPhone and your Mac is end‑to‑end encrypted.

**Links:** [Web setup](web/README.md) · [Relay](server/README.md) · [Relay protocol](server/PROTOCOL.md)

## Try it

Sign in with Apple or Google on both devices. Pair through iCloud or scan the QR code on your Mac. You’ll need macOS 26 and iOS or iPadOS 26 or later. The hosted beta requires an invitation.

## Run from source

You need a Mac with macOS 26 and Xcode 26 or later. Node.js 24 and pnpm 12.18.0 are only needed for the [relay](server/README.md) and the [website](web/README.md).

```sh
git clone https://github.com/creedants/otoni.git && cd otoni
swift test --package-path Packages/OtoniKit
open Otoni.xcodeproj
```

Choose `OtoniMac` for your Mac or `OtoniIOS` for iPhone and iPad. Out of the box the apps build unsigned, with QR pairing only.

- **No account in Debug.** Release builds require an invited otoni.app account. Debug builds skip the sign-in and waitlist, controlled by `OTONI_REQUIRE_ACCOUNT` in [Project.xcconfig](Config/Project.xcconfig). To test the real flow locally, set `OTONI_REQUIRE_ACCOUNT[config=Debug] = YES` in your `Config/Local.xcconfig`.
- **Preview without a Mac.** Run `OtoniIOS` in Simulator with the launch argument `-OtoniPreview working`. Other states: `empty`, `session`, `listening`, `connecting`, `fullscreen`.
- **Run on your devices.** Copy [the local config example](Config/Local.xcconfig.example) to `Config/Local.xcconfig` (gitignored) and set your own team and a unique bundle prefix. Turn on iCloud there only if your team has the iCloud container set up.
- **Use your own relay.** Builds from source have no relay set, so the phone reaches the Mac over the same Wi‑Fi or Tailscale. Run [server/](server/README.md) locally or deploy your own, then set `OTONI_RELAY_HOST` in `Config/Local.xcconfig` or enter its URL in the Mac app's relay setting.
- **Project file.** `Otoni.xcodeproj` is generated from [project.yml](project.yml). If you add files or change settings there, run `xcodegen generate` and commit both.

| Path | What it is |
| --- | --- |
| `Apps/Mac`, `Apps/iOS`, `Apps/Shared` | The Mac host and the iPhone/iPad client |
| `Packages/OtoniKit` | Wire protocol, pairing crypto and WebRTC helpers, with tests and a headless `otoni-cli` |
| `server/` | The relay: a Cloudflare Worker with one Durable Object per Mac |
| `web/` | otoni.app: landing page, waitlist and account sign-in |

## Contributing

Small pull requests are welcome. Include a test or a screenshot with sample data. [Report security issues privately](mailto:help@otoni.app) and keep pairing links, credentials and invite codes out of Git.

## License

The code is under the [MIT license](LICENSE). The Otoni name, logo and app icons are not covered by it; please use your own name and artwork if you ship a fork.

Otoni is not affiliated with or endorsed by OpenAI. Skydive and ChatGPT are trademarks of OpenAI.
