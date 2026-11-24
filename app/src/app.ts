// Ghost: the screens and what each action does on them.
// Controls (same for the arm touchpad and the R1 ring):
//   swipe up/down = move / scroll   tap = select   double tap = back   long press = quick bar
import type { Action, Source } from './input'
import { BODY_LINES, INNER_W, Ui, headLine, listBody, wrapBody } from './ui'
import { Brain, type BrainSettings, type Turn } from './brain'
import { Store } from './store'
import { fit, tail } from './glyph'
import { docStore, layout, parseMarkdown, type Doc } from './docs'

export const VERSION = '0.2.0'

interface Screen {
  render(): { head: string; body: string; resetScroll?: boolean }
  on(action: Action): void
  /** Optional: own long-press behaviour (otherwise the quick bar opens). */
  hold?(): void
}

export interface ShopItem { text: string; done: boolean }
export interface Chat { q: string; a: string; at: number }
export interface Settings { step: number; scroll: 'smooth' | 'lines' }

const clock = () => {
  const d = new Date()
  return String(d.getHours()).padStart(2, '0') + ':' + String(d.getMinutes()).padStart(2, '0')
}

export class App {
  private stack: Screen[] = []
  brain: Brain
  shop: ShopItem[] = []
  chats: Chat[] = []
  settings: Settings = { step: 1, scroll: 'lines' }
  presets: string[] = [
    'Give me one useful idea for today.',
    'What should I check before my trading session?',
    'Explain your last answer more simply.',
  ]
  docs: Doc[] = []
  lastSource: Source = 'unknown'
  /** Called when something the phone page shows has changed. */
  onChange: () => void = () => {}

  constructor(private ui: Ui, private store: Store, brainSettings: BrainSettings) {
    this.brain = new Brain(brainSettings)
  }

  async start(): Promise<void> {
    this.shop = await this.store.get('shop', [] as ShopItem[])
    this.chats = await this.store.get('chats', [] as Chat[])
    this.settings = { ...this.settings, ...(await this.store.get('settings', {} as Partial<Settings>)) }
    this.presets = await this.store.get('presets', this.presets)
    try { this.docs = await docStore.all() } catch (e) { console.error('Ghost: documents unavailable', e) }
    if (!this.docs.length && !(await this.store.get('sampleShown', false))) {
      await this.addDoc(sampleDoc())
      await this.store.set('sampleShown', true)
    }
    this.stack = [this.homeScreen()]
    this.draw()
    setInterval(() => this.draw(), 30_000) // keep the clock fresh
    this.onChange()
  }

  // ---------- navigation ----------
  draw(): void {
    const s = this.stack[this.stack.length - 1]
    if (!s) return // not started yet
    const { head, body, resetScroll } = s.render()
    void this.ui.draw(head, body, resetScroll)
  }
  push(s: Screen): void { this.stack.push(s); this.draw() }
  pop(): void {
    if (this.stack.length > 1) { this.stack.pop(); this.draw() } else void this.ui.exit()
  }
  home(): void { this.stack = [this.stack[0]]; this.draw() }
  replaceTop(s: Screen): void { this.stack[this.stack.length - 1] = s; this.draw() }

  handle(action: Action, source: Source): void {
    if (source !== 'unknown') this.lastSource = source
    const s = this.stack[this.stack.length - 1]
    if (!s) return
    if (action === 'holdEnd') return
    if (action === 'hold') { if (s.hold) s.hold(); else this.push(this.quickBar()); return }
    s.on(action)
  }

  // ---------- data saved on the phone ----------
  async saveShop(): Promise<void> { await this.store.set('shop', this.shop); this.onChange() }
  async saveChats(): Promise<void> { await this.store.set('chats', this.chats.slice(0, 30)); this.onChange() }
  async saveSettings(): Promise<void> { await this.store.set('settings', this.settings); this.onChange() }
  async savePresets(): Promise<void> { await this.store.set('presets', this.presets); this.onChange() }
  async setBrain(s: BrainSettings): Promise<void> { this.brain.settings = s; await this.store.set('brain', s) }

  addShop(text: string): void {
    const t = text.trim()
    if (!t) return
    this.shop.push({ text: t, done: false })
    void this.saveShop()
    this.draw()
  }

