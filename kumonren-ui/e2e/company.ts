// A TLS front for the hub and a separate company origin. Only the browser
// goes to /authorize. The hub discovers the provider and checks its signature.
import { createHash, generateKeyPairSync, randomUUID, sign } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { request, type IncomingMessage, type ServerResponse } from 'node:http'
import { createServer } from 'node:https'

const issuer = process.env.KUMONREN_OIDC_ISSUER!
const hub = process.env.KUMONREN_PUBLIC_URL!
const files = process.env.KUMONREN_MCP_CERTIFICATES!
const teamPort = process.env.TEAM_TEST_PORT
const authorization = teamPort ? `${issuer}/authorize` : 'https://localhost:4461/authorize'
const adminEmail = process.env.TEAM_TEST_ADMIN_EMAIL
const { privateKey, publicKey } = generateKeyPairSync('rsa', { modulusLength: 2048 })
const key = { ...publicKey.export({ format: 'jwk' }), alg: 'RS256', use: 'sig', kid: 'company' }
const codes = new Map<
  string,
  { nonce: string | null; challenge: string; subject: string; name: string }
>()
const callback = `${hub}/auth/callback`
const calendar = `${hub}/connections/callback/calendar`

function proxy(req: IncomingMessage, res: ServerResponse) {
  const upstream = request(
    {
      host: process.env.HUB_HOST,
      port: process.env.PORT,
      method: req.method,
      path: req.url,
      headers: req.headers,
    },
    (answer) => {
      res.writeHead(answer.statusCode!, answer.headers)
      answer.pipe(res)
    },
  )
  upstream.on('error', () => res.writeHead(502).end())
  req.pipe(upstream)
}

function json(res: ServerResponse, body: unknown, status = 200) {
  res.writeHead(status, { 'content-type': 'application/json' }).end(JSON.stringify(body))
}

function authorize(req: IncomingMessage, res: ServerResponse, params: URLSearchParams) {
  const state = params.get('state')
  const nonce = params.get('nonce')
  const challenge = params.get('code_challenge')
  const connect = params.get('client_id') === 'calendar'
  if (
    params.get('redirect_uri') !== (connect ? calendar : callback) ||
    (!connect && (params.get('client_id') !== 'kumonren' || !nonce)) ||
    params.get('code_challenge_method') !== 'S256' ||
    !state ||
    !challenge
  )
    return res.writeHead(400).end()

  const code = randomUUID()
  const subject = /subject=([a-f0-9-]+)/.exec(req.headers.cookie ?? '')?.[1] ?? randomUUID()
  // A test that needs to tell people apart gives each browser a name.
  const name = /(?:^|; )name=([A-Za-z]+)/.exec(req.headers.cookie ?? '')?.[1] ?? 'Sam Example'
  codes.set(code, { nonce, challenge, subject, name })
  // The calendar trusts the company and knows this browser already.
  if (connect) {
    const query = new URLSearchParams({ state, code })
    return res.writeHead(303, { location: `${calendar}?${query}` }).end()
  }
  const back = `${callback}?state=${encodeURIComponent(state)}&amp;`
  const consent = params.get('scope')?.split(' ').includes('offline_access')
  res.writeHead(200, {
    'content-type': 'text/html',
    'content-security-policy': "default-src 'none'; img-src data:; form-action 'none'",
    'set-cookie': `subject=${subject}; Secure; HttpOnly; SameSite=Lax`,
  }).end(`<link rel="icon" href="data:,">
    <a href="${back}code=${code}">${consent ? 'Allow offline access' : 'Continue as Sam'}</a>
    <a href="${back}error=access_denied">Refuse</a>`)
}

function encode(value: unknown) {
  return Buffer.from(JSON.stringify(value)).toString('base64url')
}

async function token(req: IncomingMessage, res: ServerResponse) {
  let body = ''
  for await (const chunk of req) body += chunk
  const form = new URLSearchParams(body)
  const code = form.get('code') ?? ''
  const attempt = codes.get(code)
  codes.delete(code)
  const challenge = createHash('sha256')
    .update(form.get('code_verifier') ?? '')
    .digest('base64url')
  if (!attempt || attempt.challenge !== challenge) return json(res, { error: 'invalid_grant' }, 400)
  const grant = {
    access_token: randomUUID(),
    token_type: 'Bearer',
    expires_in: 300,
    refresh_token: randomUUID(),
  }
  if (
    !attempt.nonce &&
    form.get('client_id') === 'calendar' &&
    form.get('redirect_uri') === calendar
  ) {
    return json(res, grant)
  }
  const auth = Buffer.from(`kumonren:${process.env.KUMONREN_OIDC_CLIENT_SECRET}`).toString('base64')
  if (form.get('redirect_uri') !== callback || req.headers.authorization !== `Basic ${auth}`) {
    return json(res, { error: 'invalid_grant' }, 400)
  }

  const iat = Math.floor(Date.now() / 1000)
  const header = encode({ alg: key.alg, kid: key.kid, typ: 'JWT' })
  const claims = encode({
    iss: issuer,
    sub: attempt.subject,
    aud: 'kumonren',
    name: attempt.name,
    ...(adminEmail && attempt.name === 'Admin' ? { email: adminEmail, email_verified: true } : {}),
    iat,
    exp: iat + 300,
    nonce: attempt.nonce,
  })
  const data = `${header}.${claims}`
  const signature = sign('sha256', Buffer.from(data), privateKey).toString('base64url')
  json(res, { ...grant, id_token: `${data}.${signature}` })
}

const tls = { cert: readFileSync(`${files}/tls.crt`), key: readFileSync(`${files}/tls.key`) }
createServer(tls, (req, res) => {
  if (`https://${req.headers.host}` === hub) return proxy(req, res)
  const { pathname, searchParams } = new URL(req.url!, issuer)
  res.setHeader('cache-control', 'no-store')
  switch (pathname) {
    case '/.well-known/openid-configuration':
      return json(res, {
        issuer,
        authorization_endpoint: authorization,
        token_endpoint: `${issuer}/token`,
        jwks_uri: `${issuer}/keys`,
        response_types_supported: ['code'],
        subject_types_supported: ['public'],
        id_token_signing_alg_values_supported: ['RS256'],
        scopes_supported: ['openid', 'profile', 'offline_access', ...(adminEmail ? ['email'] : [])],
        code_challenge_methods_supported: ['S256'],
      })
    case '/keys':
      return json(res, { keys: [key] })
    case '/authorize':
      return authorize(req, res, searchParams)
    case '/token':
      return token(req, res)
    default:
      res.writeHead(404).end()
  }
}).listen(Number(teamPort ?? 4461), process.env.BIND)
