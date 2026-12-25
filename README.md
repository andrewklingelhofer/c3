# C3 · Direct edition

View and control your Mac from an iPhone, iPad or [Windows PC](#windows-viewer). Use the same local network at home or **Tailscale over cellular or Wi-Fi** when away. The Apple apps use the local OtoniCore package. The Windows viewer uses Electron and the same direct protocol.

This is an independent fork of [C3 by Marcus Gibson](https://github.com/creedants/c3), based on [Otoni by Ayush Goyal and contributors](https://github.com/ayush-goyal/otoni). It keeps screen sharing, trackpad, keyboard, direct touch and display switching. It removes AI and voice integration, C3 accounts, iCloud pairing, public tunnels, C3 relays, external STUN servers and the precompiled WebRTC dependency. C3 does not register itself to launch at login.

The upstream `web/` and `server/` projects and their CI are separate. None of the apps connects to them. Only building the Windows viewer requires Node.js.

## Windows viewer

If C3 Direct is already running on your Mac, keep using that build. Otherwise follow steps 1–3 under [Apple setup](#apple-setup). The PC connects directly to the Mac on the same private network or through Tailscale. Only one client can connect at a time. Connecting the PC disconnects an active iPhone or iPad.

1. [Download the Windows x64 preview](https://github.com/andrewklingelhofer/c3/releases/download/windows-v0.1.3/C3-Windows-x64.zip), extract the entire ZIP and open **C3.exe** in the extracted folder. This build is unsigned. For a source build, see [Build the Windows viewer](#build-the-windows-viewer).
2. On the Mac, open **Home** and click **Show Code** if needed. The existing **Pair an iPhone** code works for Windows too. Leave it visible while pairing.
3. On the PC choose **Scan with camera**, or privately transfer a cropped screenshot and choose **Open QR image**. Keep the code private and delete any copies after pairing. If you have the decoded `c3direct://` link, you can paste it under **Use a pairing link**.
4. Verify the PC name and approve the request on your Mac. On subsequent launches, click **Connect** beside the saved Mac. Select **Tailscale only** before connecting to skip LAN addresses. Pair again if addresses change.

Click the full-screen button to hide both bars. In view-only mode you can also press **F11**. Click or pull down the small tab at the top center to show the controls over the picture. Click it again or drag it up to hide them. Use the same button to leave full screen. The viewer preserves the Mac display’s proportions, so screens with different aspect ratios may have black bars.

Choose **Quality** before connecting or change it in the toolbar during a session. The viewer remembers your choice. The toolbar shows the received resolution when space allows. The Mac limits the stream to the display’s own pixel dimensions.

| Quality | Long edge | H.264 bitrate target | When to use it |
| --- | ---: | ---: | --- |
| Sharp (default) | Up to 2,560 px | 8 Mbps, adaptive | Text and everyday use |
| Maximum | Up to 2,560 px | 12 Mbps, nonadaptive | Fast connections when motion looks blurry |
| Balanced | Up to 1,600 px | 2.5 Mbps, adaptive | Slower or metered connections |
| JPEG snapshots | Up to 1,920 px | — | Compatibility if H.264 decoding fails |

Video runs at up to 30 fps. JPEG runs at up to 10 fps and can use more bandwidth. If high-resolution H.264 decoding fails, the viewer can fall back to Balanced and then JPEG without changing your saved preference.

The viewer opens in view-only mode. Use the toolbar to switch displays. To click, drag, scroll or type, enable **Control** and focus the screen. In Windows viewer 0.1.4, the focused Mac screen takes priority over Windows shortcuts in both windowed and full-screen mode. Ctrl and the Windows key map to Command. Alt maps to Option. For example, Win+Space sends Command+Space, Ctrl+Tab sends Command+Tab, and Ctrl+V uses the Mac’s clipboard. F11 goes to the Mac while controlling it.

Press **Ctrl+Alt+Home** to return to view-only mode. Focusing a toolbar control, switching away from C3 or disconnecting also releases Windows shortcuts. If Windows blocks shortcut capture, the viewer shows a warning. Windows can still reserve system combinations such as Ctrl+Alt+Delete. Windows audio and microphone forwarding are not implemented.

The Control toggle is local. Pairing gives the PC permission to control the Mac. Windows stores the client identity and authenticated Mac records in an encrypted Electron safeStorage profile. **Forget** clears a saved Mac on this PC. To revoke access, use **Remove** on the Mac.

### Build the Windows viewer

From the repository root with Node.js 24 and npm, run the following on Windows or macOS.

```sh
cd Apps/Windows
npm ci
npm test
npm run package
```

Distribute the entire `Apps/Windows/dist/C3-win32-x64` folder. The build is unsigned. Use `npm start` for development. On macOS with Xcode, the tests also compile the Swift host handshake and exercise first pairing, reconnect, encrypted frames, acknowledgements and input without capturing the desktop.

## Apple setup

Use macOS 26 or later and Xcode 26 or later. For the mobile client, use an iPhone or iPad running iOS or iPadOS 26 or later. Build the host and client from this fork. They use a separate pairing scheme, protocol version and Keychain entries. Existing C3 and Otoni pairings do not carry over.

```sh
git clone https://github.com/andrewklingelhofer/c3.git
cd c3
cp Config/Local.xcconfig.example Config/Local.xcconfig
open C3.xcodeproj
```

1. Set `DEVELOPMENT_TEAM` and a unique `OTONI_BUNDLE_PREFIX` in the ignored `Config/Local.xcconfig`. The project adds `.mac` and `.ios` to that prefix. Keep your signing settings out of Git.
2. For access away from home, [install Tailscale](https://tailscale.com/download) on **both devices** and connect them to the same tailnet before pairing. For LAN use alone, join the same private network.
3. Run **C3Mac** on **My Mac**. Allow Screen Recording to share the display and Accessibility for clicks and typing. Restart C3 if macOS asks. On the Home page, check that you see the expected LAN and/or Tailscale address.
4. Connect your phone or tablet to Xcode, trust the Mac and enable Developer Mode if prompted. Run **C3IOS** on the device. Allow local network access. Camera access is used only for scanning the pairing code.
5. Tap **Scan QR Code** and scan the code on your Mac. If a code is hidden, click **Show Code**. Approve the request on your Mac only if you started it. The code is single use and expires after ten minutes. Keep it private.

## Before leaving home

- Leave the Mac powered, awake, signed in and running C3. **Keep this Mac awake** prevents idle sleep by default. Closing a laptop lid may still put it to sleep. After restarting or signing out, open C3 again.
- Tap the Mac name on the phone, open **Connection & Controls**, enable **Tailscale only** and tap **Reconnect with these settings**. The switch applies to all Macs and skips saved LAN addresses. Leave it off to try both routes.
- Turn off Wi-Fi on the phone and test over cellular. Check that **Route** shows **Tailscale** and that you can move the pointer. If it fails, check the Mac's Tailscale address, firewall and tailnet access rules for TCP port 7420. Do not forward this port through your router.
- If you added Tailscale after pairing or the Mac's address changed, scan a fresh code. The app stores numeric addresses and does not use DNS to discover replacements.

## iPhone and iPad controls

- **Trackpad** moves the pointer. Tap to click, hold and drag, scroll with two fingers or tap with two fingers to right-click. Tap the scope for precision.
- **Keys** opens the keyboard and sends each key to the Mac as you type. Turn off **Send keys as you type** in the sliders menu to send a line at a time with **Type**. Hold a shortcut to pin it. Use the sliders menu to forward a hardware keyboard while the control has focus. ⌘V pastes the Mac’s existing clipboard contents. C3 does not read or sync the clipboard.
- The microphone button sends the phone's microphone to the Mac as live audio. C3 plays it into a virtual audio device (install [BlackHole 2ch](https://github.com/ExistentialAudio/BlackHole) and select it as the input in the Mac app that should hear you). The speaker button plays the Mac's sound on the phone. Both are mono, off by default and stop when C3 leaves the foreground.
- On a closed iPhone Duo held upright, the Mac screen spans the full width, below the clock and battery.
- On an open iPhone Duo or an iPad, the Mac screen takes the top half and the controls the bottom half. In landscape the screen takes more.
- Pinch the trackpad to zoom the picture on the phone (the Mac is unchanged). The zoomed view follows the pointer.
- **Custom shortcuts…** in the Keys sliders menu adds your own key combinations, such as ⌃Space, to the front of the shortcut row.
- Tap the screen preview for full-screen touch control. Pinch to zoom. Open **Connection & Controls** to switch displays, tune pointer speed or use JPEG snapshots instead of H.264 video.
- **Disconnect** ends the session. **Remove** on the Mac revokes a device. Closing the window keeps the Mac host in the menu bar. **Quit C3** to stop it.

## Network and privacy

C3 uses a single direct WebSocket on TCP 7420. It accepts private IPv4 (10/8, 172.16/12 and 192.168/16) and shared IPv4 (100.64/10, the range used by Tailscale). The address label describes the range, not proof that a VPN is active. Confirm the address in Tailscale. IPv6-only networks and hostnames are unsupported. Tailscale operates independently and may carry its encrypted traffic through its own relays.

The initial handshake exposes metadata such as device names and identifiers on the underlying network. The devices prove their keys using X25519 and HMAC. After authentication, ChaCha20-Poly1305 protects screen frames, input and control messages. The Mac stores trusted device keys in Keychain. The phone keeps a pending pairing token in memory and saves the Mac’s public key and addresses after authentication.

The Mac host runs outside the App Sandbox. A paired device can see the selected screen and act with your logged-in account’s privileges. Pair only devices you control. The default H.264 stream targets a 2560-pixel long edge at up to 30 fps, with adaptive pacing. This replaces upstream’s separate WebRTC video path.

## Checks

```sh
tools/check-controls.sh  # Swift 6, portable tests and simulated connection handoffs
tools/check-apple.sh     # Mac with Xcode 26+, full package tests and unsigned builds
```

For a device check, deny the first pairing request and verify that it cannot control the Mac. Generate a new code, approve it, test LAN and cellular separately, then remove the device on the Mac and verify that reconnecting requires a new code.

[MIT license](LICENSE) · Original copyright and Git history retained.
