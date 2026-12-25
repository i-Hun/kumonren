import { execFileSync, spawn, type ChildProcess } from 'node:child_process'
import { createHash, randomBytes, X509Certificate } from 'node:crypto'
import { once } from 'node:events'
import { chmodSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { get } from 'node:https'
import { tmpdir } from 'node:os'
import { fileURLToPath } from 'node:url'
import { expect } from '@playwright/test'

const hub = fileURLToPath(new URL('../../apps/hub/', import.meta.url))
const ui = fileURLToPath(new URL('../.output/public', import.meta.url))
const deploy = fileURLToPath(new URL('../../deploy/compose/', import.meta.url))
const overlay = fileURLToPath(new URL('company.yaml', import.meta.url))
const database = process.env.E2E_COMPANY_DATABASE_URL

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
  // A non-root user in the hub image reads this bind mount. cwd is private.
  chmodSync(`${cwd}/tls.key`, 0o644)
  const cert = new X509Certificate(readFileSync(`${cwd}/tls.crt`))
  return createHash('sha256')
    .update(cert.publicKey.export({ format: 'der', type: 'spki' }))
    .digest('base64')
}

function secret() {
  return randomBytes(32).toString('hex')
}

// With E2E_COMPANY_DATABASE_URL use a migrated, disposable database and a
// native hub built by gleam build. Otherwise reuse the images of up.sh in
// an isolated project.
export async function stand(use: (pin: string) => Promise<void>) {
  if (database && !['localhost', '127.0.0.1', '[::1]'].includes(new URL(database).hostname)) {
    throw new Error('E2E_COMPANY_DATABASE_URL must name a disposable database on this computer')
  }
  const directory = mkdtempSync(`${tmpdir()}/kumoren-company-`)
  const issuer = database ? 'https://localhost:4461' : 'https://company:4461'
  const env = {
    ...Object.fromEntries(
      Object.entries(process.env).filter(([name]) => !name.startsWith('KUMOREN_')),
    ),
    COMPANY_FILES: directory,
    POSTGRES_PASSWORD: secret(),
    LAUNCHER_TOKEN: secret(),
    KUMOREN_OIDC_CLIENT_ID: 'kumoren',
    KUMOREN_OIDC_CLIENT_SECRET: secret(),
    KUMOREN_OIDC_ISSUER: issuer,
    KUMOREN_PUBLIC_URL: 'https://127.0.0.1:4461',
    KUMOREN_GRANT_SECRET: secret(),
    KUMOREN_TOKEN: secret(),
    KUMOREN_ENGINE_TOKEN: secret(),
    KUMOREN_TURN_KEY: secret(),
    KUMOREN_MODEL: 'synthetic',
    KUMOREN_MODEL_PROFILE: 'guided',
    KUMOREN_MODEL_URL: 'http://localhost:8080/v1',
    KUMOREN_MODEL_KEY: secret(),
    KUMOREN_MODEL_TIMEOUT_SECONDS: '20',
    KUMOREN_PRICE_VERSION: 'test',
    KUMOREN_INPUT_PRICE: '1',
    KUMOREN_OUTPUT_PRICE: '1',
    KUMOREN_MAX_OUTPUT_TOKENS: '1000',
    KUMOREN_CONTEXT_TOKENS: '32000',
    KUMOREN_BUDGET_MICRO: '1000000',
    KUMOREN_TURN_LIMIT_MICRO: '100000',
    KUMOREN_TURN_REQUEST_LIMIT: '4',
    KUMOREN_MCP_SECRET: secret(),
    KUMOREN_MCP_SESSION_KEY: secret(),
  }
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
        `kumoren-company-${process.pid}`,
        '-f',
        `${deploy}compose.yaml`,
        '-f',
        overlay,
        ...args,
      ],
      { env, stdio: 'inherit' },
    )
  }
  const processes: ChildProcess[] = []
  try {
    const pin = certificates(directory)
    const calendar = `${directory}/calendar.json`
    writeFileSync(
      calendar,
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
    const publish = ['server', 'publish', 'local', 'company', 'calendar']
    if (database) {
      const native = {
        ...env,
        DATABASE_URL: database,
        PORT: '4460',
        BIND: '127.0.0.1',
        HUB_HOST: '127.0.0.1',
        ERL_LIBS: `${hub}build/dev/erlang`,
        KUMOREN_UI_DIR: ui,
        KUMOREN_MCP_CERTIFICATES: directory,
        KUMOREN_MCP_HOST: 'localhost',
        KUMOREN_MCP_GATEWAY_CONFIG: `${directory}/gateway.json`,
        KUMOREN_MCP_GATEWAY_URL: 'http://localhost:3000',
      }
      const provider = fileURLToPath(new URL('company.ts', import.meta.url))
      processes.push(spawn(process.execPath, [provider], { env: native, stdio: 'inherit' }))
      // Start the compiled entry point directly so that we can stop the VM.
      const args = [
        '-noshell',
        '-public_key',
        'cacerts_path',
        `"${directory}/ca.crt"`,
        '-s',
        'hub@@main',
        'main',
        'hub',
        '-extra',
      ]
      const options = { env: native, cwd: hub, stdio: 'inherit' } as const
      execFileSync('erl', [...args, 'administrator', 'local'], options)
      execFileSync('erl', [...args, ...publish, calendar], options)
      processes.push(spawn('erl', args, options))
    } else {
      compose('up', '--detach', '--wait', '--no-build', '--pull', 'never', 'hub')
      const command = ['exec', '-T', 'hub', '/app/entrypoint.sh', 'run']
      compose(...command, 'administrator', 'local')
      compose(...command, ...publish, '/calendar.json')
    }
    // The discovery document and keys must already be available to the hub.
    const ca = readFileSync(`${directory}/ca.crt`)
    await expect
      .poll(
        () => {
          const ended = processes.find((child) => child.exitCode !== null)
          if (ended) throw new Error(`The company stand lost ${ended.spawnfile}: ${ended.exitCode}`)
          const { promise, resolve } = Promise.withResolvers<string>()
          get(`${env.KUMOREN_PUBLIC_URL}/login/company`, { ca }, (reply) => {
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
    await Promise.all(
      processes.map(async (child) => {
        // A disposable VM: SIGTERM stops Oban's dependencies before Oban.
        if (child.kill('SIGKILL')) await once(child, 'exit')
      }),
    )
    if (!database) compose('down', '--volumes')
    rmSync(directory, { recursive: true })
  }
}
