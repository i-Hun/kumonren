import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import ProvidersPage from '~/pages/providers.vue'
import { useChatStore } from '~/stores/chat'
import { useSessionStore } from '~/stores/session'
import {
  followPrices,
  markCache,
  marksCache,
  modelPrices,
  providerChange,
  providerForm,
  wrongNumber,
  type ModelForm,
  type ModelProvider,
} from '~/utils/modelProviders'
import { hubStandIn, json, refused } from '../hubStandIn'

const model = {
  name: 'claude-x',
  shown_as: 'work/claude-x',
  context_tokens: 200000,
  max_output_tokens: 8000,
  input_price: 3000000,
  output_price: 15000000,
  cached_input_price: 300000,
  cache_write_price: 3750000,
  image_tokens: null,
  timeout_seconds: 180,
  turn_limit_micro: 2000000,
  turn_request_limit: 40,
  profile: 'free' as const,
  prompt_cache: 'cache_control' as const,
  reasoning_effort: '',
}
const work: ModelProvider = {
  name: 'work',
  kind: 'anthropic',
  address: '',
  region: '',
  project: '',
  role: null,
  models: [model],
  revision: 3,
  state: 'ready',
  field: null,
}
const found = { gateway: true, vault: true, configured: ['local'], providers: [work] }

type Answer = () => Response

async function open(more: Record<string, Answer[]> = {}, administrator = true) {
  const hub = hubStandIn({
    'GET /api/v1/me': [
      json({ person: { id: 'p1', name: 'Ann' }, form_key: 'key-1', administrator }),
    ],
    'GET /api/v1/agents': [json({ model: 'local', models: ['local'], teams: [] })],
    'GET /api/v1/model-providers': [json(found)],
    ...more,
  })
  vi.stubGlobal('fetch', hub.fetch)
  await useSessionStore().load()
  const page = await mountSuspended(ProvidersPage)
  await flushPromises()
  return { hub, page }
}

async function press(page: VueWrapper, label: string) {
  const named = page.find(`button[aria-label="${label}"]`)
  const button = named.exists()
    ? named
    : page.findAll('button').find((one) => one.text() === label)!
  await button.trigger('click')
  await flushPromises()
}

const path = '/api/v1/model-providers/work'

