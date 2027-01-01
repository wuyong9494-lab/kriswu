// Dedicated single-process APNs lab relay. No disk persistence, production
// routes, schedule identities, business payloads or dashboard integration.
import { createServer } from 'node:http'
import { createHash, randomBytes, timingSafeEqual } from 'node:crypto'
import { appleClient, kind, validDevice } from './apns.mjs'

const clock = () => Math.floor(Date.now() / 1000)
const hash = text => createHash('sha256').update(text).digest()
const endpoint = '/v1/subscriptions'
const categories = new Set(['telemetry', 'production', 'uplinks', 'returns', 'devices'])
const validKey = text => typeof text === 'string' && /^[a-zA-Z0-9_-]{32,128}$/.test(text)
const validEvent = object => Object.keys(object).length === 3 &&
  typeof object.id === 'string' && /^[a-zA-Z0-9_-]{8,48}$/.test(object.id) &&
  categories.has(object.category) && Number.isInteger(object.revision) &&
  object.revision > 0 && object.revision <= 2147483647
const fail = status => { throw Object.assign(new Error('Invalid test request'), { status }) }

async function json(req) {
  if (!/^application\/json(?:\s*;\s*charset=utf-8)?$/i.test(req.headers['content-type'] ?? '') ||
      req.headers['content-encoding']) fail(415)
  if (Number(req.headers['content-length']) > 1024) fail(413)
  let length = 0
  const chunks = []
  for await (const part of req.iterator({ destroyOnReturn: false })) {
    length += part.length
    if (length > 1024) fail(413)
    chunks.push(part)
  }
  try {
    const data = new TextDecoder('utf-8', { fatal: true }).decode(Buffer.concat(chunks))
    const value = JSON.parse(data)
    if (value && typeof value === 'object' && !Array.isArray(value)) return value
  } catch { /* Reject uniformly. Never echo request data. */ }
  fail(400)
}

function limit(max, span) {
  const recent = []
  return time => {
    while (recent.length && time - recent[0] >= span) recent.shift()
    if (recent.length >= max) return false
    recent.push(time)
    return true
  }
}

