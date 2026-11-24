// Ghost: the screens and what each action does on them.
// Controls (same for the arm touchpad and the R1 ring):
//   swipe up/down = move / scroll   tap = select   double tap = back   long press = quick bar
import type { Action, Source } from './input'
import { BODY_LINES, INNER_W, Ui, headLine, listBody, wrapBody } from './ui'
import { Brain, type BrainSettings, type Turn } from './brain'
import { Store } from './store'
import { fit, tail } from './glyph'
import { docStore, layout, parseMarkdown, type Doc } from './docs'

export const VERSION = '0.3.3'

interface Screen {
  render(): { head: string; body: string }
  on(action: Action): void
  /** Optional: own long-press behaviour (otherwise the quick bar opens). */
  hold?(): void
}

export interface ShopItem { text: string; done: boolean }
export interface Chat { q: string; a: string; at: number }
export interface Settings { [key: string]: unknown }

const clock = () => {
  const d = new Date()
  return String(d.getHours()).padStart(2, '0') + ':' + String(d.getMinutes()).padStart(2, '0')
}

export class App {
  private stack: Screen[] = []
  brain: Brain
  shop: ShopItem[] = []
  chats: Chat[] = []
  settings: Settings = {}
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
    const { head, body } = s.render()
    void this.ui.draw(head, body)
  }
  push(s: Screen): void { this.stack.push(s); this.draw() }
  pop(): void {
    if (this.stack.length > 1) { this.stack.pop(); this.draw() } else void this.ui.exit()
  }
  home(): void { this.stack = [this.stack[0]]; this.draw() }
  /** Close menus opened on top of a screen and show that screen again. */
  popTo(s: Screen): void {
    const i = this.stack.lastIndexOf(s)
    if (i >= 0) this.stack.length = i + 1
    this.draw()
  }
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
    return this.menu('GHOST ' + VERSION, () => [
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

  docsScreen(): Screen {
    return this.menu('DOCUMENTS', () => this.docs.length
      ? this.docs.map(d => ({ label: d.name, act: () => this.push(this.readerScreen(d)) }))
      : [{ label: '(add .pdf, .txt or .md files on your phone)', act: () => {} }],
      () => `${this.docs.length}  ${clock()}`)
  }

  /**
   * Read a document page by page, like a book. Each page is exactly what fits on the lens,
   * so the glasses never scroll the text themselves.
   *   swipe down or tap = next page   swipe up = previous page
   *   long press = contents           double tap = back to the documents
   */
  readerScreen(doc: Doc): Screen & { docId: string } {
    let cache: { lines: string[]; heads: Array<{ h: number; t: string; line: number }>; pages: number[] } | null = null
    let saveTimer: ReturnType<typeof setTimeout> | undefined
    const get = () => {
      if (!cache) { const l = layout(doc, wrapBody); cache = { ...l, pages: paginate(l.lines, BODY_LINES, l.heads.map(h => h.line)) } }
      return cache
    }
    // Reading mode, chosen with a long press: turn pages, or scroll 1 / 3 lines per swipe.
    // Either way the text box never receives swipes, so the glasses never slide it themselves.
    type Mode = 'page' | 'scroll1' | 'scroll3' | 'scroll5'
    const mode = (): Mode => {
      const m = this.settings.readMode
      return m === 'scroll1' || m === 'scroll3' || m === 'scroll5' ? m : 'page'
    }
    // Quick swipes in a row in the same direction scroll further each time (up to 3x the step).
    let lastSwipe = { at: 0, dir: '' as '' | 'up' | 'down', boost: 1 }
    const boosted = (dir: 'up' | 'down') => {
      const now = Date.now()
      lastSwipe.boost = lastSwipe.dir === dir && now - lastSwipe.at < 700 ? Math.min(3, lastSwipe.boost + 1) : 1
      lastSwipe = { at: now, dir, boost: lastSwipe.boost }
      return lastSwipe.boost
    }
    let page = pageOf(get().pages, doc.top)
    let top = Math.max(0, doc.top) // first line shown when scrolling
    const savePlace = () => {
      clearTimeout(saveTimer)
      saveTimer = setTimeout(() => { void docStore.put(doc).catch(() => {}) }, 800)
    }
    const show = (n: number) => {
      const { pages } = get()
      page = Math.min(Math.max(0, n), pages.length - 1)
      top = pages[page]
      doc.top = top
      savePlace()
      this.draw()
    }
    const scrollTo = (line: number) => {
      const { lines, pages } = get()
      top = Math.min(Math.max(0, line), Math.max(0, lines.length - BODY_LINES))
      page = pageOf(pages, top)
      doc.top = top
      savePlace()
      this.draw()
    }
    const setMode = (m: Mode) => {
      this.settings.readMode = m
      void this.saveSettings()
      this.popTo(reader)
      if (m === 'page') show(pageOf(get().pages, top))
      else scrollTo(top)
    }
    /** Long press: reading mode on top, then every page from 1 to the last with its first words. */
    const contents = () => {
      const { lines, pages } = get()
      const mark = (m: Mode) => (mode() === m ? '● ' : '○ ')
      const list = this.menu('READING', () => [
        { label: mark('page') + 'Turn pages', act: () => setMode('page') },
        { label: mark('scroll1') + 'Scroll 1 line', act: () => setMode('scroll1') },
        { label: mark('scroll3') + 'Scroll 3 lines', act: () => setMode('scroll3') },
        { label: mark('scroll5') + 'Scroll 5 lines', act: () => setMode('scroll5') },
        ...pages.map((from, i) => {
          const first = lines.slice(from, from + BODY_LINES).find(l => l.trim()) || ''
          return { label: `${i + 1}   ${first}`, act: () => { this.popTo(reader); if (mode() === 'page') show(i); else scrollTo(from) } }
        }),
      ], () => `${pages.length} pages`)
      list.sel = 4 + page
      this.push(list)
    }
    const reader: Screen & { docId: string } = {
      docId: doc.id,
      render: () => {
        const { lines, pages } = get()
        page = Math.min(Math.max(0, page), pages.length - 1)
        const body = mode() === 'page'
          ? pageText(lines, pages, page)
          : lines.slice(top, top + BODY_LINES).join('\n').replace(/\n+$/, '')
        return { head: headLine(fit(doc.name, INNER_W - 150), `${page + 1}/${pages.length}  ${clock()}`), body }
      },
      on: a => {
        if (a === 'back') { this.pop(); return }
        const m = mode()
        if (m === 'page') {
          if (a === 'down' || a === 'select') { if (page < get().pages.length - 1) show(page + 1) }
          else if (a === 'up') { if (page > 0) show(page - 1) }
        } else {
          const step = m === 'scroll1' ? 1 : m === 'scroll3' ? 3 : 5
          if (a === 'down' || a === 'select') scrollTo(top + step * boosted('down'))
          else if (a === 'up') scrollTo(top - step * boosted('up'))
        }
      },
      hold: contents,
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
    let pages: number[] = [0]
    let page = 0
    const relayout = () => { page = 0; lines = wrapBody(state === 'done' ? answer : state === 'error' ? `${error}\n\ntap: try again   double tap: back` : 'Thinking...'); pages = paginate(lines) }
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
        const pos = pages.length > 1 ? `${page + 1}/${pages.length}` : ''
        return { head: headLine(fit('AI · ' + question, INNER_W - 120), pos), body: pageText(lines, pages, page) }
      },
      on: a => {
        if (a === 'down') { if (page < pages.length - 1) { page++; this.draw() } }
        else if (a === 'up') { if (page > 0) { page--; this.draw() } }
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

// ---------- pages ----------
// The lens shows BODY_LINES lines. Long text is cut into pages of exactly that many lines,
// so a text box never holds more than fits (otherwise the glasses start scrolling it themselves).

/** Start line of every page. A page never starts with an empty line, and never ends with a heading. */
export function paginate(lines: string[], per = BODY_LINES, headings: number[] = []): number[] {
  const isHead = new Set(headings)
  const starts: number[] = []
  let i = 0
  while (i < lines.length) {
    while (i < lines.length && !lines[i].trim()) i++
    if (i >= lines.length) break
    starts.push(i)
    let end = Math.min(i + per, lines.length)
    // A heading in the last two lines of a page moves to the next page, with its text.
    for (let h = end - 1; h >= Math.max(i + 1, end - 2); h--) {
      if (isHead.has(h) && end < lines.length) { end = h; break }
    }
    i = end
  }
  return starts.length ? starts : [0]
}

export function pageOf(pages: number[], line: number): number {
  let p = 0
  for (let i = 0; i < pages.length; i++) if (pages[i] <= line) p = i
  return p
}

export function pageText(lines: string[], pages: number[], page: number): string {
  const from = pages[page] ?? 0
  const to = Math.min(pages[page + 1] ?? lines.length, from + BODY_LINES)
  return lines.slice(from, to).join('\n').replace(/\n+$/, '')
}

// ---------- sample document (first start only) ----------
function sampleDoc(): Doc {
  const md = `# How to read on Ghost

This is a sample document, so you can try the reader right away. Add your own files on the Ghost page in the Even app on your phone.

## Moving around

- Swipe down (forward) or tap: next page.
- Swipe up (back): previous page.
- Long press: contents. Jump to a heading, to 25, 50 or 75 percent, or to the first or last page.
- Double tap: back to your documents.

The top line shows the page number. Ghost remembers your page in every document.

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
