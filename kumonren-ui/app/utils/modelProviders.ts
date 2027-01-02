import type { components } from '~/types/api'
import { t } from './i18n'
import { dollarInput, microdollars, parseDollars } from './money'

export type ModelProvider = components['schemas']['ModelProvider']
export type ProviderChange = components['schemas']['ModelProviderChange']
type Kind = ModelProvider['kind']

/** What a kind needs besides its models. `role`: a cloud account can sign in. */
export const kinds: Record<
  Kind,
  { address?: boolean; region?: boolean; project?: boolean; key: boolean; role: boolean }
> = {
  openai: { address: true, key: true, role: false },
  anthropic: { address: true, key: true, role: false },
  gemini: { key: true, role: false },
  bedrock: { region: true, key: true, role: true },
  azure: { address: true, key: true, role: true },
  vertex: { region: true, project: true, key: false, role: true },
}

/** Where the provider itself answers. */
export const addresses: Partial<Record<Kind, string>> = {
  openai: 'https://api.openai.com/v1',
  anthropic: 'https://api.anthropic.com/v1',
}

const money = [
  'input_price',
  'output_price',
  'cached_input_price',
  'cache_write_price',
  'turn_limit_micro',
] as const
/** Without these a model cannot be checked or paid for. */
export const needed = [
  'context_tokens',
  'max_output_tokens',
  'input_price',
  'output_price',
] as const
export const optional = [
  'cached_input_price',
  'cache_write_price',
  'image_tokens',
  'timeout_seconds',
  'turn_limit_micro',
  'turn_request_limit',
] as const

export type NumberName = (typeof needed)[number] | (typeof optional)[number]

export type ModelForm = Record<NumberName, string> & {
  name: string
  profile: 'guided' | 'free'
  /** Whether requests mark what the provider should keep in its prompt cache. */
  prompt_cache: '' | 'cache_control' | 'off'
  reasoning_effort: string
}
export interface ProviderForm {
  name: string
  kind: Kind
  address: string
  region: string
  project: string
  signIn: 'key' | 'role'
  role: string
  key: string
  models: ModelForm[]
}

const isMoney = (name: NumberName) => (money as readonly string[]).includes(name)

export function emptyModel(): ModelForm {
  return {
    name: '',
    context_tokens: '128000',
    max_output_tokens: '8000',
    input_price: '',
    output_price: '',
    cached_input_price: '',
    cache_write_price: '',
    image_tokens: '',
    timeout_seconds: '180',
    turn_limit_micro: '2',
    turn_request_limit: '1000',
    profile: 'free',
    prompt_cache: '',
    reasoning_effort: '',
  }
}

/** The form of a stored provider, or an empty one. The key is never in it. */
export function providerForm(stored?: ModelProvider): ProviderForm {
  return {
    name: stored?.name ?? '',
    kind: stored?.kind ?? 'openai',
    address: stored ? stored.address : addresses.openai!,
    region: stored?.region ?? '',
    project: stored?.project ?? '',
    signIn: stored && stored.role !== null ? 'role' : 'key',
    role: stored?.role ?? '',
    key: '',
    models: stored?.models.map((model) => {
      const typed = (name: NumberName) => {
        const value = model[name]
        return isMoney(name) ? dollarInput(value) : String(value ?? '')
      }
      const { name, profile, prompt_cache, reasoning_effort } = model
      const numbers = Object.fromEntries(
        [...needed, ...optional].map((one) => [one, typed(one)]),
      ) as Record<NumberName, string>
      return { ...numbers, name, profile, prompt_cache, reasoning_effort }
    }) ?? [emptyModel()],
  }
}

/** Anthropic gets the marks unless they are off, every other kind when they are on. */
export const marksCache = (kind: Kind, model: ModelForm) =>
  kind === 'anthropic' ? model.prompt_cache !== 'off' : model.prompt_cache === 'cache_control'

export function markCache(kind: Kind, model: ModelForm, on: boolean) {
  if (kind === 'anthropic') model.prompt_cache = on ? '' : 'off'
  else model.prompt_cache = on ? 'cache_control' : ''
}

export function signInOf(form: ProviderForm): 'key' | 'role' {
  const { key, role } = kinds[form.kind]
  if (key && role) return form.signIn
  return role ? 'role' : 'key'
}

