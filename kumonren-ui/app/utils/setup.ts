import type { Client } from 'openapi-fetch'
import type { paths } from '~/types/api'
import { t } from './i18n'
import { outcome, problemText, type Failure } from './outcome'

type Hub = Client<paths>
export type Setup = paths['/api/v1/setup']['get']['responses'][200]['content']['application/json']
export type Candidate =
  paths['/api/v1/setup/model']['put']['requestBody']['content']['application/json']
export type ChatChoice =
  paths['/api/v1/setup/chat']['put']['requestBody']['content']['application/json']
export type MediaChoice =
  paths['/api/v1/setup/media']['put']['requestBody']['content']['application/json']
export type Version =
  paths['/api/v1/version']['get']['responses'][200]['content']['application/json']

export const presets = [
  { id: 'openai', name: 'OpenAI', url: 'https://api.openai.com/v1' },
  { id: 'openrouter', name: 'OpenRouter', url: 'https://openrouter.ai/api/v1' },
  { id: 'anthropic', name: 'Anthropic', url: 'https://api.anthropic.com/v1' },
  // The hub runs in a container: this name is the computer itself.
  { id: 'ollama', name: 'Ollama', url: 'http://host.docker.internal:11434/v1' },
] as const

export const chats = [
  { value: 'mattermost', name: 'Mattermost' },
  { value: 'slack', name: 'Slack' },
  { value: 'telegram', name: 'Telegram' },
]

/** A command to copy, the same in every language. */
export const updateCommand = ['kumonren', 'update'].join(' ')

export const readSetup = (api: Hub, signal: AbortSignal) =>
  outcome(api.GET('/api/v1/setup', { signal }))
export const readVersion = (api: Hub) => outcome(api.GET('/api/v1/version'))
export const checkModel = (api: Hub, body: Candidate, signal: AbortSignal) =>
  outcome(api.POST('/api/v1/setup/check', { body, signal }))
export const saveModel = (api: Hub, body: Candidate, signal: AbortSignal) =>
  outcome(api.PUT('/api/v1/setup/model', { body, signal }))
export const saveChat = (api: Hub, body: ChatChoice, signal: AbortSignal) =>
  outcome(api.PUT('/api/v1/setup/chat', { body, signal }))
export const saveMedia = (api: Hub, body: MediaChoice, signal: AbortSignal) =>
  outcome(api.PUT('/api/v1/setup/media', { body, signal }))

/** Whether `latest` is a later release than `installed`. */
export function newer(installed: string, latest: string | null) {
  if (latest === null) return false
  const numbers = (version: string) => version.replace(/^v/, '').split('.').map(Number)
  const [have, there] = [numbers(installed), numbers(latest)]
  for (let at = 0; at < Math.max(have.length, there.length); at++) {
    const difference = (there[at] ?? 0) - (have[at] ?? 0)
    if (difference) return difference > 0
  }
  return false
}

/**
 * The hub restarts to apply what was saved: reads that fail meanwhile are
 * expected. A read that returns `null` instead of a promise stops the wait.
 */
export async function waitUntilLive<T extends { revision: number; live: boolean }>(
  read: () => Promise<T | null> | null,
  revision: number,
  pause: () => Promise<unknown> = () => new Promise((done) => setTimeout(done, 1000)),
  tries = 90,
): Promise<T | null> {
  for (let attempt = 0; attempt < tries; attempt++) {
    await pause()
    const pending = read()
    if (!pending) return null
    const found = await pending
    if (found?.live && found.revision >= revision) return found
  }
  return null
}

const categories = () => ({
  unreachable: t('setup.unreachable'),
  unauthorized: t('setup.unauthorized'),
  model_not_found: t('setup.modelNotFound'),
  bad_answer: t('setup.badAnswer'),
  timeout: t('setup.timeout'),
})

/** Why the model did not answer, with what the hub adds to it. */
export function checkText(category: string | undefined, detail?: string) {
  const known = categories()
  const text = known[category as keyof typeof known] ?? known.bad_answer
  return detail ? `${text} (${detail})` : text
}

export function setupProblem(failure: Failure) {
  if (failure.code === 'check_failed') return checkText(failure.category, failure.detail)
  return problemText(failure)
}
