# Ghost

Taki's own app for the **Even Realities G2** glasses and **R1** ring, built on Even's official
**Even Hub** platform. Even's built-in features (Conversate, Translate, Teleprompt, Navigate,
notifications) keep working; Ghost is one more app in the glasses menu.

```
G2 glasses ──Bluetooth── iPhone: Even app ─ Ghost (web view: screens + phone page)
                                               │  HTTPS, only when you press Send
                                               ▼
                                         OpenAI (ChatGPT)
```

- `app/`: the Even Hub app (Vite + TypeScript). Draws the screens, reads the touchpad and the ring,
  and the phone page inside the Even app.
- `brain/`: an optional Node server for your PC (not used by the app right now; kept for later).

## What works now (0.4.1)

- **Documents**: add .pdf, .txt and .md files on the phone page; read them on the glasses **page by
  page**: swipe down or tap = next page, swipe up = previous page, long press = contents (go to any
  page in a few steps, headings, PDF pages, 25/50/75%), double tap = back. Your page is remembered. Works without the PC: the text is read on the phone and stays there.
  PDFs need real text (scanned pages are pictures and have none).
- Home menu, quick bar (long press anywhere), back (double tap), exit confirmation on the home screen.
- **ChatGPT**: chat with ChatGPT on the Ghost phone page; every conversation is on the glasses under
  ChatGPT, page by page with YOU / CHATGPT labels, opening at the newest message and following new ones.
  You can also ask from the glasses (ready-made questions or the touchpad/ring keyboard) and tap for a
  follow-up. **Photo** button: take a picture (or pick one) and ask about it. Needs your own OpenAI API key (phone page → ChatGPT settings). Chats are saved on the phone.
- **Shopping list** (tick items on the glasses, add them on the phone), **Status** (ChatGPT key/model
  check, last input device).
- Phone page inside the Even app: ChatGPT chat, documents, shopping list, ready-made questions, settings.
- Every control works from the **glasses touchpad** and the **R1 ring** (same gestures).

## Controls

| Gesture (touchpad or R1) | Does |
|---|---|
| Swipe up / down | Move the highlight, scroll an answer |
| Tap | Select; in an answer: ask a follow-up |
| Double tap | Back; while typing: delete a letter; on Home: exit |
| Long press | Quick bar; while typing: Send / Clear / Cancel |

## Set it up (Windows PC as the workshop)

1. Install **Node.js 22 LTS** from nodejs.org.
2. App, for testing on the glasses with live reload:
   ```bash
   cd app
   npm install
   npm run dev
   npm run qr
   ```
   In the Even app: Even Hub tab → developer mode → Scan QR.
3. On the Ghost phone page → ChatGPT settings: paste your OpenAI API key (platform.openai.com → API keys;
   set a monthly spending limit there).
4. Install it for good (no QR, survives the phone locking), in `app`:
   ```bash
   npm run pack
   npx evenhub login
   npx evenhub create ghost.ehpk --name "Ghost" --tagline "My reader for the G2" --icon icon.png
   ```
   Then add yourself as a tester (`npx evenhub testers add <email>`), `npx evenhub promote <version> --to beta`,
   and install it from the Even app.

## Privacy

- The OpenAI key is saved only on your phone (in the Even app's storage for Ghost).
- ChatGPT gets a message only when you press Send. Conversations and documents stay on the phone.
