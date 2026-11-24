// Documents: text pulled out of a file on the phone, kept on the phone (IndexedDB), read on the glasses.
// Word for word, no AI. Headings are kept so the reader can jump to them.

export interface Block { h: number; t: string } // h = 0 paragraph, 1..3 heading level, 9 = your ">>" marker
export interface Doc {
  id: string; name: string; blocks: Block[]; added: number; chars: number
  /** Old line-based place (before 0.8.4), no longer used. */
  top: number
  /** Where you stopped reading: character position in the laid-out text. */
  at?: number
}

/** A line starting with ">>" in your file is a jump point: ">> Chapter 2". */
export const MARKER = /^\s*>>\s*(.+?)\s*$/
export const MARK_H = 9

/** Split every ">>" line out of the paragraphs into its own marker block. */
function splitMarkers(blocks: Block[]): Block[] {
  const out: Block[] = []
  for (const b of blocks) {
    if (b.h) { out.push(b); continue }
    let para: string[] = []
    const flush = () => { if (para.join('').trim()) out.push({ h: 0, t: para.join('\n').trim() }); para = [] }
    for (const line of b.t.split('\n')) {
      const m = line.match(MARKER)
      if (m) { flush(); out.push({ h: MARK_H, t: m[1] }) } else para.push(line)
    }
    flush()
  }
  return out
}

// ---------- reading files ----------
export async function readFile(file: File): Promise<Doc> {
  const ext = (file.name.split('.').pop() || '').toLowerCase()
  let blocks: Block[]
  if (ext === 'md' || ext === 'markdown') blocks = parseMarkdown(await file.text())
  else if (ext === 'txt' || file.type.startsWith('text/')) blocks = parsePlain(await file.text())
  else if (ext === 'pdf' || file.type === 'application/pdf') blocks = await parsePdf(await file.arrayBuffer())
  else throw new Error('Only .pdf, .txt and .md files.')
  blocks = blocks.filter(b => b.t.trim())
  if (!blocks.length) throw new Error('No text found in this file.')
  return {
    id: `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`,
    name: file.name.replace(/\.(md|markdown|txt|pdf)$/i, ''),
    blocks, added: Date.now(), top: 0,
    chars: blocks.reduce((n, b) => n + b.t.length, 0),
  }
}

/**
 * PDF to reading text with Mozilla's pdf.js (loaded only when a PDF is opened).
 * Text only: pictures and scanned pages (images of text) have no text to pull out.
 * Each page becomes a "Page N" heading, so Contents can jump to any page.
 */
export async function parsePdf(data: ArrayBuffer): Promise<Block[]> {
  const pdfjs = await import('pdfjs-dist')
  const worker = (await import('pdfjs-dist/build/pdf.worker.min.mjs?url')).default
  pdfjs.GlobalWorkerOptions.workerSrc = worker
  const pdf = await pdfjs.getDocument({ data: new Uint8Array(data) }).promise
  type Line = { text: string; y: number; size: number }
  // 1. Rebuild the text lines of every page from pdf.js's text pieces.
  const pages: Array<{ n: number; lines: Line[] }> = []
  for (let n = 1; n <= pdf.numPages; n++) {
    const page = await pdf.getPage(n)
    const content = await page.getTextContent()
    const lines: Line[] = []
    let cur = '', y: number | null = null, size = 0
    for (const item of content.items) {
      if (!('str' in item)) continue
      const iy = item.transform[5], isize = Math.abs(item.transform[3]) || 10
      if (y !== null && Math.abs(iy - y) > isize * 0.5 && cur.trim()) { lines.push({ text: cur, y, size }); cur = '' }
      cur += item.str
      y = iy; size = Math.max(size, isize)
      if (item.hasEOL) { if (cur.trim()) lines.push({ text: cur, y: iy, size }); cur = ''; y = null; size = 0 }
    }
    if (cur.trim()) lines.push({ text: cur, y: y ?? 0, size })
    page.cleanup()
    if (lines.length) pages.push({ n, lines })
  }
  // 2. Body text size = the size most of the document's characters are written in.
  const bySize = new Map<number, number>()
  for (const p of pages) for (const l of p.lines) bySize.set(Math.round(l.size), (bySize.get(Math.round(l.size)) || 0) + l.text.length)
  const body = [...bySize.entries()].sort((a, b) => b[1] - a[1])[0]?.[0] || 10
  const headingLevel = (ln: Line) =>
    ln.size >= body * 1.25 && ln.text.trim().length <= 90 ? (ln.size >= body * 1.6 ? 1 : 2) : 0
  // 3. Paragraphs from the gaps between lines; clearly bigger short lines become headings.
  const out: Block[] = []
  for (const { n, lines } of pages) {
    out.push({ h: 3, t: `Page ${n}` })
    let para = ''
    lines.forEach((ln, i) => {
      const text = ln.text.replace(/\s+/g, ' ').trim()
      const mark = text.match(MARKER)
      if (mark) { if (para) { out.push({ h: 0, t: para }); para = '' } out.push({ h: MARK_H, t: mark[1] }); return }
      const h = headingLevel(ln)
      if (h) { if (para) { out.push({ h: 0, t: para }); para = '' } out.push({ h, t: text }); return }
      const prev = lines[i - 1]
      const gap = prev ? Math.abs(prev.y - ln.y) : 0
      const newPara = prev && (gap > Math.max(prev.size, ln.size) * 1.6 || Math.abs(prev.size - ln.size) > body * 0.2)
      if (newPara && para) { out.push({ h: 0, t: para }); para = '' }
      if (!para) para = text
      else if (/[A-Za-zÀ-ž]-$/.test(para)) para = para.slice(0, -1) + text // "exam-" + "ple"
      else para += ' ' + text
    })
    if (para) out.push({ h: 0, t: para })
  }
  await pdf.destroy()
  if (!out.some(b => b.h === 0)) throw new Error('This PDF has no text (it may be scanned pictures).')
  return out
}

