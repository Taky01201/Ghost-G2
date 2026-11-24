// Text layout for the G2 lens, using Even's own glyph widths (@evenrealities/pretext),
// so what we wrap here wraps the same way on the glasses.
import { getTextWidth, pxTruncate } from '@evenrealities/pretext'

export const LINE_H = 27

/** Greedy word wrap to pixel width with the glasses' font. Long words are cut by character. Keeps empty lines. */
export function wrapLines(text: string, maxW: number): string[] {
  return wrapWith(getTextWidth, text, maxW)
}

/** The same wrap with any width function (e.g. a phone font for picture pages). */
export function wrapWith(getTextWidth: (s: string) => number, text: string, maxW: number): string[] {
  const out: string[] = []
  for (const para of text.replace(/\r\n?/g, '\n').split('\n')) {
    if (!para.trim()) { out.push(''); continue }
    let line = ''
    for (const raw of para.split(/ +/)) {
      let word = raw
      while (getTextWidth(word) > maxW) {
        // hard-break a word that can never fit
        let cut = word.length - 1
        while (cut > 1 && getTextWidth(word.slice(0, cut)) > maxW) cut--
        if (line) { out.push(line); line = '' }
        out.push(word.slice(0, cut))
        word = word.slice(cut)
      }
      const next = line ? line + ' ' + word : word
      if (getTextWidth(next) <= maxW) line = next
      else { out.push(line); line = word }
    }
    out.push(line)
  }
  return out
}

/** "left ........ right" filled with spaces to the pixel width. */
export function spread(left: string, right: string, maxW: number): string {
  if (!right) return fit(left, maxW)
  const rw = getTextWidth(right)
  const l = fit(left, Math.max(20, maxW - rw - 12))
  const space = getTextWidth(' ') || 5
  const n = Math.max(1, Math.floor((maxW - getTextWidth(l) - rw) / space))
  return l + ' '.repeat(n) + right
}

/** Cut to fit the width, adding "..." when cut. */
export function fit(text: string, maxW: number): string {
  return pxTruncate(text, maxW)
}

/** The END of a string that fits (for a text cursor showing the latest typed words). */
export function tail(text: string, maxW: number): string {
  if (getTextWidth(text) <= maxW) return text
  let i = 0
  while (i < text.length && getTextWidth('...' + text.slice(i)) > maxW) i++
  return '...' + text.slice(i)
}
