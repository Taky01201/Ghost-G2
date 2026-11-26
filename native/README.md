# Ghost OS (native iPhone app), proof of concept

Taki's own iPhone app that talks to the Even G2 **directly over Bluetooth**, without the Even app,
on the glasses' normal firmware. The G2 connection comes from Mentra's open-source Bluetooth SDK
(`mentra-bluetooth-sdk-ios`, Apache 2.0). Built on Windows with **xtool** (no Mac), kept installed
with **SideStore** (free Apple ID; SideStore renews the 7-day signature on the phone by itself).

This first version only proves the basics:
1. find and connect to the G2,
2. show text on the lens ("Hello Taki"),
3. receive touchpad gestures (shown on the lens and in the app),
4. switch on iPhone notifications on the glasses (the glasses read them themselves, like a smartwatch).

**Before testing:** in the Even app, disconnect the glasses (only one app can hold the connection),
and close MentraOS.

## One-time setup on Windows

1. **WSL with Ubuntu:** in PowerShell as admin: `wsl --install`, restart, open "Ubuntu".
2. **Swift toolchain** (inside Ubuntu): follow https://swift.org/install/linux (Swift 6.4 or what xtool's
   docs ask for). Check: `swift --version`.
3. **iPhone over USB into WSL:** install usbipd (https://learn.microsoft.com/en-us/windows/wsl/connect-usb),
   then in Ubuntu: `sudo apt-get install -y usbmuxd libimobiledevice-utils`. Plug in the iPhone, trust the PC,
   `usbipd attach --wsl --busid <id>` in PowerShell, then `ideviceinfo` in Ubuntu should show the phone.
   (If you get `AFCClient.Error.muxError`, see xtool issue #19, comment by rena2019.)
4. **Xcode.xip:** download the Xcode version xtool's docs name from https://developer.apple.com/download/all/?q=Xcode
   in a browser (Apple ID login). It is only used to get Apple's iPhone SDK; it never runs.
5. **xtool:** download `xtool-x86_64.AppImage` from https://github.com/xtool-org/xtool/releases/latest,
   rename to `xtool`, `chmod +x xtool`, `sudo mv xtool /usr/local/bin/`. Then `xtool setup`:
   choose **Password** (free Apple ID), log in, give the path to Xcode.xip.
6. **iPhone:** Settings → Privacy & Security → **Developer Mode** on (appears after the first install attempt).

## Build and install

In Ubuntu, in this `native` folder:

```bash
xtool dev
```

builds and installs straight onto the iPhone over USB (fine for testing; expires after 7 days).

For the long-term install with automatic renewal:

```bash
xtool dev build --ipa
```

then copy the `.ipa` to the iPhone and install it **through SideStore** (SideStore → My Apps → +).
SideStore then refreshes it in the background. Setup of SideStore itself: https://sidestore.io

## Test checklist (on the real glasses)
- [ ] "Search for G2" finds the glasses (Even app disconnected)
- [ ] Connect → "Hello Taki" appears on the lens
- [ ] Tap / double tap / swipe → "You did: ..." on the lens, and the gesture in the app
- [ ] "Turn on iPhone notifications on the glasses" → a WhatsApp/SMS shows up on the lens
- [ ] Does the R1 ring send gestures too? (unknown)
- [ ] Lock the phone for a few minutes: does it stay connected?
