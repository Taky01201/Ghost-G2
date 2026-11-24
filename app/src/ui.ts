// Draws screens on the lens. Every screen is the same two text containers:
//   head: one dim line at the top (title + status)
//   body: 8 lines below it
//   touch: an empty box behind both that receives all input
// We draw lists ourselves (a "▶" cursor) instead of the firmware list, so the
// selection survives updates and every change goes through the fast, flicker-free
// textContainerUpgrade path. A full rebuild only happens once, at start.
import {
  CreateStartUpPageContainer,
  RebuildPageContainer,
  StartUpPageCreateResult,
  TextContainerProperty,
  TextContainerUpgrade,
  type EvenAppBridge,
} from '@evenrealities/even_hub_sdk'
import { LINE_H, fit, spread, wrapLines } from './glyph'

export const W = 576
export const H = 288
const PAD = 4
const HEAD_H = 36 // one 27 px line + padding; any less and the firmware draws a scroll bar
// Safety margins. If the body text is even one line longer than the box, the firmware starts
// scrolling it by itself and fights our own scrolling (jumpy, missed swipes on real glasses).
// So we wrap a bit narrower than the box and show one line less than would fit.
export const INNER_W = W - 2 * PAD - 28
export const BODY_LINES = Math.floor((H - HEAD_H - 2 * PAD) / LINE_H) - 1 // 8

const HEAD = { containerID: 1, containerName: 'head' }
const BODY = { containerID: 2, containerName: 'body' }
const TOUCH = { containerID: 3, containerName: 'touch' }

export class Ui {
  private ready: Promise<boolean>
  private queue: Promise<unknown> = Promise.resolve()
  private last = { head: '', body: '' }

  constructor(private bridge: EvenAppBridge) {
    this.ready = this.create()
  }

  private async create(): Promise<boolean> {
    // Swipes go to an EMPTY full-screen box behind everything. The glasses animate the box that
    // receives swipes (their own scrolling); because it is empty, that movement is invisible.
    // The text sits in boxes that never receive input, so only Ghost changes them, a page at a time.
    const touch = new TextContainerProperty({
      xPosition: 0, yPosition: 0, width: W, height: H,
      borderWidth: 0, borderColor: 0, paddingLength: 0,
      ...TOUCH, content: ' ', isEventCapture: 1, zOrderIndex: 1,
    })
    const head = new TextContainerProperty({
      xPosition: 0, yPosition: 0, width: W, height: HEAD_H,
      borderWidth: 0, borderColor: 0, paddingLength: PAD,
      ...HEAD, content: ' ', textColor: 2, isEventCapture: 0, zOrderIndex: 2,
    })
    const body = new TextContainerProperty({
      xPosition: 0, yPosition: HEAD_H, width: W, height: H - HEAD_H,
      borderWidth: 0, borderColor: 0, paddingLength: PAD,
      ...BODY, content: ' ', isEventCapture: 0, zOrderIndex: 3,
    })
    const textObject = [touch, head, body]
    const result = await this.bridge.createStartUpPageContainer(
      new CreateStartUpPageContainer({ containerTotalNum: 3, textObject }),
    )
    if (result === StartUpPageCreateResult.success) return true
    // The start page can only be created once per run. After a page reload (dev hot-reload,
    // or the WebView coming back) it already exists, so rebuild it instead.
    const rebuilt = await this.bridge.rebuildPageContainer(
      new RebuildPageContainer({ containerTotalNum: 3, textObject }),
    )
    if (!rebuilt) console.error('Ghost: could not create or rebuild the page', result)
    return rebuilt
  }

  /** Draw a screen. Unchanged parts are not sent again. Writes are serialized (no races on fast taps). */
  draw(head: string, body: string): Promise<unknown> {
    this.queue = this.queue.then(async () => {
      if (!(await this.ready)) return
      if (head !== this.last.head) {
        await this.bridge.textContainerUpgrade(new TextContainerUpgrade({ ...HEAD, content: head || ' ' }))
        this.last.head = head
      }
      if (body !== this.last.body) {
        await this.bridge.textContainerUpgrade(new TextContainerUpgrade({ ...BODY, content: body || ' ' }))
        this.last.body = body
      }
    }).catch(e => console.error('Ghost: draw failed', e))
    return this.queue
  }

  async exit(): Promise<void> {
    await this.bridge.shutDownPageContainer(1) // system "exit?" confirmation, required on the root page
  }
}

/** Header line: title on the left, status on the right. */
export function headLine(title: string, right = ''): string {
  return spread(title, right, INNER_W)
}

/** A list with a cursor. Keeps the selected row on screen; shows ▲/▼ when there is more. */
export function listBody(items: string[], selected: number, top: number, lines = BODY_LINES): { text: string; top: number } {
  if (selected < top) top = selected
  if (selected >= top + lines) top = selected - lines + 1
  top = Math.max(0, Math.min(top, Math.max(0, items.length - lines)))
  const rows = items.slice(top, top + lines).map((it, i) => {
    const idx = top + i
    const mark = idx === selected ? '▶ ' : '    '
    let row = fit(mark + it, INNER_W - 18)
    if (i === 0 && top > 0) row = spread(row, '▲', INNER_W)
    if (i === lines - 1 && top + lines < items.length) row = spread(row, '▼', INNER_W)
    return row
  })
  return { text: rows.join('\n'), top }
}

/** Plain text, already wrapped to the lens width. */
export function wrapBody(text: string): string[] {
  return wrapLines(text, INNER_W)
}