export function parsePlain(text: string): Block[] {
  return splitMarkers(text.replace(/\r\n?/g, '\n').split(/\n\s*\n/).map(p => ({ h: 0, t: p.replace(/[ \t]+\n/g, '\n').trim() })))
}

/** Markdown to plain reading text: headings kept as headings, formatting marks removed. */
export function parseMarkdown(md: string): Block[] {
  const out: Block[] = []
  let para: string[] = []
  let inCode = false
  const flush = () => { if (para.length) { out.push({ h: 0, t: para.join('\n') }); para = [] } }
  for (const raw of md.replace(/\r\n?/g, '\n').split('\n')) {
    if (/^\s*(```|~~~)/.test(raw)) { inCode = !inCode; if (!inCode) flush(); continue }
    if (inCode) { para.push(raw); continue }
    const line = raw.trimEnd()
    const head = line.match(/^(#{1,6})\s+(.*?)\s*#*\s*$/)
    if (head) { flush(); out.push({ h: Math.min(3, head[1].length), t: inline(head[2]) }); continue }
    if (!line.trim()) { flush(); continue }
    if (/^\s*([-*_])\s*\1\s*\1[\s\-*_]*$/.test(line)) { flush(); continue } // horizontal rule
    const item = line.match(/^(\s*)([-*+]|\d+[.)])\s+(.*)$/)
    if (item) { para.push(item[1] + (/\d/.test(item[2]) ? item[2] : '-') + ' ' + inline(item[3])); continue }
    para.push(MARKER.test(line) ? line : inline(line.replace(/^\s*>\s?/, '')))
  }
  flush()
  return splitMarkers(out)
}

function inline(s: string): string {
  return s
    .replace(/!\[([^\]]*)\]\([^)]*\)/g, (_, alt) => alt ? `[image: ${alt}]` : '[image]')
    .replace(/\[([^\]]+)\]\([^)]*\)/g, '$1')
    .replace(/`([^`]+)`/g, '$1')
    .replace(/(\*\*|__)(.+?)\1/g, '$2')
    .replace(/(^|[^\w*])[*_]([^*_\n]+)[*_](?=[^\w*]|$)/g, '$1$2')
    .replace(/~~(.+?)~~/g, '$1')
    .replace(/<[^>]+>/g, '')
}

// ---------- storage on the phone (IndexedDB: survives restarts, room for big files) ----------
const DB = 'ghost-docs', STORE = 'docs'

function open(): Promise<IDBDatabase> {
  return new Promise((resolve, reject) => {
    const req = indexedDB.open(DB, 1)
    req.onupgradeneeded = () => req.result.createObjectStore(STORE, { keyPath: 'id' })
    req.onsuccess = () => resolve(req.result)
    req.onerror = () => reject(req.error)
  })
}

function run<T>(mode: IDBTransactionMode, fn: (s: IDBObjectStore) => IDBRequest<T>): Promise<T> {
  return open().then(db => new Promise<T>((resolve, reject) => {
    const tx = db.transaction(STORE, mode)
    const req = fn(tx.objectStore(STORE))
    req.onsuccess = () => resolve(req.result)
    req.onerror = () => reject(req.error)
  }))
}

export const docStore = {
  all: () => run<Doc[]>('readonly', s => s.getAll() as IDBRequest<Doc[]>).then(d => d.sort((a, b) => b.added - a.added)),
  put: (d: Doc) => run('readwrite', s => s.put(d)),
  remove: (id: string) => run('readwrite', s => s.delete(id)),
}

/** Wrapped lines for the reader, plus where each heading / ">>" marker starts. */
export function layout(doc: Doc, wrap: (t: string) => string[]): { lines: string[]; heads: Array<{ h: number; t: string; line: number }> } {
  const lines: string[] = []
  const heads: Array<{ h: number; t: string; line: number }> = []
  doc.blocks.forEach((b, i) => {
    if (i) lines.push('')
    if (b.h) heads.push({ h: b.h, t: b.t, line: lines.length })
    lines.push(...wrap(b.h === MARK_H ? '» ' + b.t : b.h ? b.t.toUpperCase() : b.t))
  })
  return { lines, heads }
}