export function testService({ enrollment, publisher, until, apns, now = clock }) {
  const start = now()
  if (![enrollment, publisher].every(validKey) || enrollment === publisher ||
      !Number.isSafeInteger(until) || until <= start || until > start + 3600 ||
      !apns || typeof apns.send !== 'function') throw new Error('Invalid test session configuration')
  const registrationKey = hash(enrollment), publishKey = hash(publisher)
  const devices = new Map(), events = new Map()
  const incoming = limit(180, 60), enrolling = limit(24, 60), notifying = limit(4, 60)
  const stats = { accepted: 0, invalid: 0, failed: 0 }
  let queue = Promise.resolve(), closed = false
  function expire() {
    const time = now()
    if (closed || time < start || time >= until) {
      closed = true
      devices.clear()
      events.clear()
      return true
    }
    for (const [id, lease] of devices) if (lease.expires <= time) devices.delete(id)
    return false
  }
  function cancel(token) {
    if (!/^[a-f0-9]{64}$/.test(token)) fail(401)
    const digest = hash(token)
    for (const [id, lease] of devices) {
      if (timingSafeEqual(lease.revocation, digest)) devices.delete(id)
    }
  }

  function enqueue(event) {
    const batch = Array.from(devices.entries())
    const latest = { revision: event.revision, category: event.category }
    events.set(event.id, latest)
    queue = queue.then(async () => {
      // Re-check at dispatch to drop revoked leases, rotations and old
      // revisions even when an earlier APNs batch is still outstanding.
      if (expire() || events.get(event.id) !== latest) return
      await Promise.all(batch.map(async ([id, lease]) => {
        if (devices.get(id) !== lease || lease.expires <= now()) return
        let state
        try { state = await apns.send(id) } catch { state = 'failed' }
        if (state === 'invalid' && devices.get(id) === lease) devices.delete(id)
        if (state === 'accepted' || state === 'invalid') stats[state]++
        else stats.failed++
      }))
    }).catch(() => { stats.failed++ })
  }

  async function handle(req, reply) {
    const route = req.url, method = req.method
    if (route !== endpoint && route !== '/v1/events') fail(404)
    if (method !== 'POST' && !(method === 'DELETE' && route === endpoint)) fail(405)
    if (req.headers.origin || req.headers.cookie || req.headersDistinct.authorization?.length !== 1) fail(401)
    const key = /^Bearer ([a-zA-Z0-9_-]{32,128})$/.exec(req.headers.authorization ?? '')?.[1]
    if (!key) fail(401)
    const time = now()
    const expired = expire()
    if (method === 'DELETE') {
      if (req.headers['transfer-encoding'] || Number(req.headers['content-length'] || 0) !== 0) fail(400)
      // Revocation stays available even if the enrollment window or issue
      // rate has been exhausted. Unknown cancellation tokens reveal nothing.
      cancel(key)
      return reply(204)
    }
    if (!incoming(time)) fail(429)
    const enroll = route === endpoint
    if (expired || !timingSafeEqual(hash(key), enroll ? registrationKey : publishKey)) fail(401)
    const body = await json(req)
    if (expire()) fail(401)
    if (enroll) {
      if (Object.keys(body).length !== 2 || body.kind !== kind || !validDevice(body.device)) fail(400)
      const id = body.device.toLowerCase()
      if ((!devices.has(id) && devices.size >= 12) || !enrolling(now())) fail(429)
      const cancellation = randomBytes(32).toString('hex')
      const expires = Math.min(until, now() + 3600)
      devices.set(id, { expires, revocation: hash(cancellation) })
      return reply(200, { cancellation, expires })
    }
    if (!validEvent(body)) fail(400)
    const prior = events.get(body.id)
    if (prior && prior.category !== body.category) fail(409)
    if (prior && prior.revision >= body.revision) return reply(202, { accepted: false })
    if ((!prior && events.size >= 128) || !notifying(now())) fail(429)
    enqueue(body)
    return reply(202, { accepted: true })
  }

  const server = createServer({ maxHeaderSize: 4096, requestTimeout: 10_000, headersTimeout: 5000 }, (req, res) => {
    function reply(status, object) {
      req.resume()
      res.setHeader('cache-control', 'no-store')
      res.statusCode = status
      if (object) res.setHeader('content-type', 'application/json')
      res.end(object ? JSON.stringify(object) : undefined)
    }
    handle(req, reply).catch(error => reply(Number.isInteger(error.status) ? error.status : 400))
  })
  server.setTimeout(10_000, socket => socket.destroy())
  server.maxConnections = 32
  server.on('clientError', (_error, socket) => socket.destroy())
  const timer = setInterval(expire, 1000)
  timer.unref()
  function stop() {
    clearInterval(timer)
    closed = true
    expire()
    apns.close?.()
  }
  server.once('close', stop)
  return {
    server,
    stats: () => ({ ...stats }),
    idle: () => queue,
    stop
  }
}

export function configured(env) {
  if (env.DUTY_TEST_ENABLE !== 'YES') throw new Error('Test relay disabled')
  const apns = appleClient({
    environment: env.DUTY_TEST_APNS_ENV,
    approveTestFlight: env.DUTY_TEST_APPROVE_TESTFLIGHT,
    teamID: env.DUTY_TEST_TEAM_ID, keyID: env.DUTY_TEST_KEY_ID, signingKey: env.DUTY_TEST_APNS_PEM
  })
  return testService({ enrollment: env.DUTY_TEST_ENROLL_TOKEN, publisher: env.DUTY_TEST_EVENT_TOKEN,
    until: Number(env.DUTY_TEST_UNTIL), apns })
}

if (import.meta.main) {
  try {
    const service = configured(process.env)
    service.server.once('error', () => {
      service.stop()
      console.error('Test relay unavailable')
      process.exitCode = 1
    })
    service.server.listen(8076, '127.0.0.1')
    function shutdown() { service.stop(); service.server.close() }
    process.once('SIGINT', shutdown)
    process.once('SIGTERM', shutdown)
  } catch {
    console.error('Test relay disabled or configuration invalid')
    process.exitCode = 1
  }
}
