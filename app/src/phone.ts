// The phone side of Ghost: the page you see inside the Even app on your iPhone.
// Chat with ChatGPT here (every conversation shows on the glasses too), add documents and
// shopping items, and the settings.
import type { App } from './app'
import { photoToJpeg, type Convo } from './chats'
import { readFile } from './docs'

const $ = <T extends HTMLElement>(id: string) => document.getElementById(id) as T

export function mountPhonePage(app: App): void {
  const root = $('app')
  root.innerHTML = `
    <header><h1>Ghost</h1><p>Your app on the G2. Use the glasses touchpad or the R1 ring; this page is the keyboard and the settings.</p></header>

    <section>
      <h2>ChatGPT</h2>
      <p class="hint">Chat here; the conversation is on your glasses under ChatGPT, any time.</p>
      <div class="row"><select id="convoPick"></select><button id="convoDel" class="small">Delete</button></div>
      <div id="log"></div>
      <div id="photoBox" class="photo" hidden><img id="photoImg" alt="Photo to send"><button id="photoDel" class="small">Remove</button></div>
      <textarea id="msg" rows="3" placeholder="Message ChatGPT"></textarea>
      <div class="row">
        <label class="pick alt">Photo<input id="photoFile" type="file" accept="image/*"></label>
        <button id="send" class="grow">Send</button>
      </div>
      <p id="photoMsg" class="hint" hidden></p>
    </section>

    <section>
      <h2>Documents</h2>
      <p class="hint">Pick a .pdf, .txt or .md file. The text stays on this phone; read it on the glasses under Documents.</p>
      <label class="pick">Add a file<input id="docFile" type="file" accept=".pdf,.txt,.md,.markdown,application/pdf,text/plain,text/markdown" multiple></label>
      <p id="docMsg" class="hint"></p>
      <ul id="docList"></ul>
    </section>


    <section>
      <h2>Shopping list</h2>
      <form id="shopForm"><input id="shopItem" placeholder="Add an item" autocomplete="off"><button>Add</button></form>
      <ul id="shopList"></ul>
    </section>

    <section>
      <h2>Ready-made questions</h2>
      <p class="hint">One per line. They appear under ChatGPT → New question on the glasses.</p>
      <textarea id="presets" rows="4"></textarea>
      <button id="savePresets">Save questions</button>
    </section>

    <section id="aiSettings">
      <h2>ChatGPT settings</h2>
      <p class="hint">Your OpenAI API key (platform.openai.com → API keys). It is saved only on this phone. You pay OpenAI per message; set a monthly limit there.</p>
      <label>API key <input id="key" type="password" placeholder="sk-..." autocomplete="off"></label>
      <label>Model <input id="model" autocomplete="off" autocapitalize="off" spellcheck="false"></label>
      <button id="saveAi">Save</button>
      <p id="saved" class="hint"></p>
    </section>`

  // The conversation shown in the chat box. null = a new chat (made when you send).
  let current: Convo | null = null
  let lastSeen = ''
  const renderChat = () => {
    if (current && !app.convos.includes(current)) current = null
    const pick = $('convoPick') as HTMLSelectElement
    pick.innerHTML = ''
    const add = (value: string, text: string) => {
      const o = document.createElement('option')
      o.value = value
      o.textContent = text
      pick.append(o)
    }
    add('', '+ New chat')
    app.convos.forEach(c => add(c.id, c.title))
    pick.value = current?.id ?? ''
    $('convoDel').hidden = !current

    const log = $('log')
    log.innerHTML = ''
    const bubble = (cls: string, text: string, image?: string) => {
      const d = document.createElement('div')
      d.className = 'msg ' + cls
      if (image) {
        const img = document.createElement('img')
        img.src = image
        img.alt = 'Photo'
        d.append(img)
      }
      d.append(document.createTextNode(text))
      log.append(d)
    }
    for (const t of current?.turns ?? []) bubble(t.role === 'user' ? 'you' : 'gpt', t.content, t.image)
    if (current?.pending) bubble('gpt wait', 'ChatGPT is thinking...')
    if (current?.error) bubble('err', current.error)
    if (!app.ai.key) bubble('err', 'Add your OpenAI API key under ChatGPT settings below first.')
    log.hidden = !log.childElementCount
    // When a new message appears, bring its start into view (never on other redraws, so the page doesn't jump).
    const seen = `${current?.id}|${log.childElementCount}`
    if (seen !== lastSeen) {
      lastSeen = seen
      ;(log.lastElementChild as HTMLElement | null)?.scrollIntoView({ block: 'nearest' })
    }
    ;($('send') as HTMLButtonElement).disabled = !!current?.pending
  }

  const render = () => {
    // No key yet: the key box goes to the top, so the keyboard can't cover it.
    // Only move it when it isn't there already: moving the box you're typing in closes the keyboard.
    const settings = $('aiSettings'), page = $('app')
    if (!app.ai.key) { if (page.children[1] !== settings) page.insertBefore(settings, page.children[1]) }
    else if (page.lastElementChild !== settings) page.append(settings)
    renderChat()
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
  }
  app.onChange = render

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

  $('convoPick').onchange = () => {
    const id = ($('convoPick') as HTMLSelectElement).value
    current = app.convos.find(c => c.id === id) ?? null
    renderChat()
  }
  $('convoDel').onclick = () => {
    if (current && confirm(`Delete "${current.title}"?`)) { const id = current.id; current = null; void app.removeConvo(id) }
  }
  // A photo waiting to be sent with the next message (taken now or picked from Photos).
  let photo: string | undefined
  const showPhoto = () => {
    $('photoBox').hidden = !photo
    if (photo) ($('photoImg') as HTMLImageElement).src = photo
    ;($('msg') as HTMLTextAreaElement).placeholder = photo ? 'Ask about the photo (or just Send)' : 'Message ChatGPT'
  }
  $('photoFile').onchange = async e => {
    const input = e.target as HTMLInputElement
    const file = input.files?.[0]
    input.value = ''
    if (!file) return
    const msg = $('photoMsg')
    msg.hidden = false
    msg.textContent = 'Preparing the photo...'
    try { photo = await photoToJpeg(file); msg.hidden = true } catch (err) { msg.textContent = (err as Error).message }
    showPhoto()
  }
  $('photoDel').onclick = () => { photo = undefined; showPhoto() }

  $('send').onclick = async () => {
    const box = $('msg') as HTMLTextAreaElement
    const text = box.value.trim()
    if ((!text && !photo) || current?.pending) return
    box.value = ''
    const image = photo
    photo = undefined
    showPhoto()
    const sending = app.send(current, text, 'phone', image)
    // A new chat exists as soon as it is sent; keep showing it while ChatGPT answers.
    if (!current) current = app.convos[0] ?? null
    renderChat()
    current = (await sending) ?? current
    renderChat()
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
  ;($('model') as HTMLInputElement).value = app.ai.model
  $('key').setAttribute('placeholder', app.ai.key ? 'Saved (type a new one to replace it)' : 'sk-...')
  $('saveAi').onclick = async () => {
    const key = ($('key') as HTMLInputElement).value.trim()
    const model = ($('model') as HTMLInputElement).value.trim() || app.ai.model
    await app.setAi({ key: key || app.ai.key, model })
    ;($('key') as HTMLInputElement).value = ''
    $('key').setAttribute('placeholder', app.ai.key ? 'Saved (type a new one to replace it)' : 'sk-...')
    $('saved').textContent = 'Saved.'
    render()
  }
  fitKeyboard()
  render()
}

/**
 * When the iPhone keyboard opens, the page shrinks to the part above it, and the box you
 * tapped scrolls into view. (The Even app may not do this by itself.)
 */
function fitKeyboard(): void {
  const box = $('scroll')
  const vv = window.visualViewport
  if (vv) {
    const apply = () => {
      const covered = Math.max(0, window.innerHeight - vv.height - vv.offsetTop)
      box.style.top = vv.offsetTop + 'px'
      box.style.bottom = covered + 'px'
    }
    vv.addEventListener('resize', apply)
    vv.addEventListener('scroll', apply)
  }
  document.addEventListener('focusin', e => {
    const el = e.target as HTMLElement
    if (!(el instanceof HTMLInputElement || el instanceof HTMLTextAreaElement)) return
    // after the keyboard has finished sliding up
    for (const ms of [150, 450]) setTimeout(() => el.scrollIntoView({ block: 'center' }), ms)
  })
}