describe('the page of model providers', () => {
  afterEach(() => {
    useChatStore().forget()
    vi.unstubAllGlobals()
  })

  it('shows somebody without the role nothing and asks for nothing', async () => {
    const { hub, page } = await open({}, false)
    expect(page.text()).toContain('Only an administrator')
    expect(hub.to('GET', '/api/v1/model-providers')).toHaveLength(0)
  })

  it('adds a provider with a key and tests its model before that', async () => {
    const { hub, page } = await open({
      [`POST ${path}/check`]: [json({ ok: false, category: 'unauthorized' }), json({ ok: true })],
      [`PUT ${path}`]: [json({ revision: 1 })],
      'GET /api/v1/model-providers': [json({ ...found, providers: [] }), json(found)],
    })
    await press(page, 'Add a provider')
    await page.get('input[name="name"]').setValue('work')
    await page.get('input[name="key"]').setValue('sk-1')
    await page.get('input[name="model-0"]').setValue('m-1')
    await page.get('input[name="input_price-0"]').setValue('0.25')
    await page.get('input[name="output_price-0"]').setValue('2')
    await press(page, 'Test')
    expect(page.text()).toContain('The provider refused the key.')
    await press(page, 'Test')
    expect(page.text()).toContain('The model answered and used a tool.')
    await page.get('form').trigger('submit')
    await flushPromises()
    const sent = hub.to('PUT', path)[0]!.body
    expect(sent).toEqual({
      kind: 'openai',
      address: 'https://api.openai.com/v1',
      region: '',
      project: '',
      role: null,
      key: 'sk-1',
      revision: null,
      models: [
        {
          name: 'm-1',
          context_tokens: 128000,
          max_output_tokens: 8000,
          input_price: 250000,
          output_price: 2000000,
          timeout_seconds: 180,
          turn_limit_micro: 2000000,
          turn_request_limit: 1000,
          profile: 'free',
          prompt_cache: '',
          reasoning_effort: '',
        },
      ],
    })
    // The model can be chosen now.
    expect(page.text()).toContain('work/claude-x')
    expect(hub.to('GET', '/api/v1/agents').length).toBeGreaterThan(0)
  })

  it('keeps the stored key when it is not typed again, and says when it is too late', async () => {
    const { hub, page } = await open({ [`PUT ${path}`]: [refused('provider_changed', 409)] })
    await press(page, 'Change work')
    expect((page.get('input[name="input_price-0"]').element as HTMLInputElement).value).toBe('3.00')
    await page.get('input[name="output_price-0"]').setValue('much')
    await page.get('form').trigger('submit')
    await flushPromises()
    expect(page.text()).toContain(
      'claude-x: “Output, $ per million tokens” is not a usable number.',
    )
    await page.get('input[name="output_price-0"]').setValue('16')
    await page.get('form').trigger('submit')
    await flushPromises()
    const sent = hub.to('PUT', path)
    expect(sent).toHaveLength(1)
    expect(sent[0]!.body).toMatchObject({
      revision: 3,
      role: null,
      models: [
        { output_price: 16000000, cached_input_price: 300000, prompt_cache: 'cache_control' },
      ],
    })
    expect(sent[0]!.body).not.toHaveProperty('key')
    expect(page.text()).toContain('Someone else changed this provider.')
  })

  it('asks for the prices again under another model name', async () => {
    const { hub, page } = await open({ [`PUT ${path}`]: [json({ revision: 4 })] })
    await press(page, 'Change work')
    const price = () => (page.get('input[name="input_price-0"]').element as HTMLInputElement).value
    await page.get('input[name="model-0"]').setValue('claude-y')
    expect(price()).toBe('')
    await page.get('form').trigger('submit')
    await flushPromises()
    expect(hub.to('PUT', path)).toHaveLength(0)
    expect(page.text()).toContain('is not a usable number.')
    await page.get('input[name="model-0"]').setValue('claude-x')
    expect(price()).toBe('3.00')
  })

  it('removes a provider after saying what that ends', async () => {
    const { hub, page } = await open({
      [`DELETE ${path}`]: [() => new Response(null, { status: 204 })],
    })
    await press(page, 'Remove work')
    expect(page.text()).toContain('Its key is deleted.')
    expect(hub.to('DELETE', path)).toHaveLength(0)
    await press(page, 'Remove the provider')
    expect(hub.to('DELETE', path)).toHaveLength(1)
  })

  it('says why the models of a provider are missing', async () => {
    const away = { ...work, state: 'no_gateway' }
    const { page } = await open({
      'GET /api/v1/model-providers': [json({ ...found, gateway: false, providers: [away] })],
    })
    expect(page.text()).toContain('This installation has no model gateway.')
    expect(page.text()).toContain('Only the model gateway can reach this provider')
  })

  it('adds Anthropic with a key alone, also without the model gateway', async () => {
    const without = { ...found, gateway: false }
    const { hub, page } = await open({
      [`PUT ${path}`]: [json({ revision: 1 })],
      'GET /api/v1/model-providers': [json({ ...without, providers: [] }), json(without)],
    })
    await press(page, 'Add a provider')
    const kind = page.findComponent({ name: 'USelect' })
    const offered = kind.props('items') as { value: string; disabled: boolean }[]
    expect(offered.filter((one) => !one.disabled).map((one) => one.value)).toEqual([
      'openai',
      'anthropic',
    ])
    await kind.vm.$emit('update:modelValue', 'anthropic')
    await flushPromises()
    const address = page.get('input[name="address"]').element as HTMLInputElement
    expect(address.value).toBe('https://api.anthropic.com/v1')
    await page.get('input[name="name"]').setValue('work')
    await page.get('input[name="key"]').setValue('sk-1')
    await page.get('input[name="model-0"]').setValue('claude-x')
    await page.get('input[name="input_price-0"]').setValue('3')
    await page.get('input[name="output_price-0"]').setValue('15')
    await page.get('form').trigger('submit')
    await flushPromises()
    expect(hub.to('PUT', path)[0]!.body).toMatchObject({
      kind: 'anthropic',
      address: 'https://api.anthropic.com/v1',
      models: [{ name: 'claude-x', prompt_cache: '' }],
    })
  })
})

