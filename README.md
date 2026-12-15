<div align="center">

<a href="https://otoni.app"><img src="docs/brand/otoni-icon-1024.png" alt="Otoni" width="112" height="112"></a>

# Otoni

**Run your Mac from your pocket.**

Say what you need on your iPhone. Skydive by OpenAI takes over your Mac, clicking, typing and switching apps until it’s done.

[![Website](https://img.shields.io/badge/otoni.app-1d2520?style=flat-square&logo=safari&logoColor=white)](https://otoni.app)
[![Join the beta](https://img.shields.io/badge/join_the_beta-536a48?style=flat-square)](https://otoni.app/?waitlist=1)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-545d55?style=flat-square&logo=apple&logoColor=white)](#try-it)
[![iOS 26+](https://img.shields.io/badge/iOS-26%2B-545d55?style=flat-square&logo=apple&logoColor=white)](#try-it)
[![Tests](https://github.com/ayush-goyal/otoni/actions/workflows/checks.yml/badge.svg)](https://github.com/ayush-goyal/otoni/actions/workflows/checks.yml)
[![MIT license](https://img.shields.io/badge/license-MIT-545d55?style=flat-square)](LICENSE)

<br>

<img src="docs/brand/hero.png" alt="Otoni on an iPhone, showing a live view of a Mac where Skydive is booking a train ticket." width="720">

</div>

## What it does

- **Say it.** Tap and talk on your iPhone, from the couch, the car or across town.
- **Your Mac moves.** Skydive by OpenAI opens apps, clicks and types for you.
- **Watch it work.** A live view of your Mac on your phone, so you always know what it’s doing.
- **Stop anytime.** One tap on your phone halts everything instantly.
- **Works from anywhere.** Same Wi‑Fi, Tailscale or an encrypted relay. Everything between your iPhone and your Mac is end‑to‑end encrypted.

**Links:** [Web setup](web/README.md) · [Relay](server/README.md) · [Relay protocol](server/PROTOCOL.md)

## Try it

Sign in with Apple or Google on both devices. Pair through iCloud or scan the QR code on your Mac. You’ll need macOS 26 and iOS or iPadOS 26 or later. The hosted beta requires an invitation.

## Build

Open the project in Xcode 26 or later. Choose `OtoniMac` for your Mac or `OtoniIOS` for iPhone and iPad.

```sh
open Otoni.xcodeproj
swift test --package-path Packages/OtoniKit
```

To preview the app without an account or a paired Mac, run `OtoniIOS` in Simulator with the launch arguments `-OtoniPreview working`.

Out of the box the apps build unsigned, with QR pairing only. For device builds, copy [the signing example](Config/Signing.xcconfig.example) to `Config/Signing.xcconfig` (gitignored) and enter your own team and bundle prefix.

## Contributing

Small pull requests are welcome. Include a test or a screenshot with sample data. [Report security issues privately](mailto:help@glacierlabs.xyz) and keep pairing links, credentials and invite codes out of Git.

## License

The code is under the [MIT license](LICENSE). The Otoni name, logo and app icons are not covered by it; please use your own name and artwork if you ship a fork.

Otoni is not affiliated with or endorsed by OpenAI. Skydive and ChatGPT are trademarks of OpenAI.
