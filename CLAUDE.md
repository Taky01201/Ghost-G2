# CLAUDE.md: Ghost (Even G2 app)

Owner: Taki (Budapest). Writes in English or Hungarian; answer in the language of the message.
Plain, practical, step-by-step. Say what is verified vs. an estimate. He trades futures (MNQ via
NinjaTrader) and uses his own journal app TradingBuddy (`Taky01201/TradingJournal`).

## Handoff (2026-11-24, end of the cloud session): start here
Taki said "ship the app, we're done" at 0.8.5. The app packs cleanly (`npm run pack` → ghost.ehpk, ~600 KB,
min_app_version 2.2.10). Publishing needs HIS Even account, so it runs on his Windows PC (CMD, in `app`):
`npm run pack` → `npx evenhub login` → `npx evenhub create ghost.ehpk --name "Ghost" --tagline "My reader for the G2"
--icon icon.png` → `npx evenhub testers add <his email>` → `npx evenhub promote 0.8.5 --to beta` → Even app: install
Ghost from the beta list. Updates later: bump version (app.json, package.json, VERSION in app.ts) → pack →
`npx evenhub upload ghost.ehpk -m "..."` → `npx evenhub promote <version> --to beta`.

Not yet confirmed on his real glasses (ask him when he's back): camera reopening (0.6.1), picture text sizes
(PNG vs raw format), native Scroll mode, phone page scroll/keyboard fixes, real OpenAI key + photo tasks (0.8.5).
Open idea he hasn't decided: keep the display on (SDK has no control; maybe an invisible update every ~10 s).
He has the glasses, no R1 ring yet. Don't push extra features; ask before big changes.

## What this is
His own app for **Even G2 glasses + R1 ring** (ordered Nov 2026; glasses first, ring ~2 weeks later),
built on Even's **official Even Hub SDK**. Decided against reverse-engineering (g2-kit) and a custom
Android hub: Even Hub works with his **iPhone**, firmware updates stay safe, Even's own features stay.
Fully custom code only for something Even Hub can't do.

Architecture: `app/` = Even Hub web app running in the Even app on the iPhone. Since 0.4.0 it calls
**OpenAI directly from the phone** (key typed on the phone page, saved only there; `app.json` whitelists
`https://api.openai.com`). Taki chose this: no PC / Tailscale for now. `brain/` (Node server for his PC
over Tailscale) is kept for later but the app no longer uses it. AI is only called when he presses Send.

## Rules
- Input goes through `app/src/input.ts` → actions (`up/down/select/back/hold/holdEnd`). Screens never
  check the device: glasses touchpad and R1 send the same events (source differs).
- Input is captured by an EMPTY full-screen text box behind the text (the firmware animates the capturing box
  on swipes; empty = invisible). Never make a box that shows text the capturing one, EXCEPT reading in Scroll mode
  (0.8.0), where the firmware's own smooth scrolling is wanted.
- Lists are drawn by us in the body text container (`▶` cursor) so selection survives updates; text
  updates use `textContainerUpgrade` (fast, flicker-free). Layout: head line (36 px) + body (8 lines of 27 px, wrapped narrower than the box so it never overflows).
- Wrap/measure text with `@evenrealities/pretext` (`app/src/glyph.ts`), Even's real glyph widths.
- Never put secrets in the repo. The OpenAI key lives only on the phone page (Even app storage).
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
- Ghost uses: network (api.openai.com), camera. Permissions available: network, g2-microphone, phone-microphone, camera, album, location.

## Testing here (no glasses)
```bash
cd app && npm install && npx tsc --noEmit && npx vite build
```
End-to-end in Even's simulator (Linux needs `apt-get install -y libwebkit2gtk-4.1-0` + xvfb):
fake OpenAI on a local port (must send CORS headers) → `VITE_OPENAI_URL=http://127.0.0.1:<port> VITE_OPENAI_KEY=testkey npx vite` →
`xvfb-run -a node_modules/@evenrealities/sim-linux-x64/bin/evenhub-simulator http://127.0.0.1:5173 --automation-port 9898 --no-glow`.
Drive it: `POST :9898/api/input {"action":"up|down|click|double_click|long_press|long_press_release"}`,
screenshot `GET :9898/api/screenshot/glasses` (576×288 PNG, transparent background), logs `GET :9898/api/console`.

## Status
0.8.7 (2026-11-25): Taki: after taking photos, Cancel "re-opens every time, I can't text the AI". Cause: the 0.6.1 retry
treated any Cancel within 1.5 s as "camera still closing". Now Cancel always stops; only a null within 400 ms (faster
than a person can tap) after at least one photo is retried, once per shot. Tested with a stand-in camera.
Glasses menu: private builds never show there (Even docs); install from Me → Beta tester with an Active tester.
Only app.json + app.ts carry the version from 0.8.6 on (package.json has local edits on his PC).

0.8.5 (2026-11-24): Taki: "if I send a pic, it immediately does all of the tasks on the pic". Photo with no text →
"Do all the tasks in this photo / these photos." System prompt (openai.ts): with photos, do every task/question in
order, numbered like the photo, each ending "Answer: ...", don't ask first; no task → describe briefly; his own text
wins. Not tested against the real model.

0.8.4 (2026-11-24): place memory is back (Taki: the display can turn off, so keep the place). Saved as `doc.at` = character
position (`charAtLine` / `lineAtChar` in app.ts), so it is the same spot at any text size and in Pages or Scroll (the old
line-based `doc.top` landed elsewhere after a size change; it is no longer used). Taki also wants Ghost ALWAYS ON:
the SDK has no keep-awake / display timeout control (only `isWearing`); asked him to check the Even app's display
settings, offered an experiment (tiny invisible update every ~10 s). Not built.

0.8.3 (2026-11-24): Taki: documents should ALWAYS open at the top ("simple, no memory"). `doc.top` is no longer read or
saved. Open question to him: in Pages with picture sizes the page seems to "step" (likely the 4 tiles arriving one by
one); asked whether Normal pages are clean and whether to send tiles together and/or blank first. Not changed yet.

0.8.2 (2026-11-24): Taki: "can you make tinier letters?" Two more picture sizes: Micro 12 px (~18 lines), Nano 10 px
(~22 lines). Default stays Tiny. Nano checked in the simulator (sharp there); real-lens readability unknown.

0.8.1 (2026-11-24): Taki: "every setting should stay where it is when I set it; text by default: tiny". Settings no longer
change each other. Scroll + a small size: Scroll READS in Normal (the glasses only scroll their own font; `shownSize`),
the chosen size stays and is used by Pages; Settings shows a note line then. Default text size Tiny, and a one-time reset
to Tiny (`tinyDefault` flag) because older versions had forced Normal. Verified in the simulator.

0.8.0 (2026-11-24): Taki: settings out of the long press ("put a setting under Documents / ChatGPT / Shopping list /
Status"), Ghost-driven scroll was "like 1 fps" (every line = one Bluetooth text update, ~1 s each on his glasses), and
"only the ones which have the marker". Now:
- Home → Settings: Pages / Scroll, Text: Normal / Medium / Small / Tiny (0.8.1: independent, see above).
- Scroll = the GLASSES' OWN scrolling (smooth): `Ui` 'scroll' mode = head + body with isEventCapture 1 (no touch box);
  the firmware scrolls the body and only sends SCROLL_BOTTOM/TOP past an end → Ghost loads the next/previous part
  (keeps 2 lines of context). This is the one place where a text box captures input, on purpose.
- Text updates: Even's simulator refuses > 999 BYTES ("exceeds limit of 999 bytes") although the docs say 2000, so a
  scroll part is ≤ 950 UTF-8 bytes (~14 lines). One swipe can report the end twice: repeats within 700 ms are ignored.
- The Ghost-driven `Flow` class (glide/auto-flow) is gone.
- Long press in a document lists ONLY the ">>" markers (no page list); in a chat, only Ask a follow-up / Newest message.
Verified in the simulator (native scroll + next part, settings, menu). Not on the real glasses yet.

0.7.1 (2026-11-24): jump points written in the file, asked by Taki (he declined glasses bookmarks: "only the marker in
the file"). A line starting with `>>` (`>> Chapter 2`) in .txt / .md / PDF text becomes a marker block (h 9, `MARKER`,
`splitMarkers` in docs.ts; Markdown's blockquote rule leaves `>>` lines alone). Shown as "» Chapter 2", starts a new
page like a heading, and the long press menu lists the markers before the pages. Files added BEFORE 0.7.1 must be
added again (markers are found when a file is read). Parsers tested with esbuild + node; menu not re-tested.

0.7.0 (2026-11-24): text size, asked by Taki ("how much to zoom, see more text with smaller letters"). The glasses have
ONE font size, so Medium / Small / Tiny (20 / 17 / 14 px, about 10 / 11 / 14 lines vs 8) draw the page on the phone
(canvas, system font, white on black) and send it as 4 image tiles of 288x126 under the head line (`Ui` picture mode:
rebuild with touch + head + 4 images; every container needs its OWN zOrderIndex or create/rebuild returns invalid).
Format: the docs only say "grayscale bytes"; Ghost sends PNG bytes first, falls back to raw 8-bit gray and remembers
(the simulator shows both, so the real format is unverified). Unchanged tiles are not resent. Small sizes = Pages only
(Scroll switches back to Normal). Long press menu: Pages / Scroll / Text: Normal, Medium, Small, Tiny / extras / pages.
Setting `textSize`, shared by documents and chats; switching keeps the place (scaled by line count).
Verified in the simulator only. Speed of a picture page over Bluetooth on the real glasses: unknown.

0.6.1 (2026-11-24): Taki: the camera "doesn't bring me back" after a photo (he had to go back to Photo → camera each
time). Guess: the Even camera was still closing when we asked again, so the second call returned null at once and the
loop took it as Cancel. Now: 600 ms pause after each shot; a null within 1.5 s of opening = retry after 800 ms (up to
3 times); a slower null = real Cancel. Status line shows "N attached". Tested with a stand-in camera only.

0.6.0 (2026-11-24): Taki: "in the documents and ChatGPT let me choose page or scroll, and scroll like on a phone, no rows
skip, flows, I can stop it mid-sentence". One shared `textView` (app.ts) for documents and chats; long press → Pages /
Scroll (setting `readMode` 'page' | 'flow', shared; old scroll1/3/5 values read as flow). The SDK cannot move text by
pixels (`contentOffset` is a character offset), so Scroll = `Flow` class: a swipe glides 6 lines one at a time, easing
out; quick swipes add up (x2); swipe the other way or tap = stop; tap while stopped = auto-flow 1 line / 1.4 s (▶ in
the header); each step waits for the previous draw (never runs ahead of the glasses). Chat: tap at the end = follow-up.
Verified in the simulator (glide 6 lines, stop, auto). NOT on the real glasses yet: update speed over Bluetooth unknown.

0.5.0 (2026-11-24): several photos per message, asked by Taki ("add photo, take 3 pics, and it'll be attached").
Camera button = Even's `bridge.captureImageFromCamera()` in a loop: after each shot it opens again by itself, Cancel
(null) ends it (a web page can't reopen the iPhone file picker without a new tap, the bridge call can). `camera`
permission added to app.json. Photos button = file input `multiple` (several from the library). Max 10 per message,
thumbnails with ✕. `Turn.images[]` (old `Turn.image` still read via `turnImages`). Glasses: "YOU  (3 photos)".
Tested in Chromium with a stand-in camera; the real Even camera call is NOT verified yet (if it throws, the page
says to use Photos).

0.4.3 (2026-11-24): Taki couldn't reach the API key box (bottom of the page) once the keyboard was up. Now: with no key
saved, "ChatGPT settings" sits at the TOP of the phone page (moved back to the bottom after Save; never moved while
focused); `fitKeyboard()` shrinks `#scroll` to the visualViewport and scrolls the focused box into view; 45vh empty
space at the bottom as a fallback. Verified in Chromium only, not in the Even app.

0.4.2 (2026-11-24): Taki: phone page "freezes when I click something and doesn't let me scroll down". Not reproduced
(no Even app here). Likely the host WebView doesn't scroll the document. Fix: html/body overflow hidden, the page
scrolls inside its own `#scroll` box (position fixed, overflow-y auto); inputs 16 px (no iPhone focus zoom); chat log
no longer a nested scroll box (new message → scrollIntoView). Wheel/touch scrolling verified in Chromium only.

0.4.1 (2026-11-24): photos, asked by Taki ("a place where I can take pictures from my phone"): Photo button in the
phone page's ChatGPT box (file input `accept="image/*"`, the same picker that works for documents; iPhone offers
Take Photo / Photo Library). `photoToJpeg` shrinks to max 1280 px JPEG 0.8; saved in the turn (`Turn.image`), sent as
`image_url`; only photos in the last 6 messages are resent. Glasses show "YOU  (with a photo)". Bridge
`captureImageFromCamera` exists but was not needed (no new permission). Tested in Chromium with a fake OpenAI.

0.4.0 (2026-11-24): ChatGPT chats, asked by Taki: "if I talk with ChatGPT on the phone I can see the conversation
any time on my glasses". The ChatGPT app's own history can't be read (no official API; the private web API + session
cookie was offered and he declined it, also import/paste). So he chats with ChatGPT ON THE GHOST PHONE PAGE
(`openai.ts`, Chat Completions, default model `gpt-5-mini`, editable): conversations in IndexedDB (`chats.ts`,
'ghost-chats'), glasses: Home → ChatGPT → list newest first → conversation in pages with YOU / CHATGPT labels
(Markdown stripped by `plainText`), opens at the newest message and follows new ones; tap on the last page =
follow-up, long press = follow-up / newest / every page. A message sent from the phone opens on the lens only from
home or the chat screens (never interrupts a document or typing). "Ask AI" and "Recent answers" were merged into it.
Icon: `app/icon.png` (24x24 ghost, 2x2 blocks, #F4F4F4, validated). Tested: simulator (glasses) + Chromium (phone
page) against a fake OpenAI (`VITE_OPENAI_URL` / `VITE_OPENAI_KEY`, testing only). NOT yet with a real key/on glasses.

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

## Installing without dev mode (private build)
In `app`: `npm run pack` → `npx evenhub login` → first time
`npx evenhub create ghost.ehpk --name "Ghost" --tagline "My reader for the G2" --icon icon.png`
→ `npx evenhub testers add <his email>` → `npx evenhub promote <version> --to beta` → install from the Even app.
Updates: bump the version in `app.json` + `package.json` + `VERSION` in app.ts, pack, `npx evenhub upload ghost.ehpk -m "..."`, promote.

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

## Ghost OS (native iPhone app, `native/`), started 2026-11-26
Taki wants to rewrite Ghost as his own "OS" for the glasses (own home screen, AI controls everything, settings
everywhere, no Even app). Decisions and findings:
- iPhone only (his SIM, AirPods and music stay on the iPhone). Android hub was rejected (two phones, hotspot).
- Connection: Mentra's open-source G2 driver, Swift package `Mentra-Community/mentra-bluetooth-sdk-ios`
  (Apache 2.0; pinned exact `3.5.0-dev.1545`, dev builds may change API). Works on STOCK firmware (Taki ran
  MentraOS on his G2). Has: text/bitmap display, touch gestures (tap/double/triple/hold/swipe), mic (LC3/PCM), IMU,
  head-up angle, brightness, dashboard/menu, calendar, ring-link command. Only one app can hold the glasses
  (disconnect the Even app first).
- Notifications: the G2 reads iPhone notifications ITSELF via ANCS; the app only enables it
  (`configureNativeNotifications`). The app cannot read the text or reply. Calls/SMS show too (unverified).
- Music: YouTube Music can't be controlled from an iPhone app (no API; his Shortcuts test failed). Spotify could.
- Build: xtool on Windows (WSL), free Apple ID; long-term install via SideStore (auto-renews 7-day signing).
- Rejected: Even Enterprise SDK (alpha, by application, team-oriented, special firmware), custom firmware
  (faceclaw/g2flash: brick/warranty risk), Huawei P20 Lite.
- Status: proof of concept written (connect, "Hello Taki", gestures, notifications).
- 2026-11-26/27, first build on Taki's PC (`C:\Claude\EvenRealitiesG2\GhostOS`, WSL Ubuntu 26.04, Swift 6.4.3 via
  swiftly, xtool 1.24.0, Xcode 27.1, iPhone18,5 on iOS 27.2.1). Full setup steps in `native/README.md`.
  - Compiled on the first try, NO code changes needed: every SDK call in App.swift was checked against
    3.5.0-dev.1545 beforehand and matches.
  - Install over usbipd failed (`LockdownClient.Error.muxError`, xtool #19). Works through Windows' Apple Devices
    service: port forward 27015 + `USBMUXD_SOCKET_ADDRESS` in Ubuntu's ~/.bashrc. Phone log: `idevicesyslog -p GhostOS`
    (the SDK's own `Bridge.log` lines didn't show there; CoreBluetooth lines do).
  - iPhone: Developer Mode + Trust the developer profile (VPN & Device Management).
  - Connect failed with `pair_failure: errors:g2RightArmUnavailable`: both arms were "Connected" in iOS Bluetooth
    (system-held; Even app was already uninstalled, MentraOS Bluetooth denied), the SDK only found the left arm.
    Fix: Forget both arms in iOS Bluetooth, then Connect in Ghost OS → CONNECTED on the real G2 (2026-11-27).
  - Checklist on real glasses (2026-11-27): Search ✅, "Hello Taki" ✅, gestures ✅ (lens + app), lock the phone a few
    minutes ✅ stays connected; after a short Bluetooth drop it reconnected by itself. Notifications: switch accepted
    (`authorization: authorized`, `enabled: true`, iOS "Share System Notifications" on for both arms) but NOT yet
    verified: the test reminder was silent on the phone too (likely Focus/notification settings), retest with a real
    notification. R1: no ring yet.
  - SDK limits found (3.5.0-dev.1545): G2 firmware owns the idle dashboard, its tap/long-press system menu
    (brightness etc.) and notification popups. Public: `setDashboardContent` (our text under the dashboard header),
    `showDashboard`, `setDashboardPosition`, `setHeadUpAngle`, notification config. G2 driver also supports dashboard
    menu entries and calendar events, but `setDashboardMenu` / `setCalendarEvents` are internal (would need a fork).
    `setTouchGestureDefaultBehaviorEnabled` (stop a tap opening the system menu) is Mentra Live only, not G2: firmware
    and Ghost OS both get every gesture, so pick Ghost gestures that don't clash.
  - 2026-11-27 night: home screen on the lens (Lens.swift: swipe moves, tap opens, double tap back) ✅ on the G2.
    Analytics off. Log file Documents/ghost-log.txt + settings Documents/settings.json (written at once; UserDefaults
    lost the glasses' name when the app was swiped away). Read both over the cable: `bash native/tools/pull-log.sh`
    in WSL (app id on the phone: XTL-8T6ZQNBGKQ.com.taky.ghostos, container access works, Documents access doesn't).
    Auto-reconnect on app start ✅ (twice). Status no longer flips to "Not connected" while connecting ✅.
    Every install closes the app → glasses drop to their dashboard: normal for dev installs.
    The firmware sends `system_exit` (see the 0.4.x notes below for what it really means).
  - Analytics: switched OFF in 0.2.0 (Taki's choice). The SDK still checks Mentra's server for a newer SDK version.
  - Install expires after 7 days (free Apple ID): rerun `xtool dev` in `native`. SideStore not set up (Taki: not yet).
  - If an install ends at "[Installing] 100%" WITHOUT "[Verifying] 100%", the phone kept the OLD version (happened
    twice; phone probably locked). Unlock and run `xtool dev` again; check the version in the app title / on the lens.

### Ghost OS versions 0.2.0 → 0.4.2 (2026-11-27 night), ALL tested by Taki on the real G2
- `ghostVersion` in App.swift is shown on the lens, in the phone title and in the log ("app start 0.4.2"). Bump on
  every install (Taki asked, so he can see an update arrived).
- Taki's SDK fork: https://github.com/Taky01201/mentra-bluetooth-sdk-ios (PUBLIC; GitHub forks can't be private,
  Taki agreed: only Mentra's Apache code + our changes). Branch `ghost`, tags `3.5.0-dev.1545.ghost.N`, local clone
  `C:\Claude\EvenRealitiesG2\mentra-bluetooth-sdk-ios`. Package.swift pins the tag. After changing the pin:
  `swift package update` AND `rm -rf .build/out` (stale build cache otherwise fails on attdet.c). The gh token on this
  PC can't create repos/forks (Taki forked in the browser), but can push to the fork. Fork changes:
  - ghost.1: public `setDashboardMenu` / `setCalendarEvents`, `DashboardMenuItem` / `CalendarEvent`; menu items also
    send "name" (the G2 driver reads "name", Mentra sent only "title", so every item was dropped).
  - ghost.2: double tap no longer toggles Mentra's dashboard view (opt-in `double_tap_dashboard`). It made Ghost
    vanish/blink on every double tap.
  - ghost.3: G2 long press (event 9) / release (10) reported as `long_press` / `long_press_release` (were dropped).
    UNVERIFIED that hold works: in the 0.4.2 log a `long_press` arrived once (02:17:44), but the AI layer wasn't checked.
  - ghost.4: public `displayScene(appId:elements:removed:replay:)` (positioned text / rect / image elements).
  - ghost.5: bordered scene boxes get border colour 15 (was 0 = invisible frame). Frame visibility not confirmed yet.
- G2 system menu (dashboard app list, `setDashboardMenu`): Ghost / Reader / ChatGPT / Glasses info are sent at every
  connect ("system menu sent" in the log); picking one arrives as `.raw("miniapp_selected", packageName)`. Taki
  hasn't found/used that list yet. The tap-and-hold menu (display off / brightness / close) is the firmware's own:
  NO way to add items (no SDK/protocol support). Max 9 own items, names max 15 chars, built-in Notification first.
- Notifications on the lens: WORK ✅ (Taki saw them). Ghost can't read their content (iOS ANCS goes to the glasses;
  the glasses don't send it back). `showNotificationsPanel()` opens the glasses' own latest-notifications list.
- Weather: Open-Meteo, fixed Budapest coordinates (no GPS sent), icons = SF Symbols drawn on the phone.
- 0.3.0: Welcome ⇅ Apps pages, AI layer on hold (placeholder), weather. 0.4.x: drawn as scenes (Scene.swift,
  LensArt.swift): seven-segment clock picture, frame, battery icon, techy style; Taki likes the LOOK.
- Taki's design wishes (keep): Welcome = big digital clock on the left (only lit segments, seconds smaller), date,
  weather on the right with an icon by condition, notifications box with a bell in the corner; battery icon + % top
  right; NO brackets, NO "::", NO "://", NO "01 02" numbering; a frame around both pages; no load animation and no
  blink when switching pages (or a scroll instead); Welcome: tap = AI conversations (top-left "AI ◀ TAP"), swipe up =
  latest notifications, swipe down = Apps; hold anywhere (glasses or ring) = AI "admin" over everything.

### 0.4.3 → 0.7.2 (2026-11-27 afternoon): FIXED. 0.7.2 = "good like this, you cooked" (Taki, on the real G2)
0.4.2 was broken (freezes, lag, black screens). Measured with the SDK's own log (0.4.3: `didLog` → ghost-log.txt,
"sdk  G2: ..." lines; Ghost's own "scene <screen>: [ids]" line per frame). What the log proved:
- Swipes reach the phone and Ghost answers in ~0.04 s. Slowness is ALWAYS the glasses redrawing / pictures.
- Mentra's SDK showed "MentraOS Connected" and clearDisplay() 3 s after connect, which tore down Ghost's first page
  (system_exit, rebuild storm, failed picture uploads). Fork ghost.6: `showConnectionConfirmation` false for G2.
- `showNotificationsPanel()` = Even AI enter + ask + skill 3: it opens EVEN AI on the lens ("it starts talking to the
  AI"). Removed from swipe up (0.5.0). Glasses never report notification text (or even app names: 0
  NOTIFICATION_IOS packets in all logs), so "latest 3 notifications" in Ghost is NOT possible (told Taki).
- Mentra's structural change = shutdown + create → system_exit + load animation + a 2nd recovery rebuild.
  Fork ghost.6 rebuilds IN PLACE (rebuildPageMessage) instead: fast, no system_exit, BUT the G2 does NOT erase
  containers left out of a rebuild (Welcome stayed drawn under Apps, 0.7.0). ghost.7 "erase pass" (resend removed
  containers empty, then rebuild without them) did NOT erase either (0.7.1). Only a full shutdown clears the lens.
- With 6 text + 4 pictures (firmware max, 0.5.0 Welcome) swipes often stopped arriving (5.5 min without one).
- Pictures: one at a time, an ack per ~4 KB fragment; the 200x100 clock (10 KB) takes 1-3 s. Picture WIDTH MUST BE A
  MULTIPLE OF 8: 76 and 84 px wide were rejected every time (img_res errorCode 5); 32/72/104/200 work.
- Text updates are cheap; the SDK sends each one twice (EVEN_HUB_RESEND_COUNT).
- RULE NOW: ONE FIXED LAYOUT for every screen, boxes never added/removed after the first page. Screens differ only in
  TEXT. 0.7.2 (Lens.swift `elements`): frame box + clock picture (time+date, 200x100) + weather icon (72x64) +
  weather text (temp, summary, low/high, rain %, sunset) = top strip, always visible; `body` box (16,124 544x156,
  max 5 lines) = Welcome info (glasses/phone battery, notifications, TAP: AI ▼ APPS) / Apps list (scrolls in a
  5-line window with ▲▼, added after 0.7.2, compiled, not installed) / other screens. Clock picture resent 1x/minute
  (a swipe in that moment waits 1-2 s). No seconds.
- Taki's wishes from this round: Welcome = "the best, most info for quick checks"; Apps "only needs to enter apps".
  He wanted pictures/animated emojis: explained the limits (one font size, no emoji glyphs, max 4 pictures, ~1 picture
  per second over Bluetooth). He was close to giving up on the glasses; keep changes small and fast-feeling.
- Installs: "[Installing] 100%" without "[Verifying]" = the phone kept the old version (happened 3x this session);
  close Ghost OS, unlock, run `xtool dev` again (`timeout 500 xtool dev` so it doesn't hang forever).
- Glasses reported "charging: true" the whole session and dropped the link ~4x in 0.5.0 ("connection timed out").
  Not investigated; ask Taki whether they were on the charger.
Next (ask Taki): AI conversations content, hold → AI verified, ring; then the proposed order (reader, ChatGPT +
photos, voice, TradingBuddy, SideStore).

### 0.9.0 → 0.10.0 + Ghost PC 0.1.0 (2026-11-27 evening), tested by Taki on the real G2
- 0.9.0 ("everything works"): Apps = Documents, ChatGPT, PC, Settings. Two lens layouts (Lens.swift): HOME (status strip
  + 5-line body) and FULL (head + 8 lines) for reading; a layout change = `sdk.ghostResetPage` (fork ghost.10: shutdown,
  wait for the firmware's system_exit, ignore it + the dashboard-close, then the app sends a replay frame). Scroll mode:
  the "text" element takes the touches (fork ghost.10 `captureElementId`), the glasses scroll it themselves.
  Reader = Docs.swift (txt/md/PDFKit, ">>" markers), ChatGPT = Library.swift (key in Keychain, chats in
  Documents/chats/*.json), phone app = PhoneViews.swift (tabs Glasses / Documents / ChatGPT / Settings).
  Text sizes (picture text) NOT built: ~5-8 s per page over this link; Taki was told.
- Ghost PC (pc/GhostPC, C# .NET 10 WinForms + Kestrel, no NuGet): window shows Tailscale address + 6-digit pairing code;
  API on port 7777 answers only 100.64.0.0/10 + loopback; /pair (code → token, %APPDATA%\GhostPC\config.json),
  /hello (name + modules). Build: `dotnet build -c Release` in pc/GhostPC. Taki's laptop "Boss" = 100.115.160.126.
- Ghost OS 0.10.0: Computers.swift polls /hello every 3 s (token in Keychain "pc-<id>"); phone Settings → Computers
  (pair); lens Apps → PC → list (CONNECTED / waiting) → modules. Info.plist: NSAllowsArbitraryLoads (plain http over
  Tailscale). CONFIRMED on the real phone + G2: paired, connected.
- Agreed order next: 2. TradingBuddy live (NinjaTrader add-on writes live state, Ghost PC serves it, 1 s refresh, text
  only), 3. Files (browse + read in the reader, send between PCs), 4. Claude terminal. Tailscale free Personal plan.
  The home PC must stay awake with Ghost PC running to be reachable from school.

### TradingBuddy on the glasses: Ghost OS 0.11.0 → 0.12.1 + Ghost PC 0.3.0 (2026-11-27 night), on the real G2
- NO change to TradingBuddy or NinjaTrader: Ghost PC (pc/GhostPC/TradingModule.cs, GET /trading) only READS files:
  NinjaTrader add-on `Documents\Trading Journal\NinjaTrader\live\state.json` (accounts: realized/unrealized + lock
  reason; open trades: floatingNet, rMultiple, stops/targets; 4x/s in a trade, 1/min flat), one JSON per closed
  trade (that folder + `imported\`; today's net = fills x pointValue - fees, feePerSide x contracts when NT says $0;
  `recent` in state.json only keeps 5 min), `panel\checklist.txt` ACCOUNT lines (journal names), and the journal's
  Market Conditions card `<data folder>\market-diary\cards\<date>.jsonl` (newest line, 1/min while the recorder runs;
  data folder = %APPDATA%\trading-journal\datapath.txt, else ...\data).
- Accounts shown: never Playback*/Backtest*; Sim101 always; others only when traded today or in a position. The lock
  is the same for every account (e.g. the regime rule), so it's shown ONCE. TradingBuddy does NOT store breaches
  (attempt `blown` stays false), so Ghost can't hide breached accounts by itself (Taki was fine with that).
- Lens: Apps → PC → computer → TradingBuddy = SPLIT layout (head + left 300 px + right 276 px; a page reset to enter).
  Left: BIAS (net), REGIME, HTF BIAS, ATR speed · value, NEWS, HTF REG, VOL (VIX), DAY (ABOVE VAH / BELOW VAL /
  BETWEEN VAH-VAL). Right: open trade (P&L, R, SL/TP), accounts with today's net, LOCKED/READY once, then FIT
  (COMPATIBLE / MIXED / POOR FIT, TradingBuddy's words). Phone polls /trading every second only while it's open.
- Taki: ONLY double tap goes back (swipe up never leaves a screen), 0.12.0.
- G2 font (pretext table) has no ✓/✗/▲/▼/▶; ▶ rendered on the real glasses in the Even Hub Ghost, so it stays.
- Not built yet: phone notification when LOCKED / daily limit; Files; Claude terminal. Home PC: install Ghost PC there
  (needs .NET 10 desktop runtime, or publish self-contained).

### Claude on the glasses + phone remote + calendar: Ghost OS 0.13.0 → 0.17.0, Ghost PC 0.4.0 → 0.5.0 (2026-11-27 late)
- Welcome (0.14.0): left = next 3 calendar events (CalendarFeed.swift, EventKit full access, "NOW / 14:00 / TMRW 09:00");
  right = TAILSCALE: <computers online> / GLASSES % / PHONE %; GHOST <version> top right (frame box's first line).
  Notifications window NOT possible (iOS gives notification content only to the glasses), Taki chose the calendar.
- Remote tab on the phone (0.15.0, RemoteView.swift): touchpad + ▲ ▼ BACK OPEN HOLD, sends the same gestures.
- Claude (Ghost PC ClaudeModule.cs): reads %USERPROFILE%\.claude\projects\*\*.jsonl incrementally (user text, assistant
  text, tool_use as "▸ Tool: what", ai-title = session title); GET /claude/sessions, /claude/messages?id&since,
  POST /claude/send (claude -p --resume <id> --permission-mode bypassPermissions --output-format json, prompt on
  STDIN, refused while the file changed < 10 s ago = terminal busy), POST /claude/new {cwd} (new id; first prompt runs
  claude -p --session-id <id> --dangerously-skip-permissions in that folder), GET /files/list?path= (drives / folders).
  --resume continues the SAME file (tested). The open terminal doesn't see glasses prompts until resumed again.
- AUTH: Taki's Windows user has an OLD, REJECTED ANTHROPIC_API_KEY variable ("Invalid API key"). Ghost PC strips
  ANTHROPIC_API_KEY and every CLAUDE* variable for its claude runs → the claude.ai login is used (works). Start Ghost PC
  the normal way (explorer.exe / double click), NOT from a Claude Code shell (that injects its own variables).
  Offered to delete the old variable; Taki hasn't answered.
- Lens (0.16.1+): PC → Claude → "+ NEW CONVERSATION" / conversations (● = busy) → conversation (FULL layout).
  In a conversation: swipe = move, TAP = glasses keyboard (letter groups, word suggestions, SEND, TYPE ON PHONE),
  HOLD = voice (G2 mic via sdk.setMicState → didReceiveMicPcm 16 kHz → SFSpeechRecognizer, on-device when possible,
  English / Magyar in Settings), release/tap = stop, then SEND. Phone typing = keyboard sheet, live on the lens,
  notification when the app is in the background. CONFIRMED by Taki: voice works.
- New conversation (0.17.0): folders from This PC (tap = enter, double tap = back), "▶ START CLAUDE HERE" on top →
  "cd <path>" + "> claude --dangerously-skip-permissions" → RUN (or TYPE ON PHONE, must start with "claude") →
  if the folder isn't trusted in ~/.claude.json: "Do you trust the files in this folder? YES / NO" (Ghost never writes
  ~/.claude.json) → empty conversation; the first prompt starts Claude there. No visible terminal window opens on
  the PC (runs in the background); the conversation shows in `claude --resume` too. 0.17.0 NOT tested yet.
- Bug fixed in 0.16.1: Claude conversations went to the LIST input handler (hold/tap did nothing).

### BOSS AI (planned, Taki wants it; not built)
Hold ANYWHERE outside a Claude conversation → speak → the "boss" AI answers on the lens and can act:
- Model: ChatGPT (OpenAI key already on the phone, works without the PC) with tools (function calling).
- It SEES what the lens shows: Ghost draws every screen itself, so send the current screen's text + context:
  weather, next calendar events, TradingBuddy snapshot (P&L, lock, conditions), document list, Claude
  conversation list, batteries, computers online. It can NOT see the real world (the G2 has no camera; photos go
  through the phone like ChatGPT photos).
- Tools: open_screen(app / document / Claude session by name), get_weather, get_calendar, trading_status,
  ask_claude(session, prompt), read_document(name, from), settings (notifications, reading mode).
- Example asks: "open the Claude session about the glasses", "what's the weather tomorrow", "am I locked?",
  "read me my next event". Answer shown in the FULL layout; double tap = back to where you were.

### Still to do (Taki's list, 2026-11-27)
1. Boss AI (above).
2. Install Ghost PC on the home PC ("THE-KING"): .NET 10 desktop runtime or a self-contained publish
   (`dotnet publish -c Release -r win-x64 --self-contained -p:PublishSingleFile=true`), pair on the phone.
   PC must not sleep (screen may) to be reachable from school.
3. Files module: browse + read PC files in the glasses reader; "send to laptop / home PC" between computers.
4. TradingBuddy alerts: phone notification + lens line when LOCKED / daily limit hit.
5. ChatGPT from the glasses: new question / follow-up with the glasses keyboard, phone typing, voice (Compose).
6. Text sizes (picture text): slow (~5-8 s/page over this link); measure before deciding.
7. (dropped 2026-11-27, Taki: "delete Hello Mark, it's not gonna work") the put-on greeting.
8. R1 ring when it arrives. Taki's Nokia RM-1037 = Nokia 130 (Series 30+ feature phone): can't be a controller
   (no apps, no HID, no Wi-Fi). Alternatives offered: the phone's Remote tab, the ring, a Bluetooth page-turner.
   R1 ring when it arrives (Ghost already treats it like the touchpad).
9. SideStore (the free Apple ID install expires every 7 days: rerun `xtool dev`).

### Boss AI pop-up + previews + full Claude view: Ghost OS 0.18.0, Ghost PC 0.6.0 (2026-11-27 late night)
- BOSS AI (BossAI.swift + Lens "boss pop-up"): HOLD anywhere except inside a Claude conversation (there hold = talk
  to Claude, Taki's wish) → a GHOST panel over the CURRENT screen (drawn into that layout's text area: home body,
  full text, split left; no page switch) and listening at once; release → sent 1.2 s later. In the panel: hold = speak,
  tap = glasses keyboard (TYPE ON PHONE inside), swipe = scroll, double tap = close. ChatGPT (phone key, model from
  Settings) gets the question + the lens text under the panel + context (time, weather, calendar, batteries,
  settings, documents, open document's markers, chats, computers, Claude sessions + TradingBuddy of online PCs) and
  tools: open_screen / open_document / open_chatgpt_chat / open_claude_session / open_trading / jump_to_marker /
  set_setting. With actions it goes there and closes; otherwise the answer stays in the panel. It can NOT send prompts
  to Claude (on purpose: misheard voice + bypass permissions). Hold in a document no longer opens the >> menu (ask the
  boss "go to <marker>"). NOT tested on the glasses yet.
- Claude view: Ghost PC 0.5.1 sends every step: "▸ Tool: description" + "$ full command" / file path, and the OUTPUT
  ("result", last 15 lines / 1500 chars, ✗ when it failed). Steps are separate messages now (merged ones never reached
  the phone because it only fetches new messages). Phone polls every 1 s. Real time = per finished step.
- Preview 1:1 (LensPreview.swift): the Remote tab shows what the lens shows (from the exact elements sent); the phone
  also POSTs frames to online Ghost PCs (/lens, ≤2/s, pictures only when changed or every 30 s) and the Ghost PC window
  draws them (LensView.cs). Font differs (system / Segoe UI), positions and line breaks are real.
- WINDOWS RESTART BROKE THE iPHONE INSTALL: WSL's vEthernet adapter gets a new id at boot, and the old firewall rule
  "WSL" was bound to the old one → WSL couldn't reach the usbmuxd port proxy (172.25.240.1:27015). Fixed for good with
  a port rule: "WSL iPhone relay (usbmuxd 27015)", inbound TCP 27015 from 172.16.0.0/12. Check: in WSL
  `bash -c "</dev/tcp/$(ip route list default | awk '{print $3}')/27015"`.
- Nokia side project parked (C:\Claude\NokiaRE\README.md): firmware read out, boot ROM locked, kamakiri tries pending.

### 0.19.x – 0.20.0 (2026-11-27 night)
- Triple tap does NOT exist on the G2: three fast taps arrive as ONE double_tap (log). Boss AI = two double taps within
  1 s (or tap + double tap): the first one's effect is undone (Snapshot/restore in Lens), no delay on normal taps.
- Hold in a document = CHAPTERS (">>" markers, else headings). In Scroll mode it stays in the touch box (≤8 lines, no
  page rebuild) → instant (0.19.2). Hold elsewhere = boss with the mic; hold in a Claude chat = talk to Claude.
- Renamed to GhostProject (phone display name + PC exe GhostProject.exe, Desktop shortcut), skull icon
  (native/Icon.png 1024 + xtool.yml iconPath + Info.plist CFBundleIcons; pc/GhostPC/GhostProject.ico). Bundle id and
  %APPDATA%\GhostPC kept (data, pairing).
- Even app sharing (0.20.0): Glasses / Remote tab "Release glasses (for the Even app)" = disconnect + no reconnecting
  (settings.released, also after restarts; a reconnect while released is dropped) / "Take glasses back" = connect now.
  Whether the Even app connects WITHOUT "forget" in iOS Bluetooth: NOT tested yet.
- Live conversation assistant: Taki decided against it ("our voice recognition wasn't good enough"); he'll use Even AI.

### Plan.txt round: Ghost OS 0.21.0 – 0.22.0, Ghost PC 0.7.0 (2026-11-27 night)
- TradingBuddy page 2/2 (swipe on the trading screen): NEWS TODAY (port of TradingBuddy calendarToday: High + Medium
  of every currency + today's bank holidays, from <data>\news.json; "!!" High, "!" Medium, "· " = already past) and
  the EVAL panel per account (Ghost PC EvalModule.cs = port of calcFundedStats; journal DB read via Windows'
  winsqlite3.dll on a temp copy; settings.json tj_funded_configs / tj_payouts / tj_tradovate_accounts): TO PASS $x /
  PASSED / BLOWN / FUNDED, DD left, daily loss left, best day / consistency limit. Checked against Taki's data
  (Daily 16 passed $3,023.50 vs $3,000). Page 1 no longer has the NEWS row (Taki).
- ChatGPT = Ghost: 4 taps opens the GHOST panel (hold = speak, tap = keyboard); every Ghost conversation is saved as a
  ChatGPT chat "Ghost: <question>" (Library.recordGhost) and gets its earlier turns as context. ChatGPT list has
  "+ NEW CHAT"; in a chat tap = keyboard (TYPE ON PHONE inside), hold = voice; plain messages (no tools).
- HOLD never calls the AI any more. Keyboard everywhere = glasses keyboard first, TYPE ON PHONE inside, hold = voice.
- Plan.txt still to do: auto display off + timer (Settings), font size (picture text, measure first),
  ChatGPT FILE attachments on the phone (photos exist), later camera control.
- Plan.txt contains Taki's OpenAI key in plain text: told him to move it to the app, delete it from the file and
  rotate it. Never copy it anywhere.

### 0.23.0 – 0.25.0 (2026-11-28)
- Documents: TEXT SIZE in the chapters menu: Normal (glasses font) + picture sizes Big..Nano (400x200 picture in the
  middle: the G2 takes max 4 pictures of max 200x100; ~40 KB per page → several seconds per page turn; Taki: "slow
  as fuck" → he reads in Normal). There is NO font size in the G2 protocol: one built-in font (file type irrelevant).
- READING layout (0.24.0): documents in Normal = ONE text box over the whole lens, 10 lines x 556 px, no title/time,
  page number only at the end of the last line when it fits. Menus / Ghost panel draw into the same box.
- 0.25.0: chapters menu no longer stays in the Scroll-mode touch box (the glasses animate that box on every swipe →
  the list jumped). In Scroll mode it costs one page switch; Pages mode is instant.
- Auto display off (Settings on the lens): OFF / 10 s / 30 s / 1 min / 5 min without a touch → .off layout (one blank
  box, one page reset); the next touch only wakes. Not while a prompt is being written.
- ChatGPT file attachments (phone 📎): PDF / txt / md → ChatFile(name, text ≤ 60 000 chars) on the Turn; sent with
  the message (last 6 messages; older = names only); glasses show "YOU (1 file)".

### 0.25.1: auto display off never triggers in documents (Taki: "in documents it is always on").

## PLAN FOR 2026-11-29 (from Taki's Plan.txt, refreshed 2026-11-28). Done already: keyboard, photos+files, AI companion.
0. SideStore TRIED 2026-11-28 and PARKED: installed via iloader 2.4.2 (C:\Claude\EvenRealitiesG2\SideStore, with
   GhostProject-0.25.1.ipa), but SideStore's Apple ID sign-in fails (PTM/TK HTTP 400, then "Invalid server response:
   unparseable format") even after the GitHub #1755/#1772 anisette workarounds. Known Apple-side breakage since 2026-11-20.
   Also: SideStore installs need Wi-Fi ("no Wi-Fi interface satisfied"); LocalDevVPN and Tailscale can't both be on.
   Until fixed: reinstall with the cable (`xtool dev`) at least weekly, or Taki buys the $99 developer account.
   (old line) FIRST: SideStore (Taki: yes, 2026-11-28) so GhostProject re-signs itself (free Apple ID: 7 days, max 3
   sideloaded apps incl. SideStore). Last xtool install 2026-11-28 → expires ~2026-12-05.
   Open question from Taki: a TradingBuddy iPhone app (data via Ghost PC over Tailscale; maybe a tab in GhostProject).
1. TO-DO LIST app (Apps → To-do): items on the phone (also editable in the phone app), on the lens a list with
   tap = done/undone. Add by the universal keyboard (glasses keyboard → TYPE ON PHONE, hold = voice dictation) and by
   the 4-tap Ghost AI (new tool add_todo / complete_todo, e.g. "put milk on my to-do list"). Easy.
2. MAPS with a route + minimap: Google Maps / Apple Maps do NOT let other apps read their active route (no API). So:
   our own navigation with Apple MapKit on the phone (MKDirections: walking / transit / driving), destination typed or
   said in GhostProject (or the Ghost AI), live GPS (location permission), on the lens: next turn + distance in text
   (instant) and a small minimap picture (≤200x100, refreshed every ~10-20 s; pictures are slow over Bluetooth).
   Medium-big. Ask Taki: walking/transit first?
3. BKK / BudapestGO: BudapestGO has no public app API, but BKK's FUTÁR open data does (OpenTripPlanner trip planning,
   real-time departures; needs a free BKK API key Taki registers at opendata.bkk.hu). On the lens: the trip as steps
   (walk to X → M2 from Y at 14:03, 3 stops → ...), live next departures at the stop, then the walking part via #2.
   Medium-big; needs the key first.
4. YouTube Music control from the glasses while away with AirPods: NOT possible from an iPhone app — iOS gives apps
   no control over another app's playback (only Apple Music via MPMusicPlayerController; Spotify has its own API).
   Options to offer: (a) if he switches to Spotify → full control (play/pause/next, now playing on the lens) via the
   Spotify iOS SDK / Web API; (b) YouTube Music playing on the PC → Ghost PC media keys over Tailscale (only at home
   PC); (c) the AirPods' own controls. Tell him straight before building anything.
   → 2026-11-28 Taki: stays on YouTube Music. Away from home it cannot be controlled (told him). Only option to
     build: control YouTube Music playing ON THE PC via Ghost PC (media keys + now playing), if he wants it.
5. Later: camera control.

### 0.26.0 (2026-11-28): To-do + Route (maps + BKK)
- TO-DO (Todos.swift, todos.json): lens Apps → To-do: + ADD (keyboard), "[  ] / [x]" tap = toggle, CLEAR DONE,
  hold = add by voice (release = saved). Phone: To-do tab. Ghost tools add_todo / complete_todo; list in its context.
- ROUTE (Route.swift, Navigator): Apps → Route: CONTINUE (running) / + NEW ROUTE (keyboard or hold = voice) / recent.
  Search = Apple MKLocalSearch near you. Then WALK / CAR = Apple MKDirections (turn by turn); BKK = FUTÁR plan-trip
  (https://futar.bkk.hu/api/query/v1/ws/otp/api/where/plan-trip.json, mode TRANSIT,WALK; key = Keychain "bkk", phone
  Settings → BKK); BIKE = the same BKK planner with mode BICYCLE (Apple has no bike routes).
  NAV layout: head "→ DEST clock", left = step + "IN 120 M" + THEN, right = 200x100 minimap (route line, next point
  ring, you; north up, ~3 m/px, own drawing, no map tiles; new picture at most every 10 s) + STEP n/N, left, ARRIVE.
  Steps advance by GPS (radius 20 m walk, 40 car, 60 at a stop, 120 to get off; metro underground = swipe down).
  Swipe = steps, hold = End route, 2x tap = leave (keeps running). Background location (UIBackgroundModes location).
  Ghost tool start_route(destination, mode walk|transit|bike|drive).
- Google Maps: not used. Its app gives no route to other apps; Google's Routes API needs a Google Cloud key with
  billing (card). Offered to Taki as an option.
- Phone tabs now: Remote, Documents, ChatGPT, To-do, Settings (Glasses tab moved into Settings → "Glasses, lens & log").
- NOT yet verified: the BKK answer format (parsed from the official OpenAPI spec, not a live call), GPS step
  advancing outdoors, minimap readability on the lens.

## NEXT (Taki, 2026-11-28 evening, before leaving)
1. DONE 0.26.1: Route screens never go blank (Taki chose A). Was: UNCLEAR which way: (a) the lens should
   NEVER go blank during a route (like documents), or (b) auto display off should work there too (it already does:
   only documents are exempt). ASK him first; my guess is (a) for a running route (nav screen).
2. Choose the road: CAR / WALK → MKDirections.requestsAlternateRoutes = true → a list before starting, e.g.
   "18 MIN · 7.2 KM · via Andrássy út" (route.name = main road), then start the chosen one. BKK already lists up to 4
   trips; BIKE (BKK BICYCLE) could ask numItineraries 3 too.
3. Offered, not yet answered: automatic rerouting (> ~50 m off the route → plan again) + live arrival time.
4. Waiting on Taki's tests of 0.26.0: BKK trip (real key), GPS steps outside, minimap readability, car route.
5. Later: Google Routes API as an option (needs his Google Cloud key with billing), TradingBuddy phone app idea,
   camera control. Install expires ~7 days after the last `xtool dev` (SideStore parked).

### 0.26.1: Route stays on; waking from auto display off
- Route screens (route, results, mode, BKK options, nav) are exempt from auto display off, like documents.
- Taki: once the lens went blank, only the phone app woke it. Now ANY glasses event (incl. foreground_enter,
  long_press_release) wakes it, and every event while asleep is logged ("lens: asleep, got X → waking").
  If it still fails: read the phone log (Settings → Glasses, lens & log). Nothing logged = the glasses send no touch
  events to a blank page (then: keep one invisible character on the off page, or don't reset the page at all).
- 0.26.2: CAUSE FOUND (Taki's log): the separate empty "off" page made the G2 close Ghost's page (`system_exit`),
  then touches went to the glasses' system. Now display off = the SAME page, text boxes emptied (border 0), pictures
  black (Lens.blanked), text updates only, no page reset. Touch → wakes. (Layout .off is no longer used.)
- 0.26.3: after a wake the off-timer counts from ~5 s later (pictures redraw) and the lens stays on >= 15 s.
  OPEN: the home frame border stays visible when off (a restyle rebuild doesn't erase pixels; only a page close does).
  Options asked: (A) drop the frame border on home screens, (B) off = page close + a new page with one tiny dot (risk: system_exit again).
- 0.26.4: Taki chose B. Sleep mode = page reset into layout .off: ONE small text box top right (488,4,88x40) with the
  clock, updated once a minute. Any touch wakes (reset back). If the G2 still sends system_exit on that page, the
  fallback is the 0.26.2 way (same page blanked, frame edge stays). Lens.blanked kept for that.

### 0.27.0 (2026-11-28): Route redone (Taki's layout + phone planner)
- PHONE Route tab (RoutePlanner.swift): search → whole route on an Apple map, alternatives grey (tap one in the card),
  long-press the map = "via" pin (walk/car; route = one MKDirections request per part, joined), tap pin = remove,
  Walk / Car / Bike / BKK, "Start on glasses" (Lens.openNav). Running route banner with End.
  Tabs: Route, Documents, ChatGPT, To-do, Settings. Remote moved into Settings → "Remote & lens preview".
  (The Apple Maps APP can't hand a chosen route to other apps; told Taki.)
- LENS nav layout (Taki): top left EMPTY; top right minimap 200x160 at x 376 (2 picture tiles) + "km LEFT / ARRIVE
  hh:mm / clock" under it; bottom left the turn arrow picture 96x96 + distance (or "M2  14:08") and street. No head,
  no "HOLD: END" hint (hold still opens End route).
- Arrows (NavTurn): Apple = no turn type → angle between ~20 m before and after the corner + words (roundabout + exit
  number, keep left/right, U-turn; EN + HU). BKK = relativeDirection. Board (line box) / get off / arrive icons.
  Apple steps now point at the step's START (the maneuver point); BKK walk steps at their own point (both were off by
  one before). Board step: advances once you're >200 m from the stop after being near it (you're on board).
- Minimap: heading-up (GPS course while moving), streets from OpenStreetMap (Overpass, along the WHOLE route once at
  start, ~20-30 s, 2 servers, retry after 60 s; only the route line is sent), streets grey by rank, route white 5 px,
  next point ring, you = arrow at 68% height; walk 2.5 m/px, car 5 m/px; new picture max every 4 s.
- NOT verified on hardware: arrow/minimap look on the lens, picture speed, GPS course, BKK answer parsing.
- 0.27.1: Start on glasses wakes the lens (it was asleep on Welcome). Auto display off ONLY on Welcome (Taki: in any
  app it stays on). Walk/car: if Apple gives < 3 routes, Ghost adds alternatives via a point left/right of the
  middle (18% of the distance, 250 m - 3 km), dropped if within 4% of another or > 1.4x the best time.

### 0.27.2 (2026-11-28)
Taki: "is this displaying the actual roads apple maps would display? I can't zoom… it doesn't recognise the zoom".
- Phone Route map: the LongPress+Drag(minDistance 0) simultaneousGesture blocked pinch zoom → removed. Via pins now:
  "+ Via" button in the card, then ONE tap on the map (onTapGesture + MapReader). Pins still removed by tapping them.
- Ghost-made alternatives (offset-point detours, 0.27.1) are labelled "(extra)" so Taki can tell them from Apple's own.

### 0.27.3 (2026-11-28)
Taki: lens minimap shows only the route line, no streets. Log had NO street lines (the loader was silent).
Tested from the PC: overpass-api.de → 502 at once; maps.mail.ru → 200 in 13 s (short stretch); private.coffee and
kumi.systems timed out. A whole-route query (60 points, ~10 km) likely exceeded the 75 s timeout.
- Streets now load in ~2 km pieces along the route, nearest first, mail.ru first, then overpass-api.de and kumi.
  Each piece is logged ("streets: piece i/n host N ways, s" or the error); a failed piece retries after 1 min.
- Brighter/thicker street lines (4-bit lens: 0.38 grey at 1 px vanished); the route has a black edge on top.

### 0.27.4 (2026-11-28)
Taki: car routes "don't use autópálya" and go against one-way streets. Apple's .automobile routing respects both, so
the causes were ours: (1) the 0.27.1 "(extra)" detours forced the car through a point 18% of the trip sideways
(off the motorway, U-turns at that point); (2) the planner always opened on WALK (walking ignores one-ways, no motorway).
- Extra detour alternatives now WALK only; car shows only Apple's own alternatives.
- The planner remembers the last mode (UserDefaults "routeMode") and shows a WALKING / CAR / BIKE / BKK badge.
- Via pins still force the route through the pin (a car may turn back there).

### 0.28.0 (2026-11-29)
Taki: "set from where to where; from = my current location automatically, but I can change it".
- Phone Route tab: two boxes, "From: My location" (empty = GPS) and "Where to?". Typing in From searches; the result
  list starts with "My location"; ✕ in From goes back to my location. Green marker for a chosen start.
- `Navigator.appleCandidates(..., origin:)` and `planTransit(..., origin:)` (nil = current location; BKK fromPlace
  uses the place name + coordinate). Glasses-side planning still always starts from the current location.
- Starting a route from another place: the lens still guides from the real GPS position (card says so).

### 0.28.1 (2026-11-29): automatic new route when off the route
Taki tested routes outside: "really helpful… map, timing, refresh, everything was perfect". Only problem: leaving the
route froze the turn and nothing recalculated.
- `checkOffRoute` (Route.swift): distance to the route line; > 35 m walk / 50 m car (or 1.5x GPS accuracy, max 100 m,
  fixes worse than 65 m ignored) for 6 s → new route from here (Apple for walk/car, BKK planner for bike), at most
  every 20 s. Lens shows "NEW ROUTE..." meanwhile. Not for BKK trips. Via pins are dropped on a new route.
  Streets already downloaded are kept (OSM way ids deduped). Logged as "route: off the route / new route".
- SETUP.md (repo root): how to set up another Windows PC (Ghost PC, optional iPhone build, updating with git pull).

### 0.28.2 + Ghost PC 0.8.0 (2026-11-29)
- Ghost PC self-update (Updater.cs, Taki: "if I update on PC, will the laptop get it?"): 20 s after start + every 6 h +
  "Check for updates now": git fetch (GIT_TERMINAL_PROMPT=0); new commits, clean tree, no local commits → pull --ff-only;
  pc/GhostPC changed → %APPDATA%\GhostPC\update.cmd waits for the PID to exit, dotnet build -c Release, starts the exe.
  Only when the exe runs from <repo>\pc\GhostPC\bin. Log %APPDATA%\GhostPC\update.log. The dev laptop usually shows
  "files edited on this PC" while Claude works (by design).
- Ring battery on Welcome (Taki): fork tag ghost.11 adds `sdk.ring` (controllerConnected + controllerBatteryLevel from
  the SDK's R1 controller). GlassesInfo.ringConnected/ringBattery; Welcome row 3 = "PHONE 80%   RING 60%" when connected.
  NOT verified: whether the SDK connects the R1 for Ghost (it connects when the glasses report controllerMacAddress).
- Repo: github.com/Taky01201/Ghost-G2 (PRIVATE).

### 0.28.3 (2026-11-29 night)
- Taki: "my iPhone always displays that a route is going". Cause: locationManagerDidChangeAuthorization (fires at
  every app start) called startLocation() = GPS + background updates + blue indicator all day. Now: GPS only while
  needed: planning = 2 min, foreground only (planningUntil); a running route = background until ended or 60 s after
  arriving (arrivedAt); Route tab onDisappear stops it when no route; a 30 s timer turns idle GPS off.
- Ring: log said "G2: connectController - invalid MAC format:" → Ghost never connected the R1 (the SDK only links it
  after the app connects the ring itself: R1.swift markConnected sets controllerMacAddress, then G2 RING_CONNECT_INFO).
  Settings → R1 ring: Connect ring = sdk.scan(model: .r1) → sdk.connect(to:) (controller path, keeps the glasses);
  status + battery from sdk.ring. The SDK remembers it as default controller (auto-reconnect). Not tested with the ring.
- Rerouting (0.28.1) not tried yet: today's log has no route at all.

### 0.29.0 (2026-11-29 night): REDESIGN (phone)
Taki approved the mockup https://claude.ai/artifact/NQityGai5tNqppDd3r3Kbn (v2 grey screens): dark, "matrix/hacker",
the binary skull faint behind everything, GREY (not green, not white), monospace, square 1 px borders, amber = warnings.
- Theme.swift (Ghost colours/fonts, GhostBackground = skull + scanlines, GhostPanel, GhostLabel, GhostButtonStyle,
  .ghostList()), SkullArt.swift (360 px grey JPEG as base64, no resource bundle needed).
- Shell.swift: ContentView = ONE NavigationStack + burger menu (GhostMenu) with the apps: Home, Documents, ChatGPT,
  To-do, Route, Claude, Trading, File transfer (SOON), System. Gear (top right) = AppSettings per app: Documents
  (reading mode, text size), ChatGPT (key, model, check), Route (BKK key), Claude (voice language).
  HomeApp: tiles (glasses, ring, PC, phone), live lens mirror (stays green), quick buttons, log tail.
  SystemApp: glasses, ring, computers/pairing, lens (display off, notifications, remote), debug (log).
  ClaudeApp / TradingApp: status only (full views stay on the glasses). TransferApp: "MODULE NOT LOADED".
- PhoneViews: TabView, GlassesTab and SettingsTab removed; Documents/ChatGPT/To-do lost their own NavigationStack.
- Welcome shows RING only with a real number (the glasses don't pass the ring battery; phone-side R1 link unfinished).

### Ghost PC 0.9.0 (2026-11-29 night): REDESIGN (PC), same look as the phone 0.29.0
- Theme.cs (colours, Cascadia Mono/Consolas, GhostPage = bg + skull bottom right + scanlines, Card, NavItem, dark
  title bar via DWM), skull = icon-source.png as EmbeddedResource "skull.png".
- Program.cs MainForm: left menu (≡ collapses it) Home, Documents, ChatGPT, To-do, Claude, Trading, Tailscale,
  File transfer (SOON), System; node/IP/listening status at the bottom. Pages.cs:
  Home (lens mirror, pairing code, Tailscale card, updates + CHECK NOW, module tiles, activity log),
  Tailscale (TailscaleInfo.cs: `tailscale status --json` read only; this node / Ghost server / Tailscale cards;
  device table with online/offline, Ghost column: PC = answers :7777 (401 ok), iPhone = talked to us <15 s
  (GhostServer.SeenIps); PING = `tailscale ping -c 1`), Claude (sessions list), Trading (accounts, read only),
  Documents/ChatGPT/To-do = "LIVES ON YOUR IPHONE", File transfer = MODULE NOT LOADED, System (name, autostart,
  forget phones, update log, quit, debug).
- Activity.cs: in-memory log (server start, /pair, /claude/*, /files/list, phones connect/leave, updater lines).
- Verified on the laptop with screenshots: Home, Tailscale (real tailnet: Boss, iPhone, THE-KING), PING works.

### Ghost PC 0.9.1 (2026-11-29 night): full screen
Taki: "make the windows app fullscreen". Window is Sizable + maximize (remembered: GhostConfig.Maximized), F11 =
true full screen (frameless, over the taskbar), Esc/F11 back. Every page has Relayout()/OnResize: Home = lens as
big as fits (2:1, PictureBox Zoom) + right cards + tiles + log to the bottom (more log lines when taller);
Tailscale = cards/columns scale, up to 16 rows, ping log at the bottom; Claude/Trading/Info pages stretch.
Verified on the laptop (1920x1200): maximized Home, F11 full-screen Tailscale.

### Ghost PC 0.10.0 + GhostProject 0.30.0 (2026-11-29 night): bigger text, Documents / ChatGPT / To-do on the PC
- Taki: "text is small af". Cause: pixel fonts ignored Windows' 150% scaling. Now T.S = screen DPI x TextSize
  (System → NORMAL / LARGE / EXTRA LARGE, restart via %APPDATA%\GhostPC\restart.cmd), capped so the window fits
  the screen; every font/position goes through T.Sc(). On the laptop S = 1.5.
- Taki: "why does it say it lives on your phone, can't I do the same from PC?" → PC sync (Sync.cs + PhonePages.cs on
  the PC, PcSync.swift on the phone). The iPhone stays the owner and the only place with the OpenAI key:
  phone → POST /sync/state {docs, convos (last 40, last 60 turns, image counts only), todos} on every change
  (debounced 1.5 s), when a PC comes online, or when /hello says needState. PC actions → command queue (memory);
  /hello pending > 0 → phone GET /sync/commands → runs doc.add (base64 file → temp → importFiles), doc.remove,
  chat.send (files → ChatFile.read; library.send), chat.remove, todo.add/toggle/remove/clearDone → POST /sync/done.
  PC pages: Documents (UPLOAD FILE, REMOVE), ChatGPT (list, transcript, ATTACH, SEND, Ctrl+Enter), To-do.
  Verified: PC side with a stand-in phone (state → pages filled; to-do toggle queued → fetched → done).
  NOT verified with the real phone yet (app was closed by the install).

### 0.31.0 (2026-11-30): Timer + Reminders (Timers.swift, PhoneTimers.swift)
Taki: "ask ChatGPT to set a timer for 20 min … in sleep mode under the time it displays that timer" + "an alarm to 2pm
for the gym, a message I can see whether the glasses are asleep or not".
- Timer (one at a time) + one-shot alarms (next time it's hh:mm), saved in timers.json. Each one is ALSO scheduled as an
  iPhone notification ahead (ids ghost-timer / ghost-alarm-<id>; shown as a banner even when the app is open), so it
  arrives when Ghost OS is suspended (the glasses show iPhone notifications).
- Lens: Apps → Timer (presets 1-90 min, hold = say "25 minutes") / Alarms (+ ADD keyboard, hold = say "2pm gym",
  tap an alarm = delete). Welcome line 4 = "TIMER 19:42 … ALARM 14:00 GYM". Sleep page: box now 472,4 104x72,
  clock + "T-19:42" under it, a text update per second while a timer runs. Timer / Alarms screens may sleep too.
- Ringing (Timers.check every 1 s): lens wakes, FULL layout alert (head = TIMER DONE / ALARM 14:00, text, TAP: OK),
  any tap/swipe dismisses. More than 2 min late (app was suspended) = no lens alert, the notification already went.
- Ghost tools: set_timer(minutes, label) / stop_timer / set_alarm(time HH:mm, label) / cancel_alarm(which);
  open_screen timer / alarms; timer + alarms in its context. Plain ChatGPT chats still have no tools.
- Phone: burger menu Timer / Alarms (badge = countdown / next alarm).
- Verified: `xtool dev build` compiles; parsers tested with swift in WSL. NOT tested on the phone / G2: per-second
  updates on the sleep page, whether the 1 s timer keeps running while the phone is locked, lens alert, notifications.
- Same day, later (Taki: "another app called reminders … every day, week, month … ask ChatGPT: set an alarm for 2pm for
  gym"): Alarms became REMINDERS (code still says alarm). `GhostAlarm.repeats` nil / day / weekdays / week / month;
  repeating ones are iOS repeating calendar notifications (weekdays = 5, ids ghost-alarm-<id>-wd2..6) and `at` moves on
  after ringing (`step`). Phone page: date + time + Repeat picker. Lens voice/keyboard parse "every day", "weekdays",
  "every monday", "tomorrow", "friday", "monthly" (+ Hungarian). Ghost tools set_reminder(time, date, repeat, label) /
  cancel_reminder. ChatGPT CHATS now have tools too (Timers.chatTools / runTool: set_timer, stop_timer, set_reminder,
  cancel_reminder, list_reminders; the system prompt gets the current time). Parsers + step tested with swift in WSL;
  installed on the iPhone. NOT tested yet: real notifications, the ChatGPT tool calls with the real model, the lens.

### 0.31.1 (2026-11-30): documents (Taki: "the tap to jump to the next marker, remove that", "still pages even if I'm in
scroll mode", "every time I scroll through a page, I completely lose where I was")
- Tap in a document does nothing now (swipes move, hold = chapters, double tap = back). Chats keep tap = follow-up.
- Scroll mode ignores the picture text sizes (`picturePx` = nil): the glasses can only scroll their own font, so a small
  size + Scroll fell back to picture PAGES. The size stays for Pages; the chapters menu says "(PAGES ONLY)".
- Scroll parts overlap by a whole screen: the next part starts with exactly the lines on the lens (min +3 lines), so
  loading it doesn't jump; the saved place = the top of what's shown. Up = one screen back (old top line stays in view).
  The SDK can't set the glasses' scroll position, so a new part always shows from its top.
- Built + installed on the iPhone. NOT tested on the G2 yet.

### 0.31.2 (2026-11-30): connection drops after the phone sits untouched (Taki: "sometimes it comes back, sometimes not")
- Log (afcclient --container XTL-8T6ZQNBGKQ.com.taky.ghostos get /Documents/ghost-log.txt): real BLE drops ("Disconnected
  RIGHT: The connection has timed out") were re-joined by the SDK within ~2 s. The ones that never came back: the log
  just STOPS while connected (21:15:31 → next line "app start" 21:37) and no crash report = iOS closed Ghost OS in
  the background; nothing relaunched it until Taki opened it.
- Fix: SDK fork tag 3.5.0-dev.1545.ghost.12 = CoreBluetooth state restoration for the G2 central (restore id
  "ghost.g2.central" + willRestoreState, logs "G2: restored by iOS after a background close"). iOS keeps the
  connection and relaunches the app in the background on the glasses' next message; App init → autoReconnect.
  Does NOT help after a swipe-away (force quit) from the app switcher: iOS never relaunches those.
- Built + installed. NOT seen working yet: look for "restored by iOS" in the log after the next long idle.
