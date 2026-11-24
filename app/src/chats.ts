// ChatGPT conversations, kept on the phone (IndexedDB) so the glasses can show them any time.
import type { Turn } from './openai'

export interface Convo {
  id: string
  title: string
  turns: Turn[]
  updated: number
  /** Not saved: waiting for ChatGPT / the last error. */
  pending?: boolean
  error?: string
}

export function newConvo(firstQuestion: string): Convo {
  const title = firstQuestion.replace(/\s+/g, ' ').trim().slice(0, 80)
  return { id: `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`, title, turns: [], updated: Date.now() }
}

/** ChatGPT writes Markdown; the lens shows plain text. Keeps the words, drops the marks. */
export function plainText(md: string): string {
  return md
    .replace(/\r\n?/g, '\n')
    .replace(/^\s*```.*$/gm, '')
    .replace(/^#{1,6}\s+/gm, '')
    .replace(/^(\s*)[*+]\s+/gm, '$1- ')
    .replace(/^\s*(---+|\*\*\*+)\s*$/gm, '')
    .replace(/!?\[([^\]]*)\]\([^)]*\)/g, '$1')
    .replace(/(\*\*|__)(.+?)\1/g, '$2')
    .replace(/`([^`]*)`/g, '$1')
    .replace(/\n{3,}/g, '\n\n')
    .trim()
}

/** Shrink a photo (a file, or a data: URL) to a small JPEG (max 1280 px) so it is quick and cheap to send. */
export async function photoToJpeg(file: File | string, max = 1280): Promise<string> {
  const url = typeof file === 'string' ? file : URL.createObjectURL(file)
  try {
    const img = new Image()
    img.src = url
    await img.decode().catch(() => { throw new Error('This picture can\'t be opened. Try a JPEG or PNG.') })
    const scale = Math.min(1, max / Math.max(img.naturalWidth, img.naturalHeight))
    const canvas = document.createElement('canvas')
    canvas.width = Math.round(img.naturalWidth * scale)
    canvas.height = Math.round(img.naturalHeight * scale)
    canvas.getContext('2d')!.drawImage(img, 0, 0, canvas.width, canvas.height)
    return canvas.toDataURL('image/jpeg', 0.8)
  } finally {
    if (typeof file !== 'string') URL.revokeObjectURL(url)
  }
}

// ---------- storage ----------
const DB = 'ghost-chats', STORE = 'chats'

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

export const chatStore = {
  all: () => run<Convo[]>('readonly', s => s.getAll() as IDBRequest<Convo[]>).then(c => c.sort((a, b) => b.updated - a.updated)),
  put: (c: Convo) => {
    const { pending: _p, error: _e, ...saved } = c
    return run('readwrite', s => s.put(saved))
  },
  remove: (id: string) => run('readwrite', s => s.delete(id)),
}
