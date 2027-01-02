import { execFileSync } from 'node:child_process'
import { createHash, randomBytes, X509Certificate } from 'node:crypto'
import { chmodSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { get } from 'node:https'
import { tmpdir } from 'node:os'
import { fileURLToPath } from 'node:url'
import { expect } from '@playwright/test'

const deploy = fileURLToPath(new URL('../../deploy/compose/', import.meta.url))
const overlay = fileURLToPath(new URL('company.yaml', import.meta.url))

// Only this run trusts these certificates. Chromium gets the public key of
// the TLS front; the hub gets its authority, not a switch to skip TLS checks.
function certificates(cwd: string) {
  const openssl = (...args: string[]) => execFileSync('openssl', args, { cwd, stdio: 'pipe' })
  openssl(
    'req',
    '-x509',
    '-newkey',
    'rsa:2048',
    '-nodes',
    '-days',
    '1',
    '-subj',
    '/CN=Company',
    '-addext',
    'basicConstraints=critical,CA:TRUE',
    '-addext',
    'keyUsage=critical,keyCertSign,cRLSign',
    '-keyout',
    'ca.key',
    '-out',
    'ca.crt',
  )
  openssl(
    'req',
    '-newkey',
    'rsa:2048',
    '-nodes',
    '-subj',
    '/CN=localhost',
    '-keyout',
    'tls.key',
    '-out',
    'tls.csr',
  )
  writeFileSync(`${cwd}/names`, 'subjectAltName=DNS:localhost,DNS:company,IP:127.0.0.1\n')
  openssl(
    'x509',
    '-req',
    '-in',
    'tls.csr',
    '-CA',
    'ca.crt',
    '-CAkey',
    'ca.key',
    '-days',
    '1',
    '-extfile',
    'names',
    '-out',
    'tls.crt',
  )
  const cert = new X509Certificate(readFileSync(`${cwd}/tls.crt`))
  return createHash('sha256')
    .update(cert.publicKey.export({ format: 'der', type: 'spki' }))
    .digest('base64')
}

function secret() {
  return randomBytes(32).toString('hex')
}

/** The token of the local user of the stand that is up, who is its administrator. */
export const operator = { token: '' }

// Reuse the images of up.sh in an isolated Compose project.
export async function stand(use: (pin: string) => Promise<void>) {
  const directory = mkdtempSync(`${tmpdir()}/kumonren-company-`)
  const issuer = 'https://company:4461'
  const env = {
    ...Object.fromEntries(
      Object.entries(process.env).filter(([name]) => !name.startsWith('KUMONREN_')),
    ),
    COMPANY_FILES: directory,
    POSTGRES_PASSWORD: secret(),
    KUMONREN_GARAGE_KEY: secret(),
    LAUNCHER_TOKEN: secret(),
    KUMONREN_GATE_TOKEN: secret(),
    KUMONREN_OIDC_CLIENT_ID: 'kumonren',
    KUMONREN_OIDC_CLIENT_SECRET: secret(),
    KUMONREN_OIDC_ISSUER: issuer,
    KUMONREN_PUBLIC_URL: 'https://127.0.0.1:4461',
    KUMONREN_GRANT_SECRET: secret(),
    KUMONREN_TOKEN: secret(),
    KUMONREN_ENGINE_TOKEN: secret(),
    KUMONREN_TURN_KEY: secret(),
    KUMONREN_MODEL: 'synthetic',
    KUMONREN_MODEL_PROFILE: 'guided',
    KUMONREN_MODEL_URL: 'http://localhost:8080/v1',
    KUMONREN_MODEL_KEY: secret(),
    KUMONREN_MODEL_TIMEOUT_SECONDS: '20',
    KUMONREN_PRICE_VERSION: 'test',
    KUMONREN_INPUT_PRICE: '1',
    KUMONREN_OUTPUT_PRICE: '1',
    KUMONREN_MAX_OUTPUT_TOKENS: '1000',
    KUMONREN_CONTEXT_TOKENS: '32000',
    KUMONREN_BUDGET_MICRO: '1000000',
    KUMONREN_TURN_LIMIT_MICRO: '100000',
    KUMONREN_TURN_REQUEST_LIMIT: '4',
    KUMONREN_MCP_SECRET: secret(),
    KUMONREN_MCP_SESSION_KEY: secret(),
  }
  operator.token = env.KUMONREN_TOKEN
  function compose(...args: string[]) {
    execFileSync(
      'docker',
      [
        'compose',
        '--project-directory',
        deploy,
        '--env-file',
        '/dev/null',
        '-p',
        `kumonren-company-${process.pid}`,
        '-f',
        `${deploy}compose.yaml`,
        '-f',
        overlay,
        ...args,
      ],
      { env, stdio: 'inherit' },
    )
  }
  try {
    const pin = certificates(directory)
    writeFileSync(
      `${directory}/calendar.json`,
      JSON.stringify({
        url: `${issuer}/calendar`,
        protocol: '2026-07-28',
        description: 'Company calendar',
        key: {
          authorization_endpoint: 'https://localhost:4461/authorize',
          token_endpoint: `${issuer}/token`,
          client_id: 'calendar',
          scope: 'calendar',
        },
        tools: [
          {
            name: 'today',
            description: 'Events today',
            mode: 'allow',
            input_schema: { type: 'object' },
            output_schema: { type: 'string' },
          },
        ],
      }),
    )
    // The non-root hub reads these individual mounts even with a private umask.
    for (const file of ['ca.crt', 'tls.crt', 'tls.key', 'calendar.json']) {
      chmodSync(`${directory}/${file}`, 0o644)
    }
    compose('up', '--detach', '--wait', '--no-build', '--pull', 'never', 'hub')
    const command = ['exec', '-T', 'hub', '/app/entrypoint.sh', 'run']
    // With a company sign-in the token of the operator administers only while
    // emergency access is on.
    compose(...command, 'emergency', 'on')
    compose(...command, 'server', 'publish', 'local', 'company', 'calendar', '/calendar.json')
    // The discovery document and keys must already be available to the hub.
    const ca = readFileSync(`${directory}/ca.crt`)
    await expect
      .poll(
        () => {
          const { promise, resolve } = Promise.withResolvers<string>()
          get(`${env.KUMONREN_PUBLIC_URL}/login/company`, { ca }, (reply) => {
            reply.resume()
            resolve(reply.headers.location ?? `status ${reply.statusCode}`)
          }).on('error', (error) => resolve(error.message))
          return promise
        },
        { timeout: 45_000 },
      )
      .toMatch(/^https:\/\/localhost:4461\/authorize\?/)
    await use(pin)
  } finally {
    try {
      compose('down', '--volumes')
    } finally {
      rmSync(directory, { recursive: true })
    }
  }
}
