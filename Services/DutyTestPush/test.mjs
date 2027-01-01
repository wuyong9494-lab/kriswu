import test from 'node:test'
import assert from 'node:assert/strict'
import { once, EventEmitter } from 'node:events'
import { generateKeyPairSync, randomBytes, verify } from 'node:crypto'
import { sensitiveHeaders } from 'node:http2'
import { appleClient, kind, topic } from './apns.mjs'
import { configured, testService } from './server.mjs'

const start = 1900000000
const token = () => randomBytes(32).toString('base64url')
const device = () => randomBytes(32).toString('hex')
const event = (revision = 1) => ({ category: 'devices', id: 'SAMPLE_001', revision })
const enrollment = key => ({ kind, device: key })
const sub = '/v1/subscriptions', publish = '/v1/events'

async function lab(t, send = async () => 'accepted') {
  let current = start
  const reg = token(), pub = token()
  const deliveries = []
  const relay = testService({ enrollment: reg, publisher: pub, until: start + 3600, now: () => current,
    apns: { send: async id => { deliveries.push(id); return send(id) } } })
  const server = relay.server
  server.listen(0, '127.0.0.1')
  await once(server, 'listening')
  t.after(async () => {
    relay.stop()
    await new Promise(resolve => server.close(resolve))
  })
  async function request(route, key, body, options = {}) {
    const response = await fetch('http://127.0.0.1:' + server.address().port + route, {
      method: options.method || 'POST',
      headers: { 'content-type': 'application/json', authorization: 'Bearer ' + key, ...options.headers },
      body: typeof body === 'string' ? body : JSON.stringify(body),
      redirect: 'error'
    })
    const text = await response.text()
    assert.equal(response.headers.get('cache-control'), 'no-store')
    if (text) assert.equal(response.headers.get('content-type'), 'application/json')
    if (response.status >= 400) assert.equal(text, '')
    return { code: response.status, body: text ? JSON.parse(text) : null }
  }
  return { reg, pub, request, relay, deliveries,
    enroll: id => request(sub, reg, enrollment(id)),
    cancel: key => request(sub, key, undefined, { method: 'DELETE' }),
    publish: info => request(publish, pub, info),
    advance: seconds => { current += seconds } }
}

test('explicit startup authorization, independent credentials and bounded session', () => {
  assert.throws(() => configured({}))
  const cfg = { enrollment: token(), publisher: token(), until: start + 3600, now: () => start, apns: { send() {} } }
  for (const delta of [{ enrollment: cfg.publisher }, { until: start }, { until: start + 3601 }, { publisher: 'x' }]) {
    assert.throws(() => testService({ ...cfg, ...delta }))
  }
})

test('scope separation and HTTP contract reject extra data and credentials in URLs', async t => {
  const l = await lab(t)
  const body = enrollment(device())
  assert.equal((await l.request(sub, l.pub, body)).code, 401)
  assert.equal((await l.request(publish, l.reg, event())).code, 401)
  assert.equal((await l.request(sub + '?device=1', l.reg, body)).code, 404)
  assert.equal((await l.request(sub, l.reg, body, { headers: { cookie: 'x=1' } })).code, 401)
  assert.equal((await l.request(sub, l.reg, body, { headers: { 'content-type': 'text/plain' } })).code, 415)
  assert.equal((await l.request(sub, l.reg, 'x'.repeat(1025))).code, 413)
  for (const bad of [null, 'invalid', {}, [], { ...body, name: 'X' }, { ...body, kind: 'wrong' }]) {
    assert.equal((await l.request(sub, l.reg, bad)).code, 400)
  }
  for (const malformed of [null, 6, 'a'.repeat(30), 'a'.repeat(33), 'a'.repeat(514), 'g'.repeat(64)]) {
    assert.equal((await l.enroll(malformed)).code, 400)
  }
  for (const length of [32, 512]) assert.equal((await l.enroll('a'.repeat(length))).code, 200)
  for (const bad of [event(-1), event(0.5), event(0), event(2147483648),
    { ...event(), category: 'unknown' }, { ...event(), content: 'not allowed' }, { ...event(), id: 'bad/id' }]) {
    assert.equal((await l.publish(bad)).code, 400)
  }
  assert.deepEqual(l.deliveries, [])
})

