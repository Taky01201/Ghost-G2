// The phone side of Ghost: the page you see inside the Even app on your iPhone.
// It is the fallback keyboard (ask from the phone, add shopping items) and the settings.
import type { App } from './app'

const $ = <T extends HTMLElement>(id: string) => document.getElementById(id) as T

export function mountPhonePage(app: App): void {
  const root = $('app')
  root.innerHTML = `
    <header><h1>Ghost</h1><p>Your app on the G2. Use the glasses touchpad or the R1 ring; this page is the backup keyboard and the settings.</p></header>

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
      <label>Lines per swipe
        <select id="step"><option value="1">1</option><option value="3">3</option><option value="9">a whole page</option></select>
      </label>
      <button id="saveBrain">Save</button>
      <p id="saved" class="hint"></p>
    </section>`

  const render = () => {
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
    ;($('step') as HTMLSelectElement).value = String(app.settings.step)
  }
  app.onChange = render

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
    app.settings.step = Number(($('step') as HTMLSelectElement).value) || 3
    await app.saveSettings()
    $('saved').textContent = 'Saved.'
  }
  render()
}
