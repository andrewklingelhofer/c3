# Otoni

Talk to your Mac from your iPhone, mainly to drive OpenAI's Skydive by voice. Seeing and touching the screen is
secondary. Personal use, $0 to run: no backend, no accounts beyond your Apple ID.

The Mac app is the server. Your phone finds it through iCloud (same Apple ID) or a QR code, and reaches it over:

1. **Same Wi-Fi or Tailscale:** direct WebRTC.
2. **Anywhere:** a free Cloudflare *quick tunnel* (`cloudflared`, no account) carries signaling, voice-as-text and keys.
   Video still goes peer to peer when a direct path exists.
3. **No direct path:** "glance mode", low-rate JPEG snapshots over the same encrypted tunnel.

All automatic. See [docs/PLAN.md](docs/PLAN.md) for architecture, security model, roadmap and edge cases.

## Build

```sh
brew install xcodegen
xcodegen                      # generates Otoni.xcodeproj from project.yml
open Otoni.xcodeproj         # schemes: OtoniMac, OtoniIOS
```

Signing is in `Config/Signing.xcconfig` (bundle ids `com.glacierlabs.tether.mac` / `.ios`).
iCloud needs your Apple ID in Xcode > Settings > Accounts; to build without it, set `TETHER_ICLOUD_SUFFIX` to empty
and `TETHER_ICLOUD_ENABLED = NO` (QR pairing still works). iOS 26+, macOS 15+.
Shared code is in `Packages/TetherKit`; run `swift test` there.

## Use

1. Run **OtoniMac**. Its window walks you through three steps: screen access, click/type access, connect iPhone.
2. Run **OtoniIOS** on an iPhone signed in to the same iCloud account. It connects automatically.
   No iCloud? Click **Show QR Code** on the Mac and scan it with the iPhone Camera (or **Copy Link**).
3. For access away from home, leave **Anywhere (free Cloudflare tunnel)** on. If `cloudflared` is missing, click
   **Install cloudflared** (or `brew install cloudflared`). Tailscale on both devices also works.

Closing the Mac window keeps Otoni running in the menu bar.

### On the phone
- **Mic** (big button): tap to talk, tap again to send the dictated text to the Mac.
- **Keyboard:** type text or special keys. **Stop:** Esc ×2, which stops Skydive. **✦** starts Skydive via the
  shortcut set on the Mac.
- The middle of the screen is a feed of what you've sent.
- Tap the screen preview to go full screen. Pointer input only works in full screen, so stray touches can't
  interrupt Skydive. Tap = click, two-finger tap = right click, long-press then drag = drag,
  two-finger drag = scroll, pinch = zoom.

### Debugging (Debug builds, Mac env vars)
- `TETHER_DEBUG_INVITE_PATH=/tmp/invite.txt`: write a pairing link (with `127.0.0.1` first) to that file, so the
  Simulator can pair without the QR code.
- `TETHER_DEBUG_TUNNEL_ONLY=1`: the invite contains only the tunnel URL, to test the remote path.
- `TETHER_FORCE_GLANCE=1`: the host ignores WebRTC start requests, so the phone falls back to glance mode.
