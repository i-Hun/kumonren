import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises, type VueWrapper } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import AgentsPage from '~/pages/agents/index.vue'
import NewConversation from '~/pages/index.vue'
import VersionPage from '~/pages/skills/[name]/versions/[version].vue'
import SkillsPage from '~/pages/skills/index.vue'
import ConversationView from '~/components/ConversationView.vue'
import { useChatStore } from '~/stores/chat'
import { useSessionStore } from '~/stores/session'
import { conversation, done, hubStandIn, json, openStream, refused, turn } from '../hubStandIn'

const catalogue = json({
  model: 'm-1',
  models: ['m-1'],
  profile: 'guided',
  teams: ['ops'],
  mattermost: false,
  company_sign_in: false,
  autonomy: 'full',
})

const onCall = {
  agent: 'team/ops/on-call',
  name: 'on-call',
  scope: 'team/ops',
  description: 'Looks into an alert.',
  may_invoke: true,
  may_edit: false,
  retired: false,
}
const own = { ...onCall, scope: 'personal/p1', agent: 'personal/p1/notes', name: 'notes' }
const visible = { ...onCall, may_invoke: false }
const matrix = json({
  agents: [
    onCall,
    { ...visible, agent: 'team/ops/view', name: 'view' },
    { ...visible, agent: 'team/ops/edit', name: 'edit', may_edit: true },
    { ...onCall, agent: 'team/ops/both', name: 'both', may_edit: true },
  ],
})

function writtenSelect(page: VueWrapper) {
  return page
    .findAllComponents({ name: 'USelect' })
    .find((item) => item.vm.$attrs['aria-label'] === 'Written agent')!
}

const invoice = {
  scope: 'team/ops',
  name: 'invoices',
  description: 'About invoices.',
  version: 1,
  agent: false,
}

/** A hub where p1 is signed in. */
async function hub(routes: Parameters<typeof hubStandIn>[0]) {
  const standIn = hubStandIn({
    'GET /api/v1/me': [json({ person: { id: 'p1', name: 'p1' }, form_key: 'key-1' })],
    'GET /api/v1/sign-in': [json({ kind: 'token' })],
    ...routes,
  })
  vi.stubGlobal('fetch', standIn.fetch)
  await useSessionStore().load()
  return standIn
}

afterEach(() => {
  useChatStore().forget()
  vi.unstubAllGlobals()
})