const priceFields = [
  'input_price',
  'output_price',
  'cached_input_price',
  'cache_write_price',
] as const
type Prices = Pick<ModelForm, (typeof priceFields)[number]>

/** A stored model in the form: the prices of the side that is not shown. */
export interface ModelPrices {
  model: ModelForm
  stored: ModelProvider
  name: string
  same: boolean
  aside: Prices
}

/** What `followPrices` keeps about the models of a form as `providerForm` made it. */
export function modelPrices(stored: ModelProvider | undefined, form: ProviderForm): ModelPrices[] {
  if (!stored) return []
  return form.models.map((model) => ({
    model,
    stored,
    name: model.name,
    same: true,
    aside: { input_price: '', output_price: '', cached_input_price: '', cache_write_price: '' },
  }))
}

function sameModel(form: ProviderForm, { model, stored, name }: ModelPrices): boolean {
  const uses = kinds[form.kind]
  return (
    form.kind === stored.kind &&
    model.name.trim() === name &&
    (!uses.address || form.address.trim() === stored.address) &&
    (!uses.region || form.region.trim() === stored.region) &&
    (!uses.project || form.project.trim() === stored.project)
  )
}

/**
 * Stored prices are those of one model at one place. Under another name, kind,
 * address, region or project they are typed again; each side keeps its own.
 */
export function followPrices(form: ProviderForm, prices: ModelPrices[]) {
  for (const one of prices) {
    const same = sameModel(form, one)
    if (same === one.same) continue
    one.same = same
    for (const field of priceFields)
      [one.model[field], one.aside[field]] = [one.aside[field], one.model[field]]
  }
}

/** The first field that cannot be sent as it is typed. */
export function wrongNumber(form: ProviderForm): { model: ModelForm; field: NumberName } | null {
  for (const model of form.models)
    for (const field of [...needed, ...optional]) {
      const text = String(model[field]).trim()
      const empty = text === '' && !(needed as readonly string[]).includes(field)
      if (!empty && number(field, text) === undefined) return { model, field }
    }
  return null
}

function number(field: NumberName, text: string): number | undefined {
  // A price may be 0, which the hub takes only of a server of one's own.
  if (field === 'input_price' || field === 'output_price') return price(text)
  if (isMoney(field)) return microdollars(text)
  return /^\d{1,9}$/.test(text) ? Number(text) : undefined
}

function price(text: string): number | undefined {
  const micro = parseDollars(text.startsWith('.') || text.startsWith(',') ? `0${text}` : text)
  return micro !== null && micro <= 1_000_000_000_000 ? micro : undefined
}

/** What the hub gets: of a kind only what it uses. `only` is one model to test. */
export function providerChange(
  form: ProviderForm,
  revision: number | null,
  only?: ModelForm,
): ProviderChange {
  const uses = kinds[form.kind]
  const byKey = signInOf(form) === 'key'
  return {
    kind: form.kind,
    address: uses.address ? form.address.trim() : '',
    region: uses.region ? form.region.trim() : '',
    project: uses.project ? form.project.trim() : '',
    role: byKey ? null : form.kind === 'bedrock' ? form.role.trim() : '',
    ...(byKey && form.key && { key: form.key }),
    models: (only ? [only] : form.models).map((model) => {
      const numbers = Object.fromEntries(
        [...needed, ...optional].flatMap((field) => {
          const value = number(field, String(model[field]).trim())
          return value === undefined ? [] : [[field, value]]
        }),
      ) as Record<(typeof needed)[number], number>
      return {
        ...numbers,
        name: model.name.trim(),
        profile: model.profile,
        prompt_cache: model.prompt_cache,
        reasoning_effort: model.reasoning_effort.trim(),
      }
    }),
    revision,
  }
}

export const kindName = (kind: Kind) =>
  ({
    openai: t('providers.openai'),
    anthropic: t('providers.anthropic'),
    gemini: t('providers.gemini'),
    bedrock: t('providers.bedrock'),
    azure: t('providers.azure'),
    vertex: t('providers.vertex'),
  })[kind]

/** Why the models of a provider cannot be chosen now, or nothing. */
export function providerState(provider: ModelProvider): string | undefined {
  if (provider.state === 'no_gateway') return t('errors.no_model_gateway')
  if (provider.state === 'key_closed') return t('errors.key_closed')
  if (provider.state === 'invalid') return t('errors.field', { field: provider.field ?? '' })
}
