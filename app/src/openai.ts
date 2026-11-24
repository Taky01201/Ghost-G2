// Talks to ChatGPT (OpenAI's API) straight from the phone. The API key is typed on the Ghost
// phone page and saved only on this phone. A question is sent only when you press Send.

export interface Turn {
  role: 'user' | 'assistant'
  content: string
  /** Photos sent with this message (small JPEGs as data: URLs). */
  images?: string[]
  /** Older chats (0.4.1) kept a single photo here. */
  image?: string
}

export function turnImages(t: Turn): string[] {
  return t.images ?? (t.image ? [t.image] : [])
}
export interface AiSettings { key: string; model: string }

export const DEFAULT_AI: AiSettings = { key: (import.meta.env.VITE_OPENAI_KEY as string | undefined) || '', model: 'gpt-5-mini' }
const API = (import.meta.env.VITE_OPENAI_URL as string | undefined) || 'https://api.openai.com/v1'
const SYSTEM = 'You are ChatGPT, talking with Taki. He may read your answers on small smart glasses, ' +
  'so prefer short paragraphs and simple lists; avoid tables and wide code blocks unless he asks for them. ' +
  'When he sends photos, look for tasks, exercises or questions in them and do ALL of them right away, ' +
  'in the order they appear, numbered like in the photo, ending each with its answer on its own line ' +
  '("Answer: ..."). Do not ask what he wants first. If a photo has no task in it, say briefly what it shows. ' +
  'If he writes his own instructions with the photos, follow those instead.'

async function call<T>(s: AiSettings, path: string, body?: unknown, timeoutMs = 120_000): Promise<T> {
  if (!s.key) throw new Error('No OpenAI key yet. Add it on the Ghost page on your phone.')
  const ctrl = new AbortController()
  const timer = setTimeout(() => ctrl.abort(), timeoutMs)
  try {
    const res = await fetch(API + path, {
      method: body === undefined ? 'GET' : 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${s.key}` },
      body: body === undefined ? undefined : JSON.stringify(body),
      signal: ctrl.signal,
    })
    const data = await res.json().catch(() => ({})) as { error?: { message?: string; code?: string } }
    if (!res.ok) {
      if (res.status === 401) throw new Error('OpenAI didn\'t accept the key. Check it on the phone page.')
      if (res.status === 429) throw new Error(data.error?.code === 'insufficient_quota'
        ? 'No OpenAI credit left. Add credit at platform.openai.com (Billing).'
        : 'Too many requests. Wait a moment and try again.')
      if (res.status === 404) throw new Error(`OpenAI doesn't know the model "${s.model}". Change it on the phone page.`)
      throw new Error(data.error?.message || `OpenAI answered ${res.status}.`)
    }
    return data as T
  } catch (e) {
    if ((e as Error).name === 'AbortError') throw new Error('ChatGPT took too long to answer.')
    if (e instanceof TypeError) throw new Error('Can\'t reach OpenAI. Is the phone online?')
    throw e
  } finally {
    clearTimeout(timer)
  }
}

/** Send the conversation (the last 40 messages) and get ChatGPT's next answer. */
export async function chat(s: AiSettings, turns: Turn[]): Promise<string> {
  const recent = turns.slice(-40)
  // Photos cost tokens every time they are sent, so only those in the last 6 messages go along;
  // older ones become "[photo]".
  const messages = [{ role: 'system', content: SYSTEM }, ...recent.map((t, i) => {
    const imgs = turnImages(t)
    if (!imgs.length) return { role: t.role, content: t.content }
    if (i < recent.length - 6) return { role: t.role, content: `[${imgs.length} photo${imgs.length > 1 ? 's' : ''}] ` + t.content }
    return {
      role: t.role,
      content: [{ type: 'text', text: t.content }, ...imgs.map(url => ({ type: 'image_url', image_url: { url } }))],
    }
  })]
  const r = await call<{ choices?: Array<{ message?: { content?: string } }> }>(s, '/chat/completions', { model: s.model, messages })
  const text = r.choices?.[0]?.message?.content?.trim()
  if (!text) throw new Error('ChatGPT sent an empty answer. Try again.')
  return text
}

/** Free check: is the key accepted and does the model exist? */
export async function checkAi(s: AiSettings): Promise<void> {
  await call(s, '/models/' + encodeURIComponent(s.model), undefined, 15_000)
}