  async addDoc(doc: Doc): Promise<void> {
    this.docs = [doc, ...this.docs.filter(d => d.id !== doc.id)]
    try { await docStore.put(doc) } catch (e) { console.error('Ghost: could not save document', e) }
    this.onChange()
    this.draw()
  }

  async removeDoc(id: string): Promise<void> {
    this.docs = this.docs.filter(d => d.id !== id)
    try { await docStore.remove(id) } catch { /* already gone */ }
    // leave a reader of the removed document
    this.stack = this.stack.filter(s => (s as { docId?: string }).docId !== id)
    this.onChange()
    this.draw()
  }

  /** A question typed on the phone shows its answer on the glasses. */
  askFromPhone(q: string): void {
    if (!q.trim()) return
    this.push(this.answerScreen(q.trim(), []))
  }

  // ---------- screens ----------
  menu(title: string, items: () => Array<{ label: string; act: () => void }>, right?: () => string): Screen & { sel: number } {
    let top = 0
    const screen = {
      sel: 0,
      render: () => {
        const list = items()
        if (screen.sel >= list.length) screen.sel = Math.max(0, list.length - 1)
        const b = listBody(list.map(i => i.label), screen.sel, top)
        top = b.top
        return { head: headLine(title, right ? right() : clock()), body: b.text }
      },
      on: (a: Action) => {
        const list = items()
        if (!list.length) { if (a === 'back') this.pop(); return }
        if (a === 'down') { screen.sel = (screen.sel + 1) % list.length; this.draw() }
        else if (a === 'up') { screen.sel = (screen.sel - 1 + list.length) % list.length; this.draw() }
        else if (a === 'select') list[screen.sel]?.act()
        else if (a === 'back') this.pop()
      },
    }
    return screen
  }

  homeScreen(): Screen {
    return this.menu('GHOST', () => [
      { label: 'Documents', act: () => this.push(this.docsScreen()) },
      { label: 'Ask AI', act: () => this.push(this.askScreen()) },
      { label: 'Shopping list', act: () => this.push(this.shopScreen()) },
      { label: 'Recent answers', act: () => this.push(this.chatsScreen()) },
      { label: 'Status', act: () => this.push(this.statusScreen()) },
    ])
  }

  quickBar(): Screen {
    return this.menu('QUICK BAR', () => [
      { label: 'Home', act: () => this.home() },
      { label: 'Ask AI', act: () => { this.home(); this.push(this.askScreen()) } },
      { label: 'Shopping list', act: () => { this.home(); this.push(this.shopScreen()) } },
      { label: 'Close', act: () => this.pop() },
    ])
  }

  askScreen(): Screen {
    return this.menu('ASK AI', () => [
      { label: 'Type a question', act: () => this.push(this.keyboard('Your question', '', q => this.replaceTop(this.answerScreen(q, [])))) },
      ...this.presets.map(p => ({ label: p, act: () => this.push(this.answerScreen(p, [])) })),
    ])
  }

  chatsScreen(): Screen {
    return this.menu('RECENT ANSWERS', () => this.chats.length
      ? this.chats.map(c => ({ label: c.q, act: () => this.push(this.answerScreen(c.q, [], c.a)) }))
      : [{ label: '(nothing yet)', act: () => {} }])
  }

  /** The scrolling style chosen on the phone page. */
  scroller(lines: () => string[], start = 0): TextScroll {
    return this.settings.scroll === 'lines'
      ? new LineStepper(lines, start, () => this.settings.step)
      : new Scroller(lines, start)
  }

  docsScreen(): Screen {
    return this.menu('DOCUMENTS', () => this.docs.length
      ? this.docs.map(d => ({ label: d.name, act: () => this.push(this.readerScreen(d)) }))
      : [{ label: '(add .pdf, .txt or .md files on your phone)', act: () => {} }],
      () => `${this.docs.length}  ${clock()}`)
  }

