// Ghost brain: runs on your own PC. The glasses app talks to it through Tailscale.
// It holds the OpenAI key, calls ChatGPT, and keeps a local log of every question and answer.
// No dependencies: Node 20+ only.  Start:  node server.mjs
import { createServer } from 'node:http'
import { mkdirSync, readFileSync, appendFileSync, existsSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const HERE = dirname(fileURLToPath(import.meta.url))
const VERSION = '0.1.0'

// ---------- settings: brain/.env (KEY=value lines), environment variables win ----------
function loadEnv(file) {
  if (!existsSync(file)) return {}
  const out = {}
  for (const line of readFileSync(file, 'utf8').split(/\r?\n/)) {
    const m = line.match(/^\s*([A-Z0-9_]+)\s*=\s*(.*?)\s*$/)
    if (m && !line.trim().startsWith('#')) out[m[1]] = m[2].replace(/^["']|["']$/g, '')
  }
  return out
}
const env = { ...loadEnv(join(HERE, '.env')), ...process.env }
const CONFIG = {
  port: Number(env.PORT || 8787),
  host: env.HOST || '127.0.0.1',
  ghostKey: env.GHOST_KEY || '',
  openaiKey: env.OPENAI_API_KEY || '',
  model: env.OPENAI_MODEL || 'gpt-4o-mini',
  openaiBase: (env.OPENAI_BASE_URL || 'https://api.openai.com/v1').replace(/\/+$/, ''),
  dataDir: env.DATA_DIR || join(HERE, 'data'),
}
mkdirSync(CONFIG.dataDir, { recursive: true })

const SYSTEM = [
  'You answer questions shown on Even G2 smart glasses: a small green text display, about 9 lines at a time.',
  'Keep answers short and plain: short sentences, short paragraphs, simple "-" bullets when useful.',
  'No markdown headings, tables, bold or code blocks. No emoji.',
  'Answer in the language of the question.',
].join(' ')

// ---------- helpers ----------
function send(res, status, body) {
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
    'Access-Control-Allow-Headers': 'Content-Type, X-Ghost-Key',
    'Access-Control-Max-Age': '86400',
  })
  res.end(body === undefined ? '' : JSON.stringify(body))
}

function readJson(req, limit = 15 * 1024 * 1024) {
  return new Promise((resolve, reject) => {
    let size = 0
    const chunks = []
    req.on('data', c => {
      size += c.length
      if (size > limit) { reject(Object.assign(new Error('Request too large'), { status: 413 })); req.destroy() }
      else chunks.push(c)
    })
    req.on('end', () => {
      try { resolve(chunks.length ? JSON.parse(Buffer.concat(chunks).toString('utf8')) : {}) }
      catch { reject(Object.assign(new Error('Invalid JSON'), { status: 400 })) }
    })
    req.on('error', reject)
  })
}

function localDay(d = new Date()) {
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`
}

function log(kind, record) {
  appendFileSync(join(CONFIG.dataDir, `${kind}-${localDay()}.jsonl`), JSON.stringify({ at: new Date().toISOString(), ...record }) + '\n')
}

async function askOpenAI(question, history, image) {
  if (!CONFIG.openaiKey) throw Object.assign(new Error('No OpenAI key on the PC. Add OPENAI_API_KEY to brain/.env.'), { status: 503 })
  const messages = [{ role: 'system', content: SYSTEM }]
  for (const t of (Array.isArray(history) ? history : []).slice(-10)) {
    if ((t.role === 'user' || t.role === 'assistant') && typeof t.content === 'string') messages.push({ role: t.role, content: t.content })
  }
  const content = [{ type: 'text', text: question }]
  if (typeof image === 'string' && image) {
    const url = image.startsWith('data:') ? image : `data:image/jpeg;base64,${image}`
    content.push({ type: 'image_url', image_url: { url } })
  }
  messages.push({ role: 'user', content })

  const res = await fetch(`${CONFIG.openaiBase}/chat/completions`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${CONFIG.openaiKey}` },
    body: JSON.stringify({ model: CONFIG.model, messages }),
    signal: AbortSignal.timeout(80_000),
  })
  const data = await res.json().catch(() => ({}))
  if (!res.ok) {
    const msg = data?.error?.message || `OpenAI answered ${res.status}`
    throw Object.assign(new Error(`ChatGPT: ${msg}`), { status: 502 })
  }
  const answer = data?.choices?.[0]?.message?.content
  if (typeof answer !== 'string' || !answer.trim()) throw Object.assign(new Error('ChatGPT gave an empty answer.'), { status: 502 })
  return answer.trim()
}

// ---------- routes ----------
const server = createServer(async (req, res) => {
  try {
    if (req.method === 'OPTIONS') return send(res, 204)
    const path = new URL(req.url || '/', 'http://x').pathname

    if (req.method === 'GET' && path === '/api/health') {
      return send(res, 200, { ok: true, version: VERSION, ai: !!CONFIG.openaiKey, model: CONFIG.model })
    }

    // Everything else needs the access key.
    if (!CONFIG.ghostKey) return send(res, 503, { error: 'Set GHOST_KEY in brain/.env first.' })
    if (req.headers['x-ghost-key'] !== CONFIG.ghostKey) return send(res, 401, { error: 'Wrong access key. Check it on the phone page.' })

    if (req.method === 'POST' && path === '/api/ask') {
      const body = await readJson(req)
      const question = typeof body.question === 'string' ? body.question.trim() : ''
      if (!question) return send(res, 400, { error: 'Empty question.' })
      const answer = await askOpenAI(question, body.history, body.image)
      log('chats', { question, answer, model: CONFIG.model, image: !!body.image })
      return send(res, 200, { answer })
    }

    return send(res, 404, { error: 'Not found' })
  } catch (e) {
    console.error(e)
    return send(res, e.status || 500, { error: e.message || 'Brain error' })
  }
})

server.listen(CONFIG.port, CONFIG.host, () => {
  console.log(`Ghost brain ${VERSION} on http://${CONFIG.host}:${CONFIG.port}`)
  console.log(`  OpenAI key: ${CONFIG.openaiKey ? 'set' : 'MISSING'}   model: ${CONFIG.model}`)
  console.log(`  Access key: ${CONFIG.ghostKey ? 'set' : 'MISSING (set GHOST_KEY)'}   log folder: ${CONFIG.dataDir}`)
})
