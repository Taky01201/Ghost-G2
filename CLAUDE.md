# CLAUDE.md: Ghost (Even G2 app)

Owner: Taki (Budapest). Writes in English or Hungarian; answer in the language of the message.
Plain, practical, step-by-step. Say what is verified vs. an estimate. He trades futures (MNQ via
NinjaTrader) and uses his own journal app TradingBuddy (`Taky01201/TradingJournal`).

## Handoff (2026-11-24): start here
Work so far was done in a cloud session. Taki now continues on his **Windows PC** with Claude Code in CMD.

**Immediate task:** get Ghost onto his G2 for the first time (dev mode, no Tailscale, no brain):
1. Node.js 22 LTS installed? (`node -v`). If not: nodejs.org.
2. In this repo: `cd app`, `npm install`, `npm run dev` (Vite on port 5173, `host: true`).
3. Second CMD window in `app`: `npm run qr` (Even CLI prints a QR for `http://<PC LAN IP>:5173`).
   If the IP is wrong: `npx evenhub qr --ip <IPv4 from ipconfig> --port 5173`.
4. iPhone on the **same Wi-Fi** as the PC. Even app → Even Hub → enable developer mode → Scan QR.
5. Windows Firewall may block port 5173: allow Node.js on Private networks when Windows asks
   (or the phone shows "Couldn't connect"). Wi-Fi with client isolation (some routers/guest networks)
   also blocks it: use a normal home network or the iPhone hotspot for the PC.
6. On the phone page (Ghost inside the Even app): add a PDF/.txt/.md → glasses: Documents → read.

Then ask him: does scrolling feel right (lines per swipe 1/3/page on the phone page)? Does the touchpad
swipe direction feel natural? Fix what he reports first. Dev mode dies when the phone locks; later make a
private build (`npm run pack`, `evenhub login`, `evenhub create ghost.ehpk ...`) so it stays installed.

He has the glasses but **no R1 ring yet** (comes after he confirms the size). First impression: not sure
what to use them for; the reader is what he asked for. Don't push extra features; ask before big changes.
Also discussed (not started): anti-tilt messages when heart rate spikes (R1 heart rate is NOT in the
SDK; idea = Bluetooth chest strap read by the PC brain, or TradingBuddy loss/revenge triggers).

## What this is
His own app for **Even G2 glasses + R1 ring** (ordered Nov 2026; glasses first, ring ~2 weeks later),
built on Even's **official Even Hub SDK**. Decided against reverse-engineering (g2-kit) and a custom
Android hub: Even Hub works with his **iPhone**, firmware updates stay safe, Even's own features stay.
Fully custom code only for something Even Hub can't do.

Architecture: `app/` = thin Even Hub web app (screens + input) running in the Even app on the iPhone;
`brain/` = Node server on his PC (OpenAI key, ChatGPT, local logs), reached over **Tailscale** (HTTPS
via `tailscale serve`). AI is only called when he presses send. Data stays on his PC.

## Rules
- Input goes through `app/src/input.ts` → actions (`up/down/select/back/hold/holdEnd`). Screens never
  check the device: glasses touchpad and R1 send the same events (source differs).
- Input is captured by an EMPTY full-screen text box behind the text (the firmware animates the capturing box
  on swipes; empty = invisible). Never make a box that shows text the capturing one.
- Lists are drawn by us in the body text container (`▶` cursor) so selection survives updates; text
  updates use `textContainerUpgrade` (fast, flicker-free). Layout: head line (36 px) + body (8 lines of 27 px, wrapped narrower than the box so it never overflows).
- Wrap/measure text with `@evenrealities/pretext` (`app/src/glyph.ts`), Even's real glyph widths.
- Never put secrets in the repo. Keys live in `brain/.env` (gitignored) and the phone page.
- Ask before adding dependencies.

## Even Hub facts (read from SDK 0.0.16 + docs, Nov 2026)
- Display 576×288 per eye, 4-bit green. Max 4 image + 8 other containers; exactly one captures input.
  Text: create/rebuild ≤1000 chars, upgrade ≤2000. One built-in proportional font, no sizes.
- Events: CLICK=0 (arrives as `undefined`!), SCROLL_TOP=1, SCROLL_BOTTOM=2, DOUBLE_CLICK=3,
  LONG_PRESS=9 / RELEASE=10 (always on `sysEvent`). Source: GLASSES_R=1, RING=2, GLASSES_L=3.
  Tap-then-hold is taken by the OS for its contextual menu.
- `createStartUpPageContainer` once per run; after a reload it fails → we fall back to `rebuildPageContainer`.
- Root page must exit with `shutDownPageContainer(1)` (system confirm dialog).
- Mic: `audioControl(true, Glasses|Phone)` → `audioEvent.audioPcm` 16 kHz s16le mono, with `speakerRole`
  (self/other). Needs `g2-microphone` / `phone-microphone` permission. Camera/album: phone camera via
  `captureImageFromCamera()` (`camera` permission).
