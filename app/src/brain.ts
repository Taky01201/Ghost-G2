// Talks to the Ghost brain running on your own PC (reached through Tailscale).
// The OpenAI key never lives in the app: the brain holds it and calls ChatGPT.

export interface BrainSettings { url: string; key: string }
export interface Turn { role: 'user' | 'assistant'; content: string }

export const DEFAULT_BRAIN: BrainSettings = {
  url: (import.meta.env.VITE_BRAIN_URL as string | undefined) || 'http://localhost:8787',
  key: (import.meta.env.VITE_BRAIN_KEY as string | undefined) || '',
}

export class Brain {
  constructor(public settings: BrainSettings) {}

  private async call<T>(path: string, body?: unknown, timeoutMs = 90_000): Promise<T> {
    const ctrl = new AbortController()
    const timer = setTimeout(() => ctrl.abort(), timeoutMs)
    try {
      const res = await fetch(this.settings.url.replace(/\/+$/, '') + path, {
        method: body === undefined ? 'GET' : 'POST',
        headers: { 'Content-Type': 'application/json', 'X-Ghost-Key': this.settings.key },
        body: body === undefined ? undefined : JSON.stringify(body),
        signal: ctrl.signal,
      })
      const data = await res.json().catch(() => ({}))
      if (!res.ok) throw new Error((data as { error?: string }).error || `Brain answered ${res.status}`)
      return data as T
    } catch (e) {
      if ((e as Error).name === 'AbortError') throw new Error('The brain took too long to answer.')
      if (e instanceof TypeError) throw new Error('Can\'t reach the brain. Is your PC on, and Tailscale connected?')
      throw e
    } finally {
      clearTimeout(timer)
    }
  }

  health(): Promise<{ ok: boolean; ai: boolean; model?: string; version: string }> {
    return this.call('/api/health', undefined, 8000)
  }

  ask(question: string, history: Turn[] = [], image?: string): Promise<{ answer: string }> {
    return this.call('/api/ask', { question, history, image })
  }
}