test('lease rotation, cancellation, replay and event revisions', async t => {
  const l = await lab(t)
  const d = device()
  const first = await l.enroll(d)
  assert.equal(first.code, 200)
  assert.deepEqual(Object.keys(first.body).sort(), ['cancellation', 'expires'])
  assert.match(first.body.cancellation, /^[a-f0-9]{64}$/)
  assert.equal(first.body.expires, start + 3600)
  const second = await l.enroll(d.toUpperCase())
  assert.notEqual(first.body.cancellation, second.body.cancellation)
  assert.equal((await l.request(publish, first.body.cancellation, event())).code, 401)
  assert.equal((await l.cancel(first.body.cancellation)).code, 204)
  assert.deepEqual(await l.publish(event(2)), { code: 202, body: { accepted: true } })
  assert.deepEqual(await l.publish(event(2)), { code: 202, body: { accepted: false } })
  assert.deepEqual(await l.publish(event()), { code: 202, body: { accepted: false } })
  assert.equal((await l.publish({ ...event(3), category: 'telemetry' })).code, 409)
  assert.deepEqual(await l.publish(event(3)), { code: 202, body: { accepted: true } })
  assert.equal((await l.cancel(second.body.cancellation)).code, 204)
  assert.equal((await l.cancel(second.body.cancellation)).code, 204)
  await l.publish(event(4))
  await l.relay.idle()
  assert.deepEqual(l.deliveries, [d, d])
  assert.deepEqual(l.relay.stats(), { accepted: 2, invalid: 0, failed: 0 })
})

test('revoke while an earlier batch is blocked, skip all queued deliveries', async t => {
  let resume
  const gate = new Promise(resolve => { resume = resolve })
  const l = await lab(t, () => gate)
  const first = await l.enroll(device())
  await l.publish(event())
  await l.publish(event(2))
  assert.equal((await l.cancel(first.body.cancellation)).code, 204)
  resume('accepted')
  await l.relay.idle()
  assert.equal(l.deliveries.length, 1)
})

test('offline device expires automatically, late cancellation is idempotent', async t => {
  const l = await lab(t)
  l.advance(3500)
  const lease = await l.enroll(device())
  assert.equal(lease.body.expires, start + 3600)
  l.advance(100)
  assert.equal((await l.publish(event())).code, 401)
  assert.equal((await l.enroll(device())).code, 401)
  assert.equal((await l.cancel(lease.body.cancellation)).code, 204)
  assert.equal(l.deliveries.length, 0)
})

test('invalid APNs registration pruned; transient rejection not retried', async t => {
  const dead = device(), other = device()
  const l = await lab(t, async d => d === dead ? 'invalid' : 'failed')
  await l.enroll(dead)
  await l.enroll(other)
  await l.publish(event())
  await l.publish(event(2))
  await l.relay.idle()
  assert.deepEqual(l.deliveries, [dead, other, other])
  assert.deepEqual(l.relay.stats(), { accepted: 0, invalid: 1, failed: 2 })
})

test('bounded fleet, notifications and ledger; cancellation is always available', async t => {
  const l = await lab(t)
  const leases = []
  for (let i = 0; i < 12; i++) leases.push((await l.enroll(device())).body)
  assert.equal((await l.enroll(device())).code, 429)
  for (let i = 1; i <= 4; i++) assert.equal((await l.publish(event(i))).code, 202)
  assert.equal((await l.publish(event(5))).code, 429)
  for (const lease of leases) assert.equal((await l.cancel(lease.cancellation)).code, 204)
  for (let i = 1; i <= 127; i++) {
    if (i % 4 === 1) l.advance(60)
    assert.equal((await l.publish({ ...event(), id: 'TEST-ROW-' + i })).code, 202)
  }
  l.advance(60)
  assert.equal((await l.publish({ ...event(), id: 'TEST-FULL' })).code, 429)
})

