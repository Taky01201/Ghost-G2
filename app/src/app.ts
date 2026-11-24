// Ghost: the screens and what each action does on them.
// Controls (same for the arm touchpad and the R1 ring):
//   swipe up/down = move / scroll   tap = select   double tap = back   long press = quick bar
import type { Action, Source } from './input'
import { BODY_LINES, INNER_W, PIC_H, PIC_W, Ui, headLine, listBody, wrapBody } from './ui'
import { DEFAULT_AI, chat, checkAi, turnImages, type AiSettings } from './openai'
import { chatStore, newConvo, plainText, type Convo } from './chats'
import { Store } from './store'
import { fit, tail, wrapWith } from './glyph'
import { MARK_H, docStore, layout, parseMarkdown, type Doc } from './docs'

export const VERSION = '0.7.1'

interface Screen {
  render(): { head: string; body: string | HTMLCanvasElement }
  on(action: Action): void
  /** Optional: own long-press behaviour (otherwise the quick bar opens). */
  hold?(): void
  /** Which screen this is, so a new chat from the phone knows whether it may take over the lens. */
  kind?: 'home' | 'chats' | 'convo'
  convoId?: string
}

export interface ShopItem { text: string; done: boolean }
export interface Settings { [key: string]: unknown }

const clock = () => {
  const d = new Date()
  return String(d.getHours()).padStart(2, '0') + ':' + String(d.getMinutes()).padStart(2, '0')
}

export class App {
  private stack: Screen[] = []
  ai: AiSettings = { ...DEFAULT_AI }
  shop: ShopItem[] = []
  convos: Convo[] = []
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

  constructor(private ui: Ui, private store: Store) {}

