// Only the isolated, opt-in test subscription uses this client. Do not forward
// event fields, identifiers or endpoint configuration to the lock screen.
import { connect as connectHTTP2, sensitiveHeaders } from 'node:http2'
import { createPrivateKey, sign } from 'node:crypto'

export const kind = 'duty.test.alert.v1'
export const topic = 'com.kriswu.shiftreminder'
const payload = JSON.stringify({
  kind,
  aps: { alert: { title: '【TEST】值班提醒', body: '有一条新的异常测试提醒，请核对测试平台。' } }
})
const encode = object => Buffer.from(JSON.stringify(object)).toString('base64url')
export const validDevice = value => typeof value === 'string' && /^(?:[a-f0-9]{2}){16,256}$/i.test(value)

export function appleClient(config, { connect = connectHTTP2, now = () => Math.floor(Date.now() / 1000), deadline = 8000 } = {}) {
  const { environment, approveTestFlight, teamID, keyID, signingKey } = config
  if (environment !== 'sandbox' && !(environment === 'testflight' && approveTestFlight === 'YES')) {
    throw new Error('Select an approved APNs test environment')
  }
  if (![teamID, keyID].every(s => typeof s === 'string' && /^[A-Z0-9]{10}$/.test(s))) {
    throw new Error('Invalid APNs test credentials')
  }
  // Apple routes TestFlight distribution builds through api.push.apple.com.
  // Never transport an enrollment between environments or fall back on error.
  const host = environment === 'testflight' ? 'https://api.push.apple.com' : 'https://api.sandbox.push.apple.com'
  const key = createPrivateKey(signingKey)
  if (key.asymmetricKeyType !== 'ec' || key.asymmetricKeyDetails?.namedCurve !== 'prime256v1') {
    throw new Error('An APNs P-256 signing key is required')
  }
  let bearer, issued, session
  function providerToken() {
    const timestamp = now()
    if (!bearer || issued > timestamp || timestamp - issued >= 2400) {
      const input = encode({ alg: 'ES256', kid: keyID }) + '.' + encode({ iss: teamID, iat: timestamp })
      const signature = sign('sha256', Buffer.from(input), { key, dsaEncoding: 'ieee-p1363' })
      bearer = 'bearer ' + input + '.' + signature.toString('base64url')
      issued = timestamp
    }
    return bearer
  }
  function connection() {
    if (!session || session.closed || session.destroyed) {
      const link = connect(host, { rejectUnauthorized: true, ALPNProtocols: ['h2'] })
      link.on('error', () => link.destroy())
      link.on('goaway', () => link.close())
      link.setTimeout(60_000, () => link.close())
      session = link
    }
    return session
  }
  function send(device) {
    if (!validDevice(device)) throw new Error('Invalid device')
    return new Promise((resolve) => {
      let request, status, body = '', finished = false
      const done = state => {
        if (finished) return
        finished = true
        clearTimeout(timer)
        resolve(state)
      }
      const timer = setTimeout(() => { done('failed'); request?.destroy() }, deadline)
      try {
        request = connection().request({
          ':method': 'POST',
          ':path': '/3/device/' + device.toLowerCase(),
          'apns-topic': topic,
          'apns-push-type': 'alert',
          'apns-priority': '10',
          'apns-expiration': '0',
          'content-type': 'application/json',
          authorization: providerToken(),
          [sensitiveHeaders]: ['authorization', ':path']
        })
        request.on('response', headers => { status = headers[':status'] })
        request.on('data', chunk => {
          if (body.length + chunk.length > 2048) { done('failed'); request.destroy(); return }
          body += chunk.toString('utf8')
        })
        request.on('end', () => {
          if (status === 200) return done('accepted')
          if (status === 410) return done('invalid')
          if (status === 400) {
            try {
              const { reason } = JSON.parse(body)
              if (reason === 'BadDeviceToken' || reason === 'DeviceTokenNotForTopic') return done('invalid')
            } catch { /* discard unexpected response */ }
          }
          done('failed')
        })
        for (const event of ['error', 'aborted', 'close']) request.on(event, () => done('failed'))
        request.end(payload)
      } catch { done('failed'); request?.destroy() }
    })
  }
  return { send, close: () => session?.destroy() }
}