const pair = generateKeyPairSync('ec', { namedCurve: 'prime256v1' })
const cfg = {
  environment: 'sandbox', teamID: 'TESTTEAM01', keyID: 'TESTKEY001',
  signingKey: pair.privateKey.export({ format: 'pem', type: 'pkcs8' })
}
function mockAPNs(config, responses) {
  const hosts = [], requests = []
  let current = start
  const client = appleClient(config, { now: () => current, deadline: 100,
    connect: (host, options) => {
      hosts.push({ host, options })
      const session = new EventEmitter()
      session.setTimeout = () => {}
      session.close = session.destroy = () => { session.closed = true }
      session.request = headers => {
        const stream = new EventEmitter()
        stream.destroy = () => stream.emit('close')
        stream.end = data => {
          requests.push({ headers, data })
          const reply = responses.shift()
          if (!reply) return
          queueMicrotask(() => {
            stream.emit('response', { ':status': reply[0] })
            stream.emit('data', Buffer.from(reply[1] || ''))
            stream.emit('end')
          })
        }
        return stream
      }
      return session
    } })
  return { client, hosts, requests, advance: seconds => { current += seconds } }
}

test('signed HTTP/2 envelope contains generic TEST text only, authenticates and rotates provider token', async () => {
  const lab = mockAPNs(cfg, [[200], [410], [400, '{"reason":"BadDeviceToken"}'], [403], [500]])
  const d = device()
  assert.throws(() => lab.client.send('not hex'))
  assert.equal(await lab.client.send(d), 'accepted')
  const { headers, data } = lab.requests[0]
  assert.equal(lab.hosts[0].host, 'https://api.sandbox.push.apple.com')
  assert.equal(lab.hosts[0].options.rejectUnauthorized, true)
  assert.equal(headers[':path'], '/3/device/' + d)
  assert.equal(headers['apns-topic'], topic)
  assert.equal(headers['apns-expiration'], '0')
  assert.equal(headers['apns-push-type'], 'alert')
  assert.equal(headers['apns-priority'], '10')
  assert.deepEqual(headers[sensitiveHeaders], ['authorization', ':path'])
  assert.deepEqual(JSON.parse(data), { kind: 'duty.test.alert.v1', aps: {
    alert: { title: '【TEST】值班提醒', body: '有一条新的异常测试提醒，请核对测试平台。' } } })
  const [head, body, signature] = headers.authorization.slice(7).split('.')
  assert.deepEqual(JSON.parse(Buffer.from(head, 'base64url')), { alg: 'ES256', kid: cfg.keyID })
  assert.deepEqual(JSON.parse(Buffer.from(body, 'base64url')), { iss: cfg.teamID, iat: start })
  assert.equal(verify('sha256', Buffer.from(head + '.' + body), { key: pair.publicKey,
    dsaEncoding: 'ieee-p1363' }, Buffer.from(signature, 'base64url')), true)
  assert.equal(await lab.client.send(d), 'invalid')
  assert.equal(lab.requests[1].headers.authorization, headers.authorization)
  lab.advance(2400)
  assert.equal(await lab.client.send(d), 'invalid')
  assert.notEqual(lab.requests[2].headers.authorization, headers.authorization)
  assert.equal(await lab.client.send(d), 'failed')
  assert.equal(await lab.client.send(d), 'failed')
  assert.equal(await lab.client.send(d), 'failed')
  lab.client.close()
})

test('TestFlight host requires affirmative independent approval', async () => {
  const testflight = { ...cfg, environment: 'testflight' }
  assert.throws(() => mockAPNs(testflight, []))
  assert.throws(() => mockAPNs({ ...cfg, environment: 'production' }, []))
  const lab = mockAPNs({ ...testflight, approveTestFlight: 'YES' }, [[200]])
  assert.equal(await lab.client.send(device()), 'accepted')
  assert.equal(lab.hosts[0].host, 'https://api.push.apple.com')
  lab.client.close()
})
