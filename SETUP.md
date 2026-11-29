# GhostProject: set up another Windows PC

Hand this file to Claude Code on the new PC and say: "Read SETUP.md and set this PC up, step by step, ask me
when you need me." Claude: read `CLAUDE.md` in this repo too (full history, rules, what works).

There are two separate parts. **Part 1 is what most PCs need.** Part 2 only if this PC should also build and install
the iPhone app.

| Part | What it gives you | Needed? |
|---|---|---|
| 1. Ghost PC | The glasses' **Apps → PC** reach this computer (TradingBuddy live, Claude, files, lens preview) | Yes |
| 2. iPhone build | This PC can build GhostProject and install it on the iPhone with the cable (`xtool dev`) | Optional |

## Rules for Claude (from the owner, still in force)
- Never put secrets in the repo or in chat. OpenAI and BKK keys live only in the phone's Keychain.
- TradingBuddy / NinjaTrader are **read only**: Ghost PC only reads their files, never writes, never changes them.
- Don't send the owner's personal details to outside services.
- Ask before adding dependencies. Say what is verified vs. a guess.

## Part 0: the code

1. Install Git (`winget install Git.Git`) and Claude Code if they are missing.
2. Clone the repo to the same place as on the laptop:
   ```
   mkdir C:\Claude\EvenRealitiesG2
   cd C:\Claude\EvenRealitiesG2
   git clone https://github.com/Taky01201/Ghost-G2.git GhostOS
   ```
   (Folders: `native/` = iPhone app, `pc/GhostPC/` = Windows companion, `CLAUDE.md` = notes.)

## Part 1: Ghost PC (Windows companion)

1. **Tailscale:** install (`winget install Tailscale.Tailscale`), log in with the **same account** as the phone and the
   laptop. Note this PC's Tailscale address (100.x.x.x): `tailscale ip -4`.
2. **.NET 10 SDK:** `winget install Microsoft.DotNet.SDK.10`, check with `dotnet --version`.
3. **Build:**
   ```
   cd C:\Claude\EvenRealitiesG2\GhostOS\pc\GhostPC
   dotnet build -c Release
   ```
   The app is `bin\Release\net10.0-windows\GhostProject.exe`. Run it from there (the self-update only works for
   a copy built inside the cloned repo).
4. **Start it by double click** (Explorer), NOT from a Claude Code / terminal shell: a shell started by Claude Code
   passes its own CLAUDE*/ANTHROPIC* variables. Ghost PC strips them, but start it normally anyway.
5. **Start with Windows:** tick **Start with Windows** in the Ghost PC window.
6. **Never sleep** (the screen may turn off), or the glasses can't reach it from outside:
   `powercfg /change standby-timeout-ac 0`
7. **Firewall:** Ghost PC listens on port **7777** and only answers Tailscale (100.64.0.0/10) and this PC itself.
   If the phone can't reach it, allow it (admin PowerShell):
   ```
   New-NetFirewallRule -DisplayName "Ghost PC 7777 (Tailscale)" -Direction Inbound -Protocol TCP -LocalPort 7777 -RemoteAddress 100.64.0.0/10 -Action Allow
   ```
8. **Pair:** the Ghost PC window shows its Tailscale address and a 6-digit code. On the phone: GhostProject →
   Settings → Computers → add it with that address + code. The pairing is saved per PC (`%APPDATA%\GhostPC\`).
9. **Modules on this PC:**
   - TradingBuddy: reads `Documents\Trading Journal\NinjaTrader\` and `%APPDATA%\trading-journal\` if they exist
     (only on the PC where NinjaTrader / TradingBuddy run).
   - Claude: needs Claude Code installed with npm (`%APPDATA%\npm\claude.cmd`) and logged in with the claude.ai
     account. If an old `ANTHROPIC_API_KEY` user variable exists and is rejected ("Invalid API key"), ask the owner
     before deleting it.
10. **Check:** the glasses → Apps → PC → this PC shows CONNECTED.

## Part 2 (optional): build + install the iPhone app from this PC

Follow `native/README.md` → "One-time setup on Windows", steps 1–6 (WSL Ubuntu, Swift via swiftly, Apple Devices app +
port forward 27015, Xcode 27.1 .xip, xtool 1.24.0 + `xtool setup` with the free Apple ID, Developer Mode on the phone).
Extra lessons from the laptop:
- The firewall rule bound to the WSL adapter breaks after a Windows restart. Use a port rule instead (admin):
  ```
  New-NetFirewallRule -DisplayName "WSL iPhone relay (usbmuxd 27015)" -Direction Inbound -Protocol TCP -LocalPort 27015 -RemoteAddress 172.16.0.0/12 -Action Allow
  ```
  Check from Ubuntu: `bash -c "</dev/tcp/$(ip route list default | awk '{print $3}')/27015"`
- Install = in Ubuntu: `cd /mnt/c/Claude/EvenRealitiesG2/GhostOS/native && xtool dev`
  (phone plugged in and UNLOCKED). It must end with `[Verifying] 100%`; "[Installing] 100%" without Verifying means
  the phone kept the old version: run it again.
- **Free Apple ID limits:** the install lasts 7 days; max 3 sideloaded apps on the phone; 10 new app IDs per week.
  Logging in to xtool on a second PC can make a new development certificate, and that may cancel the other PC's one
  (then the other PC just runs `xtool setup` / `xtool dev` again). The app (com.taky.ghostos) is the same either way:
  installing from any PC replaces it, it does not make a second app. Best: install from one PC normally.

## Updates: how the PCs stay the same

The code lives on GitHub: **Taky01201/Ghost-G2** (private: the PC must be logged in to GitHub once; Git for
Windows opens a browser login on the first `git clone`).
- The PC where changes are made: commit + push (Claude does this after each version).
- **Ghost PC updates itself** (since Ghost PC 0.8.0): 20 s after it starts, then every 6 hours, or with
  **Check for updates now** in its window, it runs `git fetch`; if GitHub has new commits it does `git pull`, and if
  `pc/GhostPC` changed it closes, rebuilds (`dotnet build -c Release`) and starts again by itself (~15 s offline).
  It never updates a copy with local edits or local commits (the window says so). Log: `%APPDATA%\GhostPC\update.log`.
- The pull also brings the newest iPhone code, but only ONE machine needs to install it on the phone (`xtool dev`);
  the phone is shared.
- Per-PC things are NOT in git and shouldn't be: pairing (`%APPDATA%\GhostPC\`), keys (phone Keychain), WSL/xtool login.