  /** Read a document: swipe to scroll, tap for contents, double tap to go back. Remembers the place. */
  readerScreen(doc: Doc): Screen & { docId: string } {
    let cache: ReturnType<typeof layout> | null = null
    let saveTimer: ReturnType<typeof setTimeout> | undefined
    const get = () => (cache ??= layout(doc, wrapBody))
    const scroll = this.scroller(() => get().lines, doc.top)
    const savePlace = () => {
      doc.top = scroll.start
      clearTimeout(saveTimer)
      saveTimer = setTimeout(() => { void docStore.put(doc).catch(() => {}) }, 800)
    }
    const goTo = (line: number) => { scroll.jump(line); savePlace(); this.draw() }
    const reader: Screen & { docId: string } = {
      docId: doc.id,
      render: () => {
        const { lines } = get()
        const body = scroll.text()
        const pct = lines.length > SCREEN_LINES ? Math.round((scroll.start / lines.length) * 100) + '%' : ''
        return { head: headLine(fit(doc.name, INNER_W - 130), `${pct}  ${clock()}`), body, resetScroll: scroll.resetScroll }
      },
      on: a => {
        // The glasses scroll the text themselves; we only hear a swipe at the top or bottom end.
        if (a === 'down') { if (scroll.down()) { savePlace(); this.draw() } }
        else if (a === 'up') { if (scroll.up()) { savePlace(); this.draw() } }
        else if (a === 'back') this.pop()
        else if (a === 'select') {
          const { lines, heads } = get()
          const jump = (line: number) => { this.pop(); goTo(line) }
          this.push(this.menu('CONTENTS', () => [
            { label: 'Back to the top', act: () => jump(0) },
            ...heads.map(h => ({ label: '  '.repeat(h.h - 1) + h.t, act: () => jump(h.line) })),
            ...[25, 50, 75].map(p => ({ label: `Go to ${p}%`, act: () => jump(Math.round(lines.length * p / 100)) })),
            { label: 'Go to the end', act: () => jump(lines.length) },
            { label: 'Keep reading', act: () => this.pop() },
          ]))
        }
      },
    }
    return reader
  }

  shopScreen(): Screen {
    const s = this.menu('SHOPPING LIST', () => {
      if (!this.shop.length) return [{ label: '(add items on your phone)', act: () => {} }]
      const rows = this.shop.map(it => ({
        label: (it.done ? '■  ' : '□  ') + it.text,
        act: () => { it.done = !it.done; void this.saveShop(); this.draw() },
      }))
      if (this.shop.some(i => i.done)) rows.push({ label: 'Clear ticked items', act: () => { this.shop = this.shop.filter(i => !i.done); void this.saveShop(); this.draw() } })
      return rows
    }, () => {
      const left = this.shop.filter(i => !i.done).length
      return `${left} left  ${clock()}`
    })
    return s
  }

  statusScreen(): Screen {
    let state = 'checking...'
    let model = ''
    const check = async () => {
      state = 'checking...'; this.draw()
      try {
        const h = await this.brain.health()
        state = h.ai ? 'connected' : 'connected, but no OpenAI key on the PC'
        model = h.model || ''
      } catch (e) { state = (e as Error).message }
      this.draw()
    }
    void check()
    return {
      render: () => {
        const lines = [
          'Brain:  ' + state,
          'AI model:  ' + (model || '-'),
          'Address:  ' + fit(this.brain.settings.url, INNER_W - 90),
          'Last input:  ' + (this.lastSource === 'ring' ? 'R1 ring' : this.lastSource === 'glasses' ? 'glasses touchpad' : '-'),
          'Version:  ' + VERSION,
          '',
          'tap: check again   double tap: back',
        ]
        return { head: headLine('STATUS', clock()), body: lines.join('\n') }
      },
      on: a => { if (a === 'select') void check(); else if (a === 'back') this.pop() },
    }
  }