  async start(): Promise<void> {
    this.shop = await this.store.get('shop', [] as ShopItem[])
    this.ai = { ...DEFAULT_AI, ...(await this.store.get('ai', {} as Partial<AiSettings>)) }
    try { this.convos = await chatStore.all() } catch (e) { console.error('Ghost: chats unavailable', e) }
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
  draw(): Promise<unknown> {
    const s = this.stack[this.stack.length - 1]
    if (!s) return Promise.resolve() // not started yet
    const { head, body } = s.render()
    return this.ui.draw(head, body)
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
  async saveSettings(): Promise<void> { await this.store.set('settings', this.settings); this.onChange() }
  async savePresets(): Promise<void> { await this.store.set('presets', this.presets); this.onChange() }
  async setAi(s: AiSettings): Promise<void> { this.ai = s; await this.store.set('ai', s); this.draw() }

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

  // ---------- ChatGPT ----------
  /**
   * Send a message to ChatGPT, in a conversation (or a new one when convo is null).
   * The conversation is saved on the phone and shown on the glasses as it grows.
   */
  async send(convo: Convo | null, text: string, from: 'phone' | 'glasses', images: string[] = []): Promise<Convo | null> {
    const n = images.length
    const t = text.trim() || (n > 1 ? 'What is in these photos?' : n ? 'What is in this photo?' : '')
    if (!t) return convo
    const c = convo ?? newConvo(n ? `[${n} photo${n > 1 ? 's' : ''}] ${t}` : t)
    if (c.pending) return c
    c.turns.push(n ? { role: 'user', content: t, images } : { role: 'user', content: t })
    await this.answer(c, from)
    return c
  }

  /** Ask again after an error (the question is already the last message). */
  retry(c: Convo): void {
    if (!c.pending && c.turns.at(-1)?.role === 'user') void this.answer(c, 'glasses')
  }

  private async answer(c: Convo, from: 'phone' | 'glasses'): Promise<void> {
    c.pending = true
    c.error = ''
    this.touch(c)
    this.showConvo(c, from)
    try {
      const reply = await chat(this.ai, c.turns)
      c.turns.push({ role: 'assistant', content: reply })
    } catch (e) {
      c.error = (e as Error).message
    }
    c.pending = false
    this.touch(c)
  }

  /** Something in a conversation changed: move it to the top, save it, redraw phone and lens. */
  private touch(c: Convo): void {
    c.updated = Date.now()
    this.convos = [c, ...this.convos.filter(x => x.id !== c.id)]
    void chatStore.put(c).catch(e => console.error('Ghost: could not save chat', e))
    this.onChange()
    this.draw()
  }

  async removeConvo(id: string): Promise<void> {
    this.convos = this.convos.filter(c => c.id !== id)
    try { await chatStore.remove(id) } catch { /* already gone */ }
    this.stack = this.stack.filter(s => s.convoId !== id)
    if (!this.stack.length) this.stack = [this.homeScreen()]
    this.onChange()
    this.draw()
  }

  /**
   * Show a conversation on the lens. A message sent on the phone takes over the lens only from the
   * home screen or the chat screens, never in the middle of a document or while typing.
   */
  private showConvo(c: Convo, from: 'phone' | 'glasses'): void {
    const top = this.stack[this.stack.length - 1]
    if (top?.convoId === c.id) return // already open; it follows the new message by itself
    if (from === 'phone' && !(top && (top.kind === 'home' || top.kind === 'chats' || top.kind === 'convo'))) return
    if (top?.kind === 'convo') this.replaceTop(this.convoScreen(c))
    else this.push(this.convoScreen(c))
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
    return Object.assign(this.menu('GHOST ' + VERSION, () => [
      { label: 'Documents', act: () => this.push(this.docsScreen()) },
      { label: 'ChatGPT', act: () => this.push(this.chatsScreen()) },
      { label: 'Shopping list', act: () => this.push(this.shopScreen()) },
      { label: 'Status', act: () => this.push(this.statusScreen()) },
    ]), { kind: 'home' as const })
  }

  quickBar(): Screen {
    return this.menu('QUICK BAR', () => [
      { label: 'Home', act: () => this.home() },
      { label: 'ChatGPT', act: () => { this.home(); this.push(this.chatsScreen()) } },
      { label: 'Shopping list', act: () => { this.home(); this.push(this.shopScreen()) } },
      { label: 'Close', act: () => this.pop() },
    ])
  }

  /** New question from the glasses: type it, or pick a ready-made one. */
  askScreen(): Screen {
    const ask = (q: string) => { this.pop(); void this.send(null, q, 'glasses') }
    return this.menu('NEW QUESTION', () => [
      { label: 'Type a question', act: () => this.push(this.keyboard('Your question', '', q => { this.pop(); ask(q) })) },
      ...this.presets.map(p => ({ label: p, act: () => ask(p) })),
    ])
  }

  /** Every ChatGPT conversation, newest first. Chats you have on the phone page show up here. */
  chatsScreen(): Screen {
    const s = this.menu('CHATGPT', () => [
      ...this.convos.map(c => ({ label: (c.pending ? '… ' : '') + c.title, act: () => this.push(this.convoScreen(c)) })),
      { label: '+ New question', act: () => this.push(this.askScreen()) },
    ], () => `${this.convos.length}  ${clock()}`)
    return Object.assign(s, { kind: 'chats' as const })
  }

  /**
   * One conversation, YOU / CHATGPT above each message (see textView for reading).
   * It opens at the newest message and follows new ones while it is open.
   * At the end, tap = ask a follow-up (or try again after an error).
   */
  convoScreen(c: Convo): Screen {
    let view: TextView | undefined
    const followUp = () => this.push(this.keyboard('Follow-up', '', q => { this.pop(); void this.send(c, q, 'glasses') }))
    view = this.textView({
      title: () => c.title,
      menuTitle: 'CHAT',
      version: () => `${c.turns.length}|${c.pending ? 1 : 0}|${c.error || ''}`,
      build: (wrap, per) => {
        const lines: string[] = []
        const heads: number[] = []
        let newest = 0
        const block = (label: string, text: string) => {
          if (lines.length) lines.push('')
          heads.push(lines.length)
          lines.push(label)
          lines.push(...wrap(text))
        }
        c.turns.forEach((t, i) => {
          // Newest = ChatGPT's newest answer, or your question while it thinks.
          if (i === c.turns.length - 1) newest = lines.length + (lines.length ? 1 : 0)
          const n = turnImages(t).length
          const you = n ? `YOU  (${n} photo${n > 1 ? 's' : ''})` : 'YOU'
          block(t.role === 'user' ? you : 'CHATGPT', t.role === 'user' ? t.content : plainText(t.content))
        })
        if (c.pending) block('CHATGPT', 'Thinking...')
        if (c.error) block('NO ANSWER', `${c.error}\n\ntap: try again`)
        return { lines, pages: paginate(lines, per, heads), newest }
      },
      start: b => b.newest ?? 0,
      changed: b => b.newest, // something new arrived: show it
      atEnd: () => { if (c.error) this.retry(c); else if (!c.pending) followUp() },
      extra: close => [
        { label: 'Ask a follow-up', act: () => { close(); followUp() } },
        { label: 'Newest message', act: () => { close(); view!.jump(view!.newest()) } },
      ],
    })
    return Object.assign(view, { kind: 'convo' as const, convoId: c.id })
  }

  /**
   * Long text on the lens: a document or a chat. Chosen with a long press (remembered for both):
   *   PAGES, or SCROLL, which flows line by line like a phone (normal text size only), and
   *   TEXT SIZE: Normal = the glasses' own font (8 lines); Medium / Small / Tiny = the page is
   *   drawn on the phone with a smaller font and sent as a picture (about 10 / 12 / 14 lines).
   *   Pages:  swipe down / tap = next page, swipe up = previous page
   *   Scroll: a swipe glides (more swipes = further, faster), tap stops it anywhere;
   *           tap while stopped = flow by itself (teleprompter), tap again to stop
   *   double tap = back   long press = reading menu, extra items, every page
   */
  textView(o: {
    title: () => string
    menuTitle: string
    /** Wrap the text with this function into lines; cut into pages of `per` lines. */
    build: (wrap: (t: string) => string[], per: number) => Built
    /** Changes when the text changes (then it is built again). */
    version?: () => string
    /** First line to show. */
    start: (b: Built) => number
    /** After the text changed: the line to show now (undefined = stay). */
    changed?: (b: Built) => number | undefined
    onMove?: (top: number) => void
    atEnd?: () => void
    extra?: (close: () => void) => Array<{ label: string; act: () => void }>
  }): TextView {
    const size = (): TextSize => (TEXT_SIZES.some(t => t.id === this.settings.textSize) ? this.settings.textSize as TextSize : 'normal')
    const mode = (): 'page' | 'flow' =>
      size() !== 'normal' || !this.settings.readMode || this.settings.readMode === 'page' ? 'page' : 'flow'
    let cache: { key: string; size: TextSize; b: Built } | null = null
    let flow: Flow
    const get = (): Built => {
      const sz = size()
      const key = sz + '|' + (o.version?.() ?? '')
      if (cache?.key === key) return cache.b
      const spec = TEXT_SIZES.find(t => t.id === sz)!
      const b = spec.px ? o.build(t => pictureWrap(t, spec.px!), pictureLines(spec.px)) : o.build(wrapBody, BODY_LINES)
      const before = cache
      cache = { key, size: sz, b }
      if (before && flow) {
        if (before.size !== sz) {
          // same place in the text, measured in the new size's lines
          flow.top = Math.round((flow.top / Math.max(1, before.b.lines.length)) * b.lines.length)
        } else {
          const t = o.changed?.(b)
          if (t !== undefined) { flow.stop(); flow.top = t }
        }
      }
      return b
    }
    const maxTop = () => Math.max(0, get().lines.length - BODY_LINES)
    const moved = () => { o.onMove?.(flow.top); return this.draw() }
    flow = new Flow(o.start(get()), maxTop, moved)
    const pageNow = () => pageOf(get().pages, flow.top)
    const goPage = (n: number) => {
      const { pages } = get()
      flow.top = pages[Math.min(Math.max(0, n), pages.length - 1)]
      void moved()
    }
    const atEnd = () => (mode() === 'page' ? pageNow() >= get().pages.length - 1 : flow.top >= maxTop())
    const view: TextView = {
      flow,
      newest: () => get().newest ?? 0,
      jump: line => {
        flow.stop()
        flow.top = Math.max(0, line) // the view clamps it to the end
        void moved()
      },
      render: () => {
        const { lines, pages } = get()
        const spec = TEXT_SIZES.find(t => t.id === size())!
        let body: string | HTMLCanvasElement, pos: string
        if (mode() === 'page') {
          const p = pageNow()
          pos = `${p + 1}/${pages.length}`
          const from = pages[p] ?? 0
          const to = Math.min(pages[p + 1] ?? lines.length, from + (spec.px ? pictureLines(spec.px) : BODY_LINES))
          body = spec.px ? drawPicture(lines.slice(from, to), spec.px) : pageText(lines, pages, p)
        } else {
          const max = maxTop()
          flow.top = Math.min(flow.top, max)
          body = lines.slice(flow.top, flow.top + BODY_LINES).join('\n').replace(/\n+$/, '')
          pos = (max ? Math.round((flow.top / max) * 100) : 100) + '%' + (flow.auto ? ' ▶' : '')
        }
        return { head: headLine(fit(o.title(), INNER_W - 150), `${pos}  ${clock()}`), body }
      },
      on: a => {
        if (a === 'back') { flow.stop(); this.pop(); return }
        if (mode() === 'page') {
          if (a === 'down') { if (!atEnd()) goPage(pageNow() + 1) }
          else if (a === 'up') { if (pageNow() > 0) goPage(pageNow() - 1) }
          else if (a === 'select') { if (atEnd()) o.atEnd?.(); else goPage(pageNow() + 1) }
          return
        }
        if (a === 'down') flow.flick(1)
        else if (a === 'up') flow.flick(-1)
        else if (a === 'select') {
          if (flow.moving) { flow.stop(); void this.draw() }
          else if (atEnd() && o.atEnd) o.atEnd()
          else flow.toggleAuto()
        }
      },
      hold: () => {
        flow.stop()
        const { lines, pages } = get()
        const close = () => this.popTo(view)
        const setMode = (m: 'page' | 'flow') => {
          this.settings.readMode = m
          if (m === 'flow') this.settings.textSize = 'normal' // scrolling needs the glasses' own text
          void this.saveSettings()
          close()
          if (mode() === 'page') goPage(pageNow())
        }
        const setSize = (t: TextSize) => {
          this.settings.textSize = t
          void this.saveSettings()
          close()
          if (mode() === 'page') goPage(pageNow())
        }
        const dot = (on: boolean) => (on ? '● ' : '○ ')
        const extra = o.extra?.(close) ?? []
        const jumps = (get().jumps ?? []).map(j => ({ label: j.label, act: () => { close(); view.jump(j.line) } }))
        const list = this.menu(o.menuTitle, () => [
          { label: dot(mode() === 'page') + 'Pages', act: () => setMode('page') },
          { label: dot(mode() === 'flow') + 'Scroll (flows like a phone, normal text)', act: () => setMode('flow') },
          ...TEXT_SIZES.map(t => ({ label: dot(size() === t.id) + `Text: ${t.label}`, act: () => setSize(t.id) })),
          ...extra,
          ...jumps,
          ...pages.map((from, i) => {
            const first = lines.slice(from, from + BODY_LINES).find(l => l.trim()) || ''
            return { label: `${i + 1}   ${first}`, act: () => { close(); view.jump(from) } }
          }),
        ], () => `${pages.length} pages`)
        list.sel = 2 + TEXT_SIZES.length + extra.length + jumps.length + pageNow()
        this.push(list)
      },
    }
    return view
  }

  docsScreen(): Screen {
    return this.menu('DOCUMENTS', () => this.docs.length
      ? this.docs.map(d => ({ label: d.name, act: () => this.push(this.readerScreen(d)) }))
      : [{ label: '(add .pdf, .txt or .md files on your phone)', act: () => {} }],
      () => `${this.docs.length}  ${clock()}`)
  }

  /**
   * Read a document (see textView: pages or scroll, text size). Your place is remembered.
   * A line starting with ">>" in the file is a jump point: the long press menu lists them first.
   */
  readerScreen(doc: Doc): Screen & { docId: string } {
    let saveTimer: ReturnType<typeof setTimeout> | undefined
    const view = this.textView({
      title: () => doc.name,
      menuTitle: 'READING',
      build: (wrap, per) => {
        const l = layout(doc, wrap)
        const jumps = l.heads.filter(h => h.h === MARK_H).map(h => ({ label: '» ' + h.t, line: h.line }))
        return { lines: l.lines, pages: paginate(l.lines, per, l.heads.map(h => h.line)), jumps }
      },
      start: () => Math.max(0, doc.top || 0),
      onMove: top => {
        doc.top = top
        clearTimeout(saveTimer)
        saveTimer = setTimeout(() => { void docStore.put(doc).catch(() => {}) }, 800)
      },
    })
    return Object.assign(view, { docId: doc.id })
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
    let state = ''
    const check = async () => {
      state = 'checking...'; this.draw()
      try { await checkAi(this.ai); state = 'ready' } catch (e) { state = (e as Error).message }
      this.draw()
    }
    if (this.ai.key) void check()
    else state = 'no key yet (add it on the phone page)'
    return {
      render: () => {
        const lines = [
          ...wrapBody('ChatGPT:  ' + state),
          'Model:  ' + this.ai.model,
          'Chats saved:  ' + this.convos.length,
          'Last input:  ' + (this.lastSource === 'ring' ? 'R1 ring' : this.lastSource === 'glasses' ? 'glasses touchpad' : '-'),
          'Version:  ' + VERSION,
          '',
          'tap: check again   double tap: back',
        ].slice(-BODY_LINES)
        return { head: headLine('STATUS', clock()), body: lines.join('\n') }
      },
      on: a => { if (a === 'select') void check(); else if (a === 'back') this.pop() },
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

// ---------- flowing scroll ----------
// The lens can only move text by whole lines (the SDK has no pixel offset for text), so "smooth"
// means one line at a time, quickly, slowing down at the end like a flick on a phone.

export type TextView = Screen & { flow: Flow; jump(line: number): void; newest(): number }
export interface Built {
  lines: string[]
  pages: number[]
  newest?: number
  /** Places to jump to, listed in the long press menu before the pages (your ">>" markers). */
  jumps?: Array<{ label: string; line: number }>
}

// ---------- text sizes ----------
// Normal = the glasses' own font. Smaller sizes are drawn on the phone and sent as a picture.
export type TextSize = 'normal' | 'medium' | 'small' | 'tiny'
export const TEXT_SIZES: Array<{ id: TextSize; label: string; px: number | null }> = [
  { id: 'normal', label: 'Normal', px: null },
  { id: 'medium', label: 'Medium', px: 20 },
  { id: 'small', label: 'Small', px: 17 },
  { id: 'tiny', label: 'Tiny', px: 14 },
]
const PIC_PAD = 4
const pictureFont = (px: number) => `${px}px -apple-system, "Helvetica Neue", Arial, sans-serif`
const lineHeight = (px: number) => Math.round(px * 1.25)
export const pictureLines = (px: number) => Math.floor((PIC_H - 2 * PIC_PAD) / lineHeight(px))
let measureCtx: CanvasRenderingContext2D | null = null

/** Wrap text for a picture page, measured with the same font it is drawn with. */
function pictureWrap(text: string, px: number): string[] {
  measureCtx ??= document.createElement('canvas').getContext('2d')!
  measureCtx.font = pictureFont(px)
  const ctx = measureCtx
  return wrapWith(t => ctx.measureText(t).width, text, PIC_W - 2 * PIC_PAD - 4)
}

/** Draw lines as a picture page: white on black (white = brightest on the lens). */
function drawPicture(lines: string[], px: number): HTMLCanvasElement {
  const c = document.createElement('canvas')
  c.width = PIC_W
  c.height = PIC_H
  const g = c.getContext('2d')!
  g.fillStyle = '#000'
  g.fillRect(0, 0, PIC_W, PIC_H)
  g.fillStyle = '#fff'
  g.font = pictureFont(px)
  g.textBaseline = 'top'
  lines.forEach((l, i) => g.fillText(l, PIC_PAD, PIC_PAD + i * lineHeight(px)))
  return c
}

const FLICK_LINES = 6 // one swipe glides this many lines; quick swipes in a row add up
const AUTO_MS = 1400 // tap-to-flow speed: one line every 1.4 s

const sleep = (ms: number) => new Promise(r => setTimeout(r, ms))

export class Flow {
  private remaining = 0
  private dir: 1 | -1 = 1
  private running = false
  private lastSwipe = 0
  auto = false

  constructor(public top: number, private max: () => number, private step: () => Promise<unknown>) {}

  get moving(): boolean { return this.remaining > 0 || this.auto }

  /** A swipe: glide in that direction. A swipe the other way while gliding stops it. */
  flick(dir: 1 | -1): void {
    this.auto = false
    const now = Date.now()
    if (this.remaining > 0 && dir !== this.dir) { this.remaining = 0; this.lastSwipe = now; return }
    const quick = dir === this.dir && now - this.lastSwipe < 900
    this.lastSwipe = now
    this.dir = dir
    this.remaining = Math.min(80, (quick ? this.remaining : 0) + FLICK_LINES * (quick ? 2 : 1))
    void this.loop()
  }

  toggleAuto(): void {
    this.remaining = 0
    this.auto = !this.auto
    this.dir = 1
    void this.loop()
  }

  stop(): void { this.remaining = 0; this.auto = false }

  private async loop(): Promise<void> {
    if (this.running) return
    this.running = true
    try {
      while (this.remaining > 0 || this.auto) {
        const next = Math.min(Math.max(0, this.top + this.dir), this.max())
        if (next === this.top) { this.remaining = 0; this.auto = false; break } // reached the start or the end
        this.top = next
        if (this.remaining > 0) this.remaining--
        await this.step() // waits until the glasses have the new text, so it never runs ahead of them
        const r = this.remaining
        await sleep(this.auto ? AUTO_MS : r >= 6 ? 40 : 40 + (6 - r) * 30) // ease out at the end
      }
    } finally {
      this.running = false
      void this.step() // redraw the header (auto mark off)
    }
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

Two ways to read. Long press to switch; Ghost remembers your choice.

Pages: swipe down or tap for the next page, swipe up for the previous one.

Scroll: swipe and the text flows line by line, like on a phone. Swipe again quickly to go further. Tap to stop it anywhere. Tap again and it flows by itself, slowly, until you tap.

The long press menu also lists every page, so you can jump anywhere.

>> Jump points

Put a line starting with two arrows (>>) in your own file, like ">> Chapter 2". It shows here with a » sign, and the long press menu lists it first, so you can jump straight to it. This line above is one. Double tap: back to your documents.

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
