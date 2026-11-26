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

Done on Taki's PC 2026-11-26 (Ubuntu 26.04 in WSL 2, Swift 6.4.3, xtool 1.24.0, Xcode 27.1, iPhone iOS 27.2.1).

1. **WSL with Ubuntu:** in PowerShell as admin: `wsl --install`, restart, open "Ubuntu".
2. **Swift toolchain** (inside Ubuntu) via swiftly (https://swift.org/install/linux): download
   `swiftly-x86_64.tar.gz`, `./swiftly init`, `swiftly install 6.4 --use`, then install the apt packages it
   prints. Check: `swift --version`.
3. **iPhone connection: through Windows, NOT usbipd.** usbipd let `ideviceinfo` work but the install failed
   with `LockdownClient.Error.muxError` (xtool issue #19). What works (rena2019's comment in that issue):
   - Windows: install **Apple Devices** (Microsoft Store), open it once, plug in the iPhone, Trust.
     (Its backup-encryption question: "skip encryption"; no backup needed.)
   - Ubuntu: `sudo apt-get install -y libimobiledevice-utils` (usbmuxd in WSL is not needed).
   - Admin PowerShell, once: firewall rule
     `New-NetFirewallRule -DisplayName "WSL" -Direction Inbound -InterfaceAlias "vEthernet (WSL (Hyper-V firewall))" -Action Allow`
     and port forward `netsh interface portproxy set v4tov4 listenport=27015 listenaddress=<WSL gateway IP> connectport=27015 connectaddress=127.0.0.1`
     (gateway IP = `ip route list default` in Ubuntu; on Taki's PC 172.25.240.1. If it changes, redo the forward.)
   - `~/.bashrc` in Ubuntu: `export USBMUXD_SOCKET_ADDRESS="$(ip route list default | awk '{print $3}'):27015"`
   - Check: `idevice_id -l` / `ideviceinfo` show the phone; `idevicepair validate` says SUCCESS.
4. **Xcode.xip:** download **Xcode 27.1** (not RC/beta) from https://developer.apple.com/download/all/?q=Xcode
   in a browser (Apple ID login; on the "Customize your experience" profile page click "I'm not interested").
   It is only used to get Apple's iPhone SDK; it never runs.
5. **xtool:** download `xtool-x86_64.AppImage` from https://github.com/xtool-org/xtool/releases/latest,
   rename to `xtool`, `chmod +x xtool`, `sudo mv xtool /usr/local/bin/`. Then `xtool setup`:
   choose **1: Password** (free Apple ID), log in, give the path to Xcode.xip
   (`/mnt/c/Users/<you>/Downloads/Xcode_27.1.xip`). Check: `swift sdk list` shows `darwin`.
6. **iPhone:** Settings → Privacy & Security → **Developer Mode** on, and Settings → General →
   VPN & Device Management → your Apple ID → **Trust** (otherwise the app won't open).
7. **Glasses:** if iOS Settings → Bluetooth lists "Even G2_.._L_.." and "_R_" as Connected, Ghost OS only gets the
   left arm (`pair_failure: errors:g2RightArmUnavailable`): iOS holds the right arm, so it doesn't advertise.
   Fix: **Forget** both arms there (iOS has no Disconnect for them), then Connect in Ghost OS and accept the pair
   popup. (Going back to the Even app later = pair again in the Even app.)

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