- Network: domain must be in `app.json` network whitelist (full origin) AND the server must send CORS
  headers. The brain sends `Access-Control-Allow-Origin: *`.
- Background: iOS WKWebView keeps running when the Even app is in the background (docs); Android may
  suspend. Dev mode (QR + Vite HMR) dies on lock screen; installed builds don't. Verify on hardware.
- Permissions available: network, g2-microphone, phone-microphone, camera, album, location.

## Testing here (no glasses)
```bash
cd app && npm install && npx tsc --noEmit && npx vite build
```
End-to-end in Even's simulator (Linux needs `apt-get install -y libwebkit2gtk-4.1-0` + xvfb):
fake OpenAI on a local port → `OPENAI_BASE_URL=http://127.0.0.1:<port> GHOST_KEY=testkey node brain/server.mjs`
→ `VITE_BRAIN_URL=http://127.0.0.1:8787 VITE_BRAIN_KEY=testkey npx vite` →
`xvfb-run -a node_modules/@evenrealities/sim-linux-x64/bin/evenhub-simulator http://127.0.0.1:5173 --automation-port 9898 --no-glow`.
Drive it: `POST :9898/api/input {"action":"up|down|click|double_click|long_press|long_press_release"}`,
screenshot `GET :9898/api/screenshot/glasses` (576×288 PNG, transparent background), logs `GET :9898/api/console`.

## Status
0.3.3 (2026-11-24): faster scrolling, asked by Taki: "Scroll 5 lines" option; quick swipes in a row (<700 ms,
same direction) scroll 2x then 3x the step. Single slow swipes stay exact.

0.3.2 (2026-11-24): reading mode switch, asked by Taki: long press in a document → READING menu:
"Turn pages" / "Scroll 1 line" / "Scroll 3 lines" (setting `readMode`, remembered for all documents), then
every page 1..N. Scrolling moves the non-capturing body text, so it stays clean (no firmware slide).

0.3.1 (2026-11-24): Taki: "I swipe down and the whole text moves up a bit and then clicks to the next page".
The firmware animates the text box that RECEIVES swipes. Fix: input goes to an empty full-screen text box
(`touch`, z 1, isEventCapture 1); head and body never capture input (z 2/3), so they never move.
Long press in the reader = "Go to page": every page 1..N with its first words, cursor on the current page.
CONFIRMED on Taki's real G2 (2026-11-24): page turns clean, no slide. Keep this pattern for every screen.

0.3.0 (2026-11-24): reader and AI answers are PAGES, not scrolling. Taki found scrolling broken on the real
glasses ("half phone scroll, half PS5 menu"): a captured text box that holds more than fits is scrolled by the
firmware itself (1 line per swipe, scroll bar, events only at the ends), which mixed with our own moves.
Rule now: never put more text in a text box than fits (8 lines, wrapped narrower). Reader: swipe down/tap =
next page, swipe up = previous, long press = contents with "Go to page..." (ranges, then pages with first words),
double tap = back. Version shows on the home header ("GHOST 0.3.0") so he can see whether an update arrived.

0.2.0 (2026-11-24): Documents reader: .pdf (pdfjs-dist 4.10.38, approved by Taki, lazy-loaded), .txt, .md
picked on the phone page → IndexedDB → read on glasses with contents (headings, PDF pages, %), place
remembered. Needs no PC. PDF parsing tested in WebKit (simulator); reader UI tested in the simulator.
Glasses arrived 2026-11-24, no ring yet. Taki is unsure what to use them for; wants a simple reader first.
Keep it inside the Even app; no Tailscale/brain until he asks. His PC is only the workshop.

0.1.0 (2026-11-17): menus, ask AI (presets + keyboard + follow-ups), recent answers, shopping list,
status, phone page. Tested in the simulator with a fake ChatGPT; NOT yet on real glasses.

## Next (agreed order)
1. On real glasses: comfort, built-in features first week; then QR-sideload Ghost, test touchpad.
2. Real ChatGPT through the brain + Tailscale; check background behaviour on the iPhone.
3. TradingBuddy on the lens: READY/LOCKED, rule grade, today's P&L, daily limit, news countdown,
   tilt/revenge warnings (brain reads the journal data on the PC). Urgent alerts as iPhone notifications.
4. Photo questions (iPhone camera via SDK, later the XIAO ESP32S3 + OV5640 clip-on camera).
5. Class/meeting recorder (G2 mic → brain, saved offline, summarise only on request), own Conversate-style hints.
6. Documents: .docx support (done: pdf/txt/md), flashcards, Budapest metro (BKK), R1 controls tuning when the ring arrives.

Design prototype of all screens: https://claude.ai/artifact/WY9CeLXG9mgLZ4Z2bJkGRK (web simulator).
Older DIY-glasses hardware project ("Ghost G2" 3D model): https://claude.ai/artifact/WjcTwQZkTpyQyW6TiAdVyx