describe('the prices of a stored model', () => {
  const stored = ['3.00', '15.00', '0.30', '3.75']
  const shown = (form: ReturnType<typeof providerForm>) => {
    const { input_price, output_price, cached_input_price, cache_write_price } = form.models[0]!
    return [input_price, output_price, cached_input_price, cache_write_price]
  }
  const opened = () => {
    const form = providerForm(work)
    const prices = modelPrices(work, form)
    const follow = () => followPrices(form, prices)
    return { form, follow }
  }

  it.each([
    ['name', (form: ReturnType<typeof providerForm>) => (form.models[0]!.name = 'other')],
    ['kind', (form: ReturnType<typeof providerForm>) => (form.kind = 'gemini')],
  ])('are cleared with another %s', (_, change) => {
    const { form, follow } = opened()
    follow()
    expect(shown(form)).toEqual(stored)
    change(form)
    follow()
    expect(shown(form)).toEqual(['', '', '', ''])
    expect(wrongNumber(form)?.field).toBe('input_price')
  })

  it.each(['address', 'region', 'project'] as const)('are cleared with another %s', (field) => {
    const uses = { address: 'openai', region: 'bedrock', project: 'vertex' } as const
    const provider = { ...work, kind: uses[field] }
    const form = providerForm(provider)
    const prices = modelPrices(provider, form)
    form[field] = 'elsewhere'
    followPrices(form, prices)
    expect(shown(form)).toEqual(['', '', '', ''])
  })

  it('keep what is typed after the change and come back with the stored model', () => {
    const { form, follow } = opened()
    const model = form.models[0]!
    model.name = 'claude'
    follow()
    Object.assign(model, { input_price: '1', output_price: '2' })
    model.name = 'claude-'
    follow()
    expect(shown(form)).toEqual(['1', '2', '', ''])
    // Passing through the stored name on the way to another loses neither.
    model.name = 'claude-x'
    follow()
    expect(shown(form)).toEqual(stored)
    model.name = 'claude-x-mini'
    follow()
    expect(shown(form)).toEqual(['1', '2', '', ''])
  })

  it('are left alone in a new provider and an added model', () => {
    const form = providerForm()
    form.models[0]!.input_price = '1'
    const prices = modelPrices(undefined, form)
    form.models[0]!.name = 'new'
    followPrices(form, prices)
    expect(shown(form)).toEqual(['1', '', '', ''])
  })
})

describe('what is sent about a provider', () => {
  it('marks the cache of Anthropic until it is turned off, and of others when it is on', () => {
    const [model] = providerForm({ ...work, models: [{ ...work.models[0]!, prompt_cache: '' }] })
      .models as [ModelForm]
    expect(marksCache('anthropic', model)).toBe(true)
    expect(marksCache('openai', model)).toBe(false)
    markCache('anthropic', model, false)
    expect(model.prompt_cache).toBe('off')
    expect(marksCache('anthropic', model)).toBe(false)
    markCache('openai', model, true)
    expect(model.prompt_cache).toBe('cache_control')
    expect(marksCache('openai', model)).toBe(true)
  })

  it('keeps an address left empty, for which the stored key holds', () => {
    expect(providerChange(providerForm(work), 3)).toMatchObject({ address: '' })
  })

  it('lets only the input and output prices be 0', () => {
    const form = providerForm(work)
    Object.assign(form.models[0]!, { input_price: '0', output_price: '0' })
    expect(wrongNumber(form)).toBeNull()
    for (const field of ['cached_input_price', 'cache_write_price'] as const) {
      const cached = providerForm(work)
      cached.models[0]![field] = '0'
      expect(wrongNumber(cached)?.field).toBe(field)
    }
  })

  it('has a cloud role and never a key that was typed before', () => {
    const form = providerForm(work)
    form.key = 'typed'
    Object.assign(form, { kind: 'bedrock', region: ' eu-west-1 ', signIn: 'role', role: 'arn:x' })
    expect(providerChange(form, 3)).toMatchObject({ region: 'eu-west-1', role: 'arn:x' })
    expect(providerChange(form, 3)).not.toHaveProperty('key')
    form.kind = 'azure'
    form.address = 'https://company.openai.azure.com'
    expect(providerChange(form, 3)).toMatchObject({ address: form.address, region: '', role: '' })
    // Google takes no key at all.
    Object.assign(form, { kind: 'vertex', signIn: 'key', project: 'p' })
    expect(providerChange(form, 3)).toMatchObject({ project: 'p', address: '', role: '' })
    expect(providerChange(form, 3)).not.toHaveProperty('key')
  })
})
