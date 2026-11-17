// Small saved values (settings, shopping list) in the Even app's storage for this plugin.
// Falls back to the browser's localStorage when the bridge call fails (e.g. a plain browser).
import type { EvenAppBridge } from '@evenrealities/even_hub_sdk'

export class Store {
  constructor(private bridge: EvenAppBridge | null) {}

  async get<T>(key: string, fallback: T): Promise<T> {
    let raw = ''
    try { raw = this.bridge ? await this.bridge.getLocalStorage(key) : '' } catch { /* use browser storage */ }
    if (!raw) { try { raw = window.localStorage.getItem(key) || '' } catch { raw = '' } }
    if (!raw) return fallback
    try { return JSON.parse(raw) as T } catch { return fallback }
  }

  async set(key: string, value: unknown): Promise<void> {
    const raw = JSON.stringify(value)
    try { if (this.bridge) await this.bridge.setLocalStorage(key, raw) } catch { /* ignore */ }
    try { window.localStorage.setItem(key, raw) } catch { /* ignore */ }
  }
}