describe('written agents', () => {
  it('offers only invokable agents, not agents that can only be seen or edited', async () => {
    await hub({
      'GET /api/v1/agents': [catalogue],
      'GET /api/v1/written-agents': [matrix],
    })
    const page = await mountSuspended(NewConversation)
    await flushPromises()
    expect(writtenSelect(page).props('items')).toEqual([
      { label: 'No written agent', value: 'none' },
      { label: 'on-call', value: onCall.agent },
      { label: 'both', value: 'team/ops/both' },
    ])
    page.unmount()
  })

  it('drops late answers even after returning to the same team', async () => {
    const late = Promise.withResolvers<Response>()
    const { to } = await hub({
      'GET /api/v1/agents': [catalogue],
      'GET /api/v1/written-agents': [
        () => late.promise,
        json({ agents: [onCall] }),
        json({ agents: [visible] }),
      ],
    })
    const page = await mountSuspended(NewConversation)
    await flushPromises()
    const team = page.getComponent({ name: 'USelect' })
    const personal = team.props('modelValue')
    team.vm.$emit('update:modelValue', 'ops')
    await flushPromises()
    expect(writtenSelect(page)).toBeDefined()
    team.vm.$emit('update:modelValue', personal)
    await flushPromises()
    late.resolve(json({ agents: [onCall] })())
    await flushPromises()
    const scopes = to('GET', '/api/v1/written-agents').map((read) => read.query)
    expect(scopes).toEqual([{}, { team: 'ops' }, {}])
    expect(page.find('[aria-label="Written agent"]').exists()).toBe(false)
    page.unmount()
  })

  it.each([json({ agents: [visible] }), refused('try_again', 503)])(
    'never sends a saved draft while checking or after losing access (%#)',
    async (answer) => {
      const pending = Promise.withResolvers<Response>()
      const path = `/api/v1/sessions/${useChatStore().nextName}/messages`
      const { to } = await hub({
        'GET /api/v1/agents': [catalogue],
        'GET /api/v1/written-agents': [json({ agents: [onCall] }), () => pending.promise],
        [`POST ${path}`]: [refused('unknown_agent', 404)],
      })
      const first = await mountSuspended(NewConversation)
      await flushPromises()
      writtenSelect(first).vm.$emit('update:modelValue', onCall.agent)
      await first.get('textarea').setValue('Keep this')
      first.unmount()

      const page = await mountSuspended(NewConversation)
      await flushPromises()
      await page.get('form').trigger('submit')
      await flushPromises()
      expect(to('POST', path)).toEqual([])
      pending.resolve(answer())
      await flushPromises()
      expect(page.get('[aria-label="Send"]').attributes('disabled')).toBeDefined()
      await page.get('form').trigger('submit')
      await flushPromises()
      expect(to('POST', path)).toEqual([])
      writtenSelect(page).vm.$emit('update:modelValue', 'none')
      await flushPromises()
      await page.get('form').trigger('submit')
      await flushPromises()
      expect(to('POST', path).map((sent) => sent.body)).toEqual([{ text: 'Keep this' }])
      page.unmount()
    },
  )

  it('sends the first message with the personal agent that was chosen', async () => {
    const path = `/api/v1/sessions/${useChatStore().nextName}/messages`
    const { to } = await hub({
      'GET /api/v1/agents': [catalogue],
      'GET /api/v1/written-agents': [
        json({ agents: [own] }),
        json({ agents: [{ ...own, may_invoke: false }] }),
      ],
      [`POST ${path}`]: [refused('unknown_agent', 404)],
    })
    const page = await mountSuspended(NewConversation)
    await flushPromises()
    writtenSelect(page).vm.$emit('update:modelValue', own.agent)
    await flushPromises()
    await page.get('textarea').setValue('Hello')
    await page.get('form').trigger('submit')
    await flushPromises()

    expect(to('POST', path).map(({ body }) => body)).toEqual([{ text: 'Hello', agent: own.agent }])
    expect(page.text()).toContain('There is no such agent, or it is not for you.')
    await page.get('form').trigger('submit')
    await flushPromises()
    expect(to('POST', path)).toHaveLength(1)
    page.unmount()
  })

  it('shows which written agent answers', async () => {
    await hub({
      'GET /api/v1/agents': [catalogue],
      'GET /api/v1/sessions/one': [json({ ...conversation(done('Looked.')), agent: onCall.agent })],
    })
    const page = await mountSuspended(ConversationView, {
      props: { address: { team: null, name: 'one' } },
    })

    await vi.waitFor(() => expect(page.text()).toContain('on-call'))
    page.unmount()
  })

  it.each([null, 'ops'])(
    'changes and clears the shared written agent of a %s conversation',
    async (team) => {
      const path = `/api/v1${team ? `/teams/${team}` : ''}/sessions/one`
      const read = conversation(done('Ready'))
      const { to } = await hub({
        'GET /api/v1/agents': [catalogue],
        'GET /api/v1/written-agents': [json({ agents: team ? [onCall] : [own, onCall] })],
        'GET /api/v1/sessions': [json({ sessions: [], active: [], next_cursor: null })],
        [`GET ${path}`]: [json(read), json({ ...read, agent: onCall.agent }), json(read)],
        [`PUT ${path}/settings`]: [json({})],
      })
      const page = await mountSuspended(ConversationView, {
        props: { address: { team, name: 'one' } },
      })
      await vi.waitFor(() => expect(writtenSelect(page)).toBeDefined())
      await page.get('textarea').setValue('Keep this')
      const select = writtenSelect(page)
      expect(select.props('items')).not.toContainEqual({ label: own.name, value: own.agent })
      if (!team)
        expect(page.get('footer').text()).toContain('Choose an agent in a new conversation')
      select.vm.$emit('update:modelValue', onCall.agent)
      await vi.waitFor(() => expect(page.get('header').text()).toContain('on-call'))
      select.vm.$emit('update:modelValue', 'none')
      await flushPromises()
      expect(to('PUT', `${path}/settings`).map(({ body }) => body)).toEqual([
        { agent: onCall.agent },
        { agent: null },
      ])
      expect(page.get('header').text()).not.toContain('on-call')
      expect(page.get('textarea').element.value).toBe('Keep this')
      page.unmount()
    },
  )

  it.each([onCall, own])('does not substitute the default for missing $name', async (agent) => {
    const read = conversation(done('Ready'))
    const { to } = await hub({
      'GET /api/v1/agents': [catalogue],
      'GET /api/v1/written-agents': [json({ agents: [] })],
      'GET /api/v1/sessions/one': [json({ ...read, agent: agent.agent })],
    })
    const page = await mountSuspended(ConversationView, {
      props: { address: { team: null, name: 'one' } },
    })
    await flushPromises()
    await page.get('textarea').setValue('Do not send this')
    await page.get('form').trigger('submit')
    await flushPromises()
    expect(to('POST', '/api/v1/sessions/one/messages')).toEqual([])
    expect(to('PUT', '/api/v1/sessions/one/settings')).toHaveLength(0)
    if (agent === own) {
      expect(writtenSelect(page)).toBeUndefined()
      expect(page.get('footer a[href]').text()).toContain('Choose an agent in a new conversation')
    } else expect(page.get('[aria-label="Written agent"]').text()).toContain(agent.name)
    page.unmount()
  })

  it('disables the team agent choice and explains why until the turn has stopped', async () => {
    await hub({
      'GET /api/v1/agents': [catalogue],
      'GET /api/v1/written-agents': [json({ agents: [onCall] })],
      'GET /api/v1/teams/ops/sessions/one': [json(conversation(turn({ state: 'stopping' })))],
      'GET /api/v1/turns/t1/events': [openStream().answer],
    })
    const page = await mountSuspended(ConversationView, {
      props: { address: { team: 'ops', name: 'one' } },
    })
    await flushPromises()
    expect(page.get('[aria-label="Written agent"]').attributes('disabled')).toBeDefined()
    expect(page.get('footer').text()).toContain('after this turn')
    page.unmount()
  })

  it('lists agents apart from skills and only links to the ones readable or editable', async () => {
    const { asked } = await hub({
      'GET /api/v1/written-agents': [matrix],
      'GET /api/v1/agent-templates': [json({ templates: [] })],
      'GET /api/v1/skills': [
        json({
          in_use: [{ ...onCall, agent: true }, invoice],
          written: [
            { scope: 'personal/p1', name: 'draft-one', version: 1, state: 'draft', agent: true },
          ],
        }),
      ],
    })
    const agents = await mountSuspended(AgentsPage)
    await vi.waitFor(() => expect(agents.text()).toContain('Looks into an alert.'))
    const card = (name: string) => agents.findAll('li').find((row) => row.text().startsWith(name))!
    expect(card('view').text()).toContain('Visible only')
    expect(card('view').find('a').exists()).toBe(false)
    for (const name of ['on-call', 'edit', 'both']) {
      const row = card(name)
      expect(row.get('a').text()).toBe(name)
      expect(row.text().includes('Can invoke')).toBe(name !== 'edit')
      expect(row.text().includes('Can edit')).toBe(name !== 'on-call')
    }
    expect(asked.some((one) => one.path.includes('connection'))).toBe(false)
    expect(agents.text()).toContain('draft-one')
    expect(agents.text()).not.toContain('invoices')

    const skills = await mountSuspended(SkillsPage)
    await vi.waitFor(() => expect(skills.text()).toContain('About invoices.'))
    expect(skills.text()).not.toContain('on-call')
    expect(skills.text()).not.toContain('draft-one')
    agents.unmount()
    skills.unmount()
  })

  it('does not treat an invisible history as permission to write a new agent', async () => {
    await hub({
      'GET /api/v1/skills/helper/history': [refused('unknown_skill', 404)],
      'GET /api/v1/agent-parts': [refused('forbidden', 403)],
    })
    const page = await mountSuspended(VersionPage, {
      route: '/agents/helper/versions/1?scope=team%2Fops',
    })
    await vi.waitFor(() => expect(page.text()).toContain('You may not do this'))
    expect(page.find('textarea').exists()).toBe(false)
    expect(page.text()).not.toContain('Save draft')
    page.unmount()
  })

  it('starts a new agent and fills its tools from the list', async () => {
    await hub({
      'GET /api/v1/skills/helper/history': [refused('unknown_skill', 404)],
      'GET /api/v1/agent-parts': [
        json({
          tools: [{ name: 'jira/create_issue', description: 'Files an issue.' }],
          skills: [],
        }),
      ],
    })
    const page = await mountSuspended(VersionPage, {
      route: '/agents/helper/versions/1?scope=personal%2Fp1',
    })
    const text = () => page.get<HTMLTextAreaElement>('textarea').element.value
    await vi.waitFor(() => expect(page.text()).toContain('Files an issue.'))
    expect(text()).toContain('name: helper')
    const choice = page.get('[aria-label="Delegation"]')
    expect(choice.text()).toContain('Auto')
    page.getComponent({ name: 'USelect' }).vm.$emit('update:modelValue', 'prefer')
    await flushPromises()
    expect(text()).toContain('\ndelegation: prefer\n')

    await page.get('button[aria-label="Add jira/create_issue"]').trigger('click')
    await flushPromises()

    expect(text()).toContain('tools: [jira/create_issue]')
    expect(text()).toContain('\ndelegation: prefer\n')
    expect(page.text()).toContain('Named')
    expect(page.text()).not.toContain('Add a file')

    const raw = text().replace('delegation: prefer', 'delegation: unknown')
    await page.get('textarea').setValue(raw)
    expect(text()).toBe(raw)
    expect(page.find('[aria-label="Delegation"]').exists()).toBe(false)
    expect(page.text()).toContain('Edit delegation in AGENT.md')
    await page.get('textarea').setValue(raw.replace('unknown', 'disabled'))
    expect(page.get('[aria-label="Delegation"]').text()).toContain('Disabled')
    page.unmount()
  })

  const coder = {
    name: 'coder',
    description: 'Changes code.',
    text: '---\nname: helper\ndescription: Changes code.\ntools: [sandbox, ask]\n---\nYou change code.\n',
    missing: ['sandbox'],
  }

  it('offers the templates for a new agent', async () => {
    const { to } = await hub({
      'GET /api/v1/written-agents': [json({ agents: [] })],
      'GET /api/v1/skills': [json({ in_use: [], written: [] })],
      'GET /api/v1/agent-templates': [json({ templates: [coder] })],
    })
    const page = await mountSuspended(AgentsPage)
    await vi.waitFor(() => expect(page.findComponent({ name: 'USelect' }).exists()).toBe(true))
    page.findComponent({ name: 'USelect' }).vm.$emit('update:modelValue', 'coder')
    await flushPromises()

    expect(page.text()).toContain('Changes code.')
    expect(
      page.get<HTMLInputElement>('input[aria-label="Name of the new agent"]').element.value,
    ).toBe('coder')
    expect(to('GET', '/api/v1/agent-templates')).toHaveLength(1)
    page.unmount()
  })

  it('starts a draft from a template and says what is not here', async () => {
    await hub({
      'GET /api/v1/skills/helper/history': [refused('unknown_skill', 404)],
      'GET /api/v1/agent-templates': [json({ templates: [coder] })],
      'GET /api/v1/agent-parts': [json({ tools: [], skills: [] })],
    })
    const page = await mountSuspended(VersionPage, {
      route: '/agents/helper/versions/1?scope=personal%2Fp1&template=coder',
    })
    await vi.waitFor(() => expect(page.text()).toContain('Not here: sandbox.'))
    const text = page.get<HTMLTextAreaElement>('textarea')
    expect(text.element.value).toBe(coder.text)

    // What the text names no more is not missing.
    await text.setValue(coder.text.replace('[sandbox, ask]', '[ask]'))
    expect(page.text()).not.toContain('Not here')
    page.unmount()
  })
})