  answerScreen(question: string, history: Turn[], ready?: string): Screen {
    let answer = ready ?? ''
    let state: 'loading' | 'error' | 'done' = ready !== undefined ? 'done' : 'loading'
    let error = ''
    let lines: string[] = []
    const scroll = this.scroller(() => lines)
    const relayout = () => { scroll.jump(0); lines = wrapBody(state === 'done' ? answer : state === 'error' ? `${error}\n\ntap: try again   double tap: back` : 'Thinking...') }
    const run = async () => {
      state = 'loading'; relayout(); this.draw()
      try {
        const r = await this.brain.ask(question, history)
        answer = r.answer.trim(); state = 'done'
        this.chats.unshift({ q: question, a: answer, at: Date.now() })
        void this.saveChats()
      } catch (e) { error = (e as Error).message; state = 'error' }
      relayout(); this.draw()
    }
    relayout()
    if (state === 'loading') void run()
    return {
      render: () => {
        const body = scroll.text()
        const pos = lines.length > SCREEN_LINES ? Math.round((scroll.start / lines.length) * 100) + '%' : ''
        return { head: headLine(fit('AI · ' + question, INNER_W - 120), pos), body, resetScroll: scroll.resetScroll }
      },
      on: a => {
        if (a === 'down') { if (scroll.down()) this.draw() }
        else if (a === 'up') { if (scroll.up()) this.draw() }
        else if (a === 'back') this.pop()
        else if (a === 'select') {
          if (state === 'error') void run()
          else if (state === 'done') {
            const next: Turn[] = [...history, { role: 'user', content: question }, { role: 'assistant', content: answer }]
            this.push(this.keyboard('Follow-up', '', q => this.replaceTop(this.answerScreen(q, next))))
          }
        }
      },
    }
  }

  /** Typing with up/down/tap: pick a letter group, then the letter. Word suggestions on top. */
  keyboard(title: string, initial: string, onSend: (text: string) => void): Screen {
    let draft = initial
    let group: string | null = null
    let sel = 0
    let top = 0
    const startOfSentence = () => !draft.trim() || /[.?!]\s*$/.test(draft)
    const typeChar = (ch: string) => { draft += startOfSentence() ? ch.toUpperCase() : ch; group = null; sel = 0 }
    const items = (): Array<{ label: string; act: () => void }> => {
      if (group) {
        return [...group].map(ch => ({ label: ch, act: () => { typeChar(ch); this.draw() } }))
          .concat([{ label: '‹ letter groups', act: () => { group = null; sel = 0; this.draw() } }])
      }
      const out: Array<{ label: string; act: () => void }> = []
      if (draft.trim()) out.push({ label: 'Send', act: () => onSend(draft.trim()) })
      for (const w of suggest(draft)) {
        out.push({ label: 'word: ' + w, act: () => { draft = insertWord(draft, w); sel = 0; this.draw() } })
      }
      for (const g of GROUPS) out.push({ label: g.split('').join(' '), act: () => { group = g; sel = 0; top = 0; this.draw() } })
      out.push({ label: 'space', act: () => { draft += ' '; this.draw() } })
      out.push({ label: 'delete', act: () => { draft = draft.slice(0, -1); this.draw() } })
      return out
    }
    const screen: Screen = {
      render: () => {
        const list = items()
        if (sel >= list.length) sel = list.length - 1
        const b = listBody(list.map(i => i.label), sel, top, BODY_LINES - 1)
        top = b.top
        const typed = '> ' + tail(draft, INNER_W - 30) + '_'
        return { head: headLine(title.toUpperCase(), clock()), body: typed + '\n' + b.text }
      },
      on: a => {
        const list = items()
        if (a === 'down') { sel = (sel + 1) % list.length; this.draw() }
        else if (a === 'up') { sel = (sel - 1 + list.length) % list.length; this.draw() }
        else if (a === 'select') list[sel]?.act()
        else if (a === 'back') {
          if (group) { group = null; sel = 0 }
          else if (draft) draft = draft.slice(0, -1)
          else { this.pop(); return }
          this.draw()
        }
      },
      hold: () => this.push(this.menu('QUESTION', () => [
        { label: 'Send', act: () => { this.pop(); if (draft.trim()) onSend(draft.trim()) } },
        { label: 'Clear text', act: () => { draft = ''; this.pop() } },
        { label: 'Cancel question', act: () => { this.pop(); this.pop() } },
        { label: 'Back to typing', act: () => this.pop() },
      ])),
    }
    return screen
  }
}

// ---------- long text: let the glasses scroll it ----------
// When a text box holds more than fits on screen, the G2 firmware scrolls it smoothly by itself,
// one line per swipe, and only tells the app when a swipe hits the top or bottom end.
// So we give it a window of several screens and move that window only at the ends.
const SCREEN_LINES = 8          // a screen shows 9 lines; moving back by 8 keeps one line of overlap
const MAX_BYTES = 950           // a text box takes at most ~1000 bytes (UTF-8)
const utf8 = new TextEncoder()

