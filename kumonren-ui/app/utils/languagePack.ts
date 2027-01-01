import type { ResourceNode } from '@intlify/message-compiler'
import { messageForms, messageParameters, parseMessage } from '../../lib/messageParameters.ts'

const maxBytes = 256 * 1024
const maxWait = 1200
const reserved = ['__proto__', 'prototype', 'constructor']
const markup = /[<>]/u

type Messages = { [key: string]: Messages | ResourceNode }
interface Pack {
  locale: string
  name: string
  messages: Messages
}

function record(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === 'object' && !Array.isArray(value)
}

function canonicalLocale(tag: unknown): tag is string {
  if (typeof tag !== 'string' || tag.length > 64 || Intl.getCanonicalLocales(tag)[0] !== tag)
    return false
  const base = new Intl.Locale(tag).language
  return base !== 'en' && base !== 'ru'
}

function ownLeaf(catalog: unknown, path: string[]): unknown {
  let value = catalog
  for (const key of path) {
    if (reserved.includes(key) || !record(value) || !Object.hasOwn(value, key)) return undefined
    value = value[key]
  }
  return value
}

function message(source: string, english: string): ResourceNode | undefined {
  // Intlify reaches EOF without reporting an opening brace with no token after it.
  if (source.trimEnd().endsWith('{')) return undefined
  const ast = parseMessage(source)
  for (const { items } of messageForms(ast)) {
    // Vue i18n text, literal escapes and interpolation only. Check decoded literals too.
    let visible = false
    for (const item of items) {
      if ('index' in item || ('key' in item && typeof item.key === 'string')) visible = true
      else if ('value' in item && typeof item.value === 'string' && !markup.test(item.value)) {
        if (item.value.trim()) visible = true
      } else return undefined
    }
    if (!visible) return undefined
  }
  if (messageParameters(ast) === messageParameters(parseMessage(english))) return ast
}

function validate(value: unknown, english: unknown): Pack | null {
  if (
    !record(value) ||
    Object.keys(value).length !== 4 ||
    !['version', 'locale', 'name', 'messages'].every((key) => Object.hasOwn(value, key)) ||
    value.version !== 1 ||
    !canonicalLocale(value.locale) ||
    typeof value.name !== 'string' ||
    !value.name ||
    value.name.length > 60 ||
    value.name !== value.name.trim() ||
    /[<>\p{Cc}\p{Bidi_Control}]/u.test(value.name) ||
    !record(value.messages)
  )
    return null

  const messages: Messages = {}
  const entries = Object.entries(value.messages)
  if (!entries.length) return null
  for (const [key, source] of entries) {
    const path = key.split('.')
    const original = ownLeaf(english, path)
    if (
      typeof original !== 'string' ||
      typeof source !== 'string' ||
      !source.trim() ||
      source.length > 4096 ||
      markup.test(source)
    )
      return null
    const ast = message(source, original)
    if (!ast) return null
    let parent = messages
    for (const segment of path.slice(0, -1)) parent = (parent[segment] ??= {}) as Messages
    parent[path[path.length - 1]!] = ast
  }
  return { locale: value.locale, name: value.name, messages }
}

/** Nothing for a file over the limit. */
async function readBody(response: Response): Promise<Blob> {
  const chunks: Uint8Array<ArrayBuffer>[] = []
  if (!response.body) return new Blob()
  const reader = response.body.getReader()
  let done = false
  try {
    if (Number(response.headers.get('Content-Length')) > maxBytes) return new Blob()
    let bytes = 0
    for (;;) {
      const chunk = await reader.read()
      if (chunk.done) {
        done = true
        return new Blob(chunks)
      }
      bytes += chunk.value.byteLength
      if (bytes > maxBytes) return new Blob()
      chunks.push(chunk.value)
    }
  } finally {
    if (!done) void reader.cancel().catch(() => {})
    reader.releaseLock()
  }
}

/** `null`: there is no valid pack. `undefined`: it could not be read this time. */
export async function fetchLanguagePack(
  baseURL: string,
  english: unknown,
): Promise<Pack | null | undefined> {
  let file: ArrayBuffer
  try {
    const origin = window.location.origin
    const url = new URL('language-pack.json', new URL(baseURL, origin))
    if (url.origin !== origin) return null
    const response = await fetch(url, {
      mode: 'same-origin',
      credentials: 'omit',
      redirect: 'error',
      cache: 'no-store',
      signal: AbortSignal.timeout(maxWait),
    })
    if (!response.ok) {
      void response.body?.cancel().catch(() => {})
      return response.status === 404 ? null : undefined
    }
    file = await (await readBody(response)).arrayBuffer()
  } catch {
    return undefined
  }
  try {
    return validate(JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(file)), english)
  } catch {
    // Optional operator data. Do not expose the file or parser errors in the console.
    return null
  }
}
