# Ghost

Taki's own app for the **Even Realities G2** glasses and **R1** ring, built on Even's official
**Even Hub** platform. Even's built-in features (Conversate, Translate, Teleprompt, Navigate,
notifications) keep working; Ghost is one more app in the glasses menu.

```
G2 glasses ──Bluetooth── iPhone: Even app ─ Ghost (web view, screens only)
                                               │  HTTPS over Tailscale (private)
                                               ▼
                                     Your PC: Ghost brain
                                     (OpenAI key, ChatGPT, local logs)
```

- `app/`: the Even Hub app (Vite + TypeScript). Draws the screens, reads the touchpad and the ring.
- `brain/`: one Node file that runs on your PC. Holds the OpenAI key, calls ChatGPT, logs every
  question and answer to `brain/data/` on your PC.

## What works now (0.3.0)

- **Documents**: add .pdf, .txt and .md files on the phone page; read them on the glasses **page by
  page**: swipe down or tap = next page, swipe up = previous page, long press = contents (go to any
  page in a few steps, headings, PDF pages, 25/50/75%), double tap = back. Your page is remembered. Works without the PC: the text is read on the phone and stays there.
  PDFs need real text (scanned pages are pictures and have none).
- Home menu, quick bar (long press anywhere), back (double tap), exit confirmation on the home screen.
- **Ask AI**: ready-made questions, or type with the touchpad/ring keyboard (letter groups +
  word suggestions). Answers scroll line by line; tap for a follow-up question.
- **Recent answers**, **Shopping list** (tick items on the glasses, add them on the phone),
  **Status** (is the brain reachable, which model, last input device).
- Phone page inside the Even app: ask from the phone, shopping list, ready-made questions, settings.
- Every control works from the **glasses touchpad** and the **R1 ring** (same gestures).

## Controls

| Gesture (touchpad or R1) | Does |
|---|---|
| Swipe up / down | Move the highlight, scroll an answer |
| Tap | Select; in an answer: ask a follow-up |
| Double tap | Back; while typing: delete a letter; on Home: exit |
| Long press | Quick bar; while typing: Send / Clear / Cancel |

## Set it up on your PC (Windows)

1. Install **Node.js 22 LTS** from nodejs.org.
2. Brain:
   ```bash
   cd brain
   copy .env.example .env
   ```
   Edit `brain/.env`: set `GHOST_KEY` (any long random password) and `OPENAI_API_KEY`
   (platform.openai.com; set a monthly spending limit there). Then:
   ```bash
   node server.mjs
   ```
3. **Tailscale** on the PC and the iPhone (same account). Publish the brain to your own devices only:
   ```bash
   tailscale serve --bg 8787
   ```
   It prints an address like `https://your-pc.your-tailnet.ts.net`. Put that address in
   `app/app.json` → `network` → `whitelist`, and on the Ghost phone page with the `GHOST_KEY`.
4. App, for testing on the glasses with live reload:
   ```bash
   cd app
   npm install
   npm run dev
   npm run qr
   ```
   In the Even app: Even Hub tab → developer mode → Scan QR.
5. Without glasses: `npm run simulate` (Even's simulator; keyboard shortcuts stand in for the touchpad).

To install it for good (no PC needed for the app itself): `npm run pack`, then upload the `.ehpk`
as a private build with Even's CLI (`evenhub login`, `evenhub create`) and install it from the Even app.

## Privacy

- The OpenAI key stays on the PC. The app only knows the brain's address and access key.
- ChatGPT gets a question only when you send one. Logs are files on your PC (`brain/data/`).
- The brain listens only on the PC itself; Tailscale makes it reachable from your own devices only.
