// Draws screens on the lens. Every screen is the same two text containers:
//   head: one dim line at the top (title + status)
//   body: 8 lines below it
//   touch: an empty box behind both that receives all input
// We draw lists ourselves (a "▶" cursor) instead of the firmware list, so the
// selection survives updates and every change goes through the fast, flicker-free
// textContainerUpgrade path. A full rebuild only happens once, at start.
//
// Picture mode (small text in documents and chats): the body is a picture drawn on the phone
// with a smaller font, sent as 4 image tiles (an image box is at most 288x144). Switching
// between text and picture mode rebuilds the page once.
//
// Scroll mode (documents and chats set to Scroll): the BODY box receives the swipes, so the
// glasses scroll its text themselves, smoothly. It only tells us when you swipe past an end.
import {
  CreateStartUpPageContainer,
  ImageContainerProperty,
  ImageRawDataUpdate,
  ImageRawDataUpdateResult,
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

/** The picture area under the head line, in picture mode. */
export const PIC_W = W
export const PIC_H = H - HEAD_H
const TILE_W = PIC_W / 2
const TILE_H = PIC_H / 2
const TILES = [0, 1, 2, 3].map(i => ({
  containerID: 10 + i, containerName: 'pic' + i,
  x: (i % 2) * TILE_W, y: Math.floor(i / 2) * TILE_H,
}))

type Mode = 'text' | 'picture' | 'scroll'

export class Ui {
  private ready: Promise<boolean>
  private queue: Promise<unknown> = Promise.resolve()
  private last = { head: '', body: '' }
  private mode: Mode = 'text'
  private tiles: string[] = []
  /** Which image format the glasses took (the docs only say "grayscale bytes"): PNG first, raw gray if not. */
  private format: 'png' | 'raw' | null = null

  constructor(private bridge: EvenAppBridge) {
    this.ready = this.create()
  }

  private page(mode: Mode) {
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
    if (mode === 'picture') {
      // every container needs its own layer number, or the page is refused
      const imageObject = TILES.map((t, i) => new ImageContainerProperty({
        xPosition: t.x, yPosition: HEAD_H + t.y, width: TILE_W, height: TILE_H,
        containerID: t.containerID, containerName: t.containerName, zOrderIndex: 3 + i,
      }))
      return { containerTotalNum: 6, textObject: [touch, head], imageObject }
    }
    const scroll = mode === 'scroll'
    const body = new TextContainerProperty({
      xPosition: 0, yPosition: HEAD_H, width: W, height: H - HEAD_H,
      borderWidth: 0, borderColor: 0, paddingLength: PAD,
      ...BODY, content: ' ', isEventCapture: scroll ? 1 : 0, zOrderIndex: 3,
    })
    // exactly one box may capture input: in scroll mode it is the text itself, so no touch box
    return scroll
      ? { containerTotalNum: 2, textObject: [head, body] }
      : { containerTotalNum: 3, textObject: [touch, head, body] }
  }

  private async setMode(mode: Mode): Promise<void> {
    if (mode === this.mode) return
    const ok = await this.bridge.rebuildPageContainer(new RebuildPageContainer(this.page(mode)))
    if (!ok) console.error('Ghost: could not switch to', mode)
    this.mode = mode
    this.last = { head: '', body: '' }
    this.tiles = []
  }

  private async sendTile(i: number, tile: HTMLCanvasElement): Promise<void> {
    const t = TILES[i]
    const url = tile.toDataURL('image/png')
    if (url === this.tiles[i]) return // unchanged (blank areas, same page)
    const send = (imageData: number[]) => this.bridge.updateImageRawData(
      new ImageRawDataUpdate({ containerID: t.containerID, containerName: t.containerName, imageData }))
    let result: ImageRawDataUpdateResult | null = null
    if (this.format !== 'raw') {
      const bin = atob(url.slice(url.indexOf(',') + 1))
      const png = new Array<number>(bin.length)
      for (let k = 0; k < bin.length; k++) png[k] = bin.charCodeAt(k)
      result = await send(png)
      if (result === ImageRawDataUpdateResult.success) this.format = 'png'
    }
    if (result !== ImageRawDataUpdateResult.success && this.format !== 'png') {
      const d = tile.getContext('2d')!.getImageData(0, 0, TILE_W, TILE_H).data
      const raw = new Array<number>(TILE_W * TILE_H)
      for (let k = 0; k < raw.length; k++) raw[k] = d[k * 4]
      result = await send(raw)
      if (result === ImageRawDataUpdateResult.success) this.format = 'raw'
    }
    if (result === ImageRawDataUpdateResult.success) this.tiles[i] = url
    else console.error('Ghost: picture not taken by the glasses', result)
  }

  private async create(): Promise<boolean> {
    // Swipes go to an EMPTY full-screen box behind everything. The glasses animate the box that
    // receives swipes (their own scrolling); because it is empty, that movement is invisible.
    // The text sits in boxes that never receive input, so only Ghost changes them, a page at a time.
    const page = this.page('text')
    const result = await this.bridge.createStartUpPageContainer(new CreateStartUpPageContainer(page))
    if (result === StartUpPageCreateResult.success) return true
    // The start page can only be created once per run. After a page reload (dev hot-reload,
    // or the WebView coming back) it already exists, so rebuild it instead.
    const rebuilt = await this.bridge.rebuildPageContainer(new RebuildPageContainer(page))
    if (!rebuilt) console.error('Ghost: could not create or rebuild the page', result)
    return rebuilt
  }

  /**
   * Draw a screen: body is text, or a picture (canvas of PIC_W x PIC_H) for small text.
   * Unchanged parts are not sent again. Writes are serialized (no races on fast taps).
   */
  draw(head: string, body: string | HTMLCanvasElement | { scroll: string }): Promise<unknown> {
    this.queue = this.queue.then(async () => {
      if (!(await this.ready)) return
      const mode: Mode = typeof body === 'string' ? 'text' : body instanceof HTMLCanvasElement ? 'picture' : 'scroll'
      await this.setMode(mode)
      const text = typeof body === 'string' ? body : body instanceof HTMLCanvasElement ? '' : body.scroll
      if (head !== this.last.head) {
        await this.bridge.textContainerUpgrade(new TextContainerUpgrade({ ...HEAD, content: head || ' ' }))
        this.last.head = head
      }
      if (body instanceof HTMLCanvasElement) {
        for (let i = 0; i < TILES.length; i++) {
          const tile = document.createElement('canvas')
          tile.width = TILE_W
          tile.height = TILE_H
          tile.getContext('2d')!.drawImage(body, -TILES[i].x, -TILES[i].y)
          await this.sendTile(i, tile)
        }
      } else if (text !== this.last.body) {
        await this.bridge.textContainerUpgrade(new TextContainerUpgrade({ ...BODY, content: text || ' ' }))
        this.last.body = text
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