export interface TextScroll {
  start: number
  /** true when the glasses scroll the text box themselves (reset their position on new text) */
  readonly resetScroll: boolean
  text(): string
  down(): boolean
  up(): boolean
  jump(line: number): void
}

export class Scroller implements TextScroll {
  readonly resetScroll = true
  end = 0
  constructor(private lines: () => string[], public start = 0) {}

  /** The window shown now: as many whole lines from `start` as fit in one text box. */
  text(): string {
    const all = this.lines()
    this.start = Math.min(Math.max(0, this.start), Math.max(0, all.length - 1))
    let bytes = 0
    let end = this.start
    while (end < all.length) {
      const b = utf8.encode(all[end]).length + 1
      if (bytes + b > MAX_BYTES && end > this.start) break
      bytes += b
      end++
    }
    this.end = end
    return all.slice(this.start, end).join('\n')
  }

  /** Swiped past the bottom of the window: continue with the next window (one line overlap). */
  down(): boolean {
    if (this.end >= this.lines().length) return false
    this.start = Math.max(this.start + 1, this.end - 1)
    return true
  }

  /** Swiped past the top of the window: show the screen just above it. */
  up(): boolean {
    if (this.start <= 0) return false
    this.start = Math.max(0, this.start - SCREEN_LINES)
    return true
  }

  jump(line: number): void { this.start = Math.max(0, line) }
}

/** Ghost moves the text itself: never more than fits, so the glasses never scroll it. */
export class LineStepper implements TextScroll {
  readonly resetScroll = false
  constructor(private lines: () => string[], public start: number, private step: () => number) {}
  private max(): number { return Math.max(0, this.lines().length - BODY_LINES) }
  text(): string {
    this.start = Math.min(Math.max(0, this.start), this.max())
    return this.lines().slice(this.start, this.start + BODY_LINES).join('\n')
  }
  down(): boolean {
    const next = Math.min(this.max(), this.start + this.step())
    if (next === this.start) return false
    this.start = next
    return true
  }
  up(): boolean {
    const next = Math.max(0, this.start - this.step())
    if (next === this.start) return false
    this.start = next
    return true
  }
  jump(line: number): void { this.start = Math.max(0, line) }
}

// ---------- sample document (first start only) ----------
function sampleDoc(): Doc {
  const md = `# How to read on Ghost

This is a sample document, so you can try the reader right away. Add your own files on the Ghost page in the Even app on your phone.

## Moving around

- Swipe forward/down on the glasses touchpad to scroll; the glasses scroll smoothly by themselves.
- Keep swiping at the end of a part and the next part loads.
- Tap to open the contents: jump to a heading, to 25, 50 or 75 percent, or to the end.
- Double tap to go back to your documents.

Ghost remembers where you stopped in every document.

## Files you can add

PDF, plain text (.txt) and Markdown (.md). The text is read on your phone and stays there. In a PDF, every page is listed in the contents. Nothing is uploaded.

`
  const blocks = parseMarkdown(md)
  return { id: 'sample', name: 'How to read on Ghost', blocks, added: 0, top: 0, chars: md.length }
}

// ---------- typing helpers ----------
const GROUPS = ['abcde', 'fghij', 'klmno', 'pqrst', 'uvwxyz', '?.,!\'-', '0123456789']
const DICT = ('what is this the a an and are any can could do does how i in it me my of on or please say says should ' +
  'tell that to translate when where which who why will with you your mean means explain simply today tomorrow ' +
  'time meeting note remind read see answer question problem help need trading trade market news price risk ' +
  'summary summarise write message idea ideas good best more less about from for have has was were').split(' ')
const START = ['What', 'How', 'Explain']

export function suggest(draft: string): string[] {
  const part = (draft.match(/(\S*)$/)?.[1] || '').toLowerCase()
  if (!draft.trim()) return START
  if (!part) return ['the', 'this', 'it']
  return DICT.filter(w => w.startsWith(part) && w !== part).slice(0, 3)
}

export function insertWord(draft: string, w: string): string {
  const part = draft.match(/(\S*)$/)?.[1] || ''
  const before = draft.slice(0, draft.length - part.length)
  const cap = !before.trim() || /[.?!]\s*$/.test(before)
  return before + (cap ? w[0].toUpperCase() + w.slice(1) : w) + ' '
}
