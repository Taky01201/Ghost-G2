// The phone side of Ghost: the page you see inside the Even app on your iPhone.
// It is the fallback keyboard (ask from the phone, add shopping items) and the settings.
import type { App } from './app'
import { readFile } from './docs'

const $ = <T extends HTMLElement>(id: string) => document.getElementById(id) as T

export function mountPhonePage(app: App): void {
  const root = $('app')
  root.innerHTML = `
    <header><h1>Ghost</h1><p>Your app on the G2. Use the glasses touchpad or the R1 ring; this page is the backup keyboard and the settings.</p></header>

    <section>
      <h2>Documents</h2>
      <p class="hint">Pick a .pdf, .txt or .md file. The text stays on this phone; read it on the glasses under Documents.</p>
      <label class="pick">Add a file<input id="docFile" type="file" accept=".pdf,.txt,.md,.markdown,application/pdf,text/plain,text/markdown" multiple></label>
      <p id="docMsg" class="hint"></p>
      <ul id="docList"></ul>
    </section>

    <section>
      <h2>Scrolling</h2>
      <label>How the text moves
        <select id="scrollMode">
          <option value="lines">Step by step: each swipe moves the text (recommended)</option>
          <option value="smooth">Smooth: the glasses scroll, the next part loads at the end (test)</option>
        </select>
      </label>
      <label id="stepWrap">Each swipe moves
        <select id="step"><option value="1">1 line</option><option value="3">3 lines</option><option value="8">a whole screen</option></select>
      </label>
      <p class="hint">Changes apply the next time you open a document.</p>
    </section>

    <section>
      <h2>Ask from the phone</h2>
      <textarea id="q" rows="3" placeholder="Type a question; the answer appears on the glasses"></textarea>
      <button id="ask">Ask</button>
    </section>

    <section>
      <h2>Shopping list</h2>
      <form id="shopForm"><input id="shopItem" placeholder="Add an item" autocomplete="off"><button>Add</button></form>
      <ul id="shopList"></ul>
    </section>

    <section>
      <h2>Ready-made questions</h2>
      <p class="hint">One per line. They appear under Ask AI on the glasses.</p>
      <textarea id="presets" rows="4"></textarea>
      <button id="savePresets">Save questions</button>
    </section>

    <section>
      <h2>Brain on your PC</h2>
      <label>Address <input id="url" placeholder="https://your-pc.your-tailnet.ts.net" autocomplete="off"></label>
      <label>Access key <input id="key" type="password" placeholder="The GHOST_KEY from the brain's .env" autocomplete="off"></label>
      <button id="saveBrain">Save</button>
      <p id="saved" class="hint"></p>
    </section>`

  const render = () => {
    const docs = $('docList')
    docs.innerHTML = ''
    app.docs.forEach(d => {
      const li = document.createElement('li')
      const label = document.createElement('span')
      label.textContent = `${d.name}  (${Math.max(1, Math.round(d.chars / 1000))}k characters)`
      const rm = document.createElement('button')
      rm.textContent = 'Remove'
      rm.className = 'small'
      rm.onclick = () => { void app.removeDoc(d.id) }
      li.append(label, rm)
      docs.append(li)
    })
    if (!app.docs.length) docs.innerHTML = '<li class="hint">No documents yet.</li>'

    const ul = $('shopList')
    ul.innerHTML = ''
    app.shop.forEach((it, i) => {
      const li = document.createElement('li')
      const label = document.createElement('span')
      label.textContent = (it.done ? '✓ ' : '') + it.text
      if (it.done) label.className = 'done'
      const rm = document.createElement('button')
      rm.textContent = 'Remove'
      rm.className = 'small'
      rm.onclick = () => { app.shop.splice(i, 1); void app.saveShop(); app.draw() }
      li.append(label, rm)
      ul.append(li)
    })
    if (!app.shop.length) ul.innerHTML = '<li class="hint">Nothing on the list yet.</li>'
    ;($('presets') as HTMLTextAreaElement).value = app.presets.join('\n')
    ;($('url') as HTMLInputElement).value = app.brain.settings.url
  }
  app.onChange = render

  const modeSel = $('scrollMode') as HTMLSelectElement
  const stepSel = $('step') as HTMLSelectElement
  const showStep = () => { $('stepWrap').hidden = modeSel.value !== 'lines' }
  modeSel.value = app.settings.scroll
  stepSel.value = String(app.settings.step)
  showStep()
  const saveScroll = () => {
    app.settings.scroll = modeSel.value === 'lines' ? 'lines' : 'smooth'
    app.settings.step = Number(stepSel.value) || 1
    showStep()
    void app.saveSettings()
  }
  modeSel.onchange = saveScroll
  stepSel.onchange = saveScroll

  $('docFile').onchange = async e => {
    const input = e.target as HTMLInputElement
    const msg = $('docMsg')
    for (const file of Array.from(input.files || [])) {
      msg.textContent = `Reading ${file.name}...`
      try {
        const doc = await readFile(file)
        await app.addDoc(doc)
        msg.textContent = `Added "${doc.name}". Open Documents on the glasses.`
      } catch (err) {
        msg.textContent = `Couldn't add ${file.name}: ${(err as Error).message}`
      }
    }
    input.value = ''
  }

  $('ask').onclick = () => {
    const box = $('q') as HTMLTextAreaElement
    app.askFromPhone(box.value)
    box.value = ''
  }
  $('shopForm').onsubmit = e => {
    e.preventDefault()
    const input = $('shopItem') as HTMLInputElement
    app.addShop(input.value)
    input.value = ''
  }
  $('savePresets').onclick = () => {
    app.presets = ($('presets') as HTMLTextAreaElement).value.split('\n').map(s => s.trim()).filter(Boolean).slice(0, 12)
    void app.savePresets()
    app.draw()
  }
  $('saveBrain').onclick = async () => {
    const url = ($('url') as HTMLInputElement).value.trim()
    const key = ($('key') as HTMLInputElement).value.trim()
    await app.setBrain({ url, key: key || app.brain.settings.key })
    $('saved').textContent = 'Saved.'
  }
  render()
}
