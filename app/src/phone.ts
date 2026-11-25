// The phone side of Ghost: the page you see inside the Even app on your iPhone.
// Chat with ChatGPT here (every conversation shows on the glasses too), add documents and
// shopping items, and the settings.
import type { EvenAppBridge } from '@evenrealities/even_hub_sdk'
import type { App } from './app'
import { photoToJpeg, type Convo } from './chats'
import { turnImages } from './openai'
import { readFile } from './docs'

const $ = <T extends HTMLElement>(id: string) => document.getElementById(id) as T

const MAX_PHOTOS = 10
const sleep = (ms: number) => new Promise(r => setTimeout(r, ms))

export function mountPhonePage(app: App, bridge: EvenAppBridge): void {
  const root = $('app')
  root.innerHTML = `
    <header><h1>Ghost</h1><p>Your app on the G2. Use the glasses touchpad or the R1 ring; this page is the keyboard and the settings.</p></header>

    <section>
      <h2>ChatGPT</h2>
      <p class="hint">Chat here; the conversation is on your glasses under ChatGPT, any time.</p>
      <div class="row"><select id="convoPick"></select><button id="convoDel" class="small">Delete</button></div>
      <div id="log"></div>
      <div id="photoBox" class="thumbs" hidden></div>
      <textarea id="msg" rows="3" placeholder="Message ChatGPT"></textarea>
      <div class="row">
        <button id="camera" class="alt">Camera</button>
        <label class="pick alt">Photos<input id="photoFile" type="file" accept="image/*" multiple></label>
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
    const bubble = (cls: string, text: string, images?: string[]) => {
      const d = document.createElement('div')
      d.className = 'msg ' + cls
      if (images?.length) {
        const row = document.createElement('div')
        row.className = 'msgPics'
        for (const src of images) {
          const img = document.createElement('img')
          img.src = src
          img.alt = 'Photo'
          row.append(img)
        }
        d.append(row)
      }
      d.append(document.createTextNode(text))
      log.append(d)
    }
    for (const t of current?.turns ?? []) bubble(t.role === 'user' ? 'you' : 'gpt', t.content, turnImages(t))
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
  // Photos waiting to be sent with the next message (taken now or picked from Photos).
  let photos: string[] = []
  const msg = $('photoMsg')
  const say = (text: string) => { msg.hidden = !text; msg.textContent = text }
  const showPhotos = () => {
    const box = $('photoBox')
    box.innerHTML = ''
    photos.forEach((src, i) => {
      const cell = document.createElement('div')
      const img = document.createElement('img')
      img.src = src
      img.alt = `Photo ${i + 1}`
      const rm = document.createElement('button')
      rm.textContent = '✕'
      rm.setAttribute('aria-label', `Remove photo ${i + 1}`)
      rm.onclick = () => { photos.splice(i, 1); showPhotos() }
      cell.append(img, rm)
      box.append(cell)
    })
    box.hidden = !photos.length
    const n = photos.length
    ;($('msg') as HTMLTextAreaElement).placeholder = n
      ? `Ask about the ${n > 1 ? n + ' photos' : 'photo'} (or just Send)`
      : 'Message ChatGPT'
  }
  const addPhoto = async (src: File | string) => {
    if (photos.length >= MAX_PHOTOS) return false
    photos.push(await photoToJpeg(src))
    showPhotos()
    return true
  }

  // Camera: the Even app's own camera. After every shot it opens again by itself;
  // press Cancel in the camera when you have enough. Every shot is attached.
  let shooting = false
  $('camera').onclick = async () => {
    if (shooting) return
    shooting = true
    let quickNulls = 0
    try {
      while (photos.length < MAX_PHOTOS) {
        say(photos.length ? `${photos.length} attached. Opening the camera for the next one (Cancel when you're done)...` : '')
        const opened = Date.now()
        const shot = await bridge.captureImageFromCamera()
        if (!shot?.base64) {
          // Cancel ends it. Only an INSTANT "nothing" (faster than anyone can tap Cancel) means the
          // camera was still closing from the last photo: then open it once more.
          if (Date.now() - opened < 400 && quickNulls < 1 && photos.length) {
            quickNulls++
            await sleep(800)
            continue
          }
          break
        }
        quickNulls = 0
        const src = shot.base64.startsWith('data:') ? shot.base64 : `data:${shot.mimeType || 'image/jpeg'};base64,${shot.base64}`
        await addPhoto(src)
        await sleep(600) // let the camera finish closing before opening it again
      }
      say(photos.length >= MAX_PHOTOS ? `${MAX_PHOTOS} photos is the most for one message.`
        : photos.length ? `${photos.length} attached.` : '')
    } catch (err) {
      console.error('Ghost: camera', err)
      say('The camera didn\'t open here. Use Photos instead (it can also take a photo).')
    } finally {
      shooting = false
    }
  }

  // Photos: pick several from the library at once (or take one).
  $('photoFile').onchange = async e => {
    const input = e.target as HTMLInputElement
    const files = Array.from(input.files || [])
    input.value = ''
    if (!files.length) return
    say('Preparing...')
    try {
      for (const f of files) if (!(await addPhoto(f))) break
      say(photos.length >= MAX_PHOTOS ? `${MAX_PHOTOS} photos is the most for one message.` : '')
    } catch (err) { say((err as Error).message) }
  }

  $('send').onclick = async () => {
    const box = $('msg') as HTMLTextAreaElement
    const text = box.value.trim()
    if ((!text && !photos.length) || current?.pending) return
    box.value = ''
    const images = photos
    photos = []
    showPhotos()
    say('')
    const sending = app.send(current, text, 'phone', images)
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
