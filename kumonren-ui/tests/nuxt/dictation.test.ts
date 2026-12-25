import { mountSuspended } from '@nuxt/test-utils/runtime'
import { flushPromises } from '@vue/test-utils'
import { afterEach, describe, expect, it, vi } from 'vitest'
import MessageBox from '~/components/MessageBox.vue'
import { useChatStore } from '~/stores/chat'
import { useSessionStore } from '~/stores/session'
import { hubStandIn, json, refused } from '../hubStandIn'

const agents = json({
  model: 'm-1',
  models: ['m-1'],
  profile: 'guided',
  teams: [],
  mattermost: false,
  company_sign_in: false,
})

/** A browser with a microphone that records one second of silence. */
function microphone(refuses = false) {
  const stopped = vi.fn()
  const stream = { getTracks: () => [{ stop: stopped }] }
  vi.stubGlobal('navigator', {
    mediaDevices: {
      getUserMedia: () => (refuses ? Promise.reject(new Error('no')) : Promise.resolve(stream)),
    },
  })
  vi.stubGlobal(
    'MediaRecorder',
    class {
      mimeType = 'audio/webm'
      ondataavailable: (event: { data: Blob }) => void = () => {}
      onstop: () => void = () => {}
      start() {}
      stop() {
        this.ondataavailable({ data: new Blob(['sound']) })
        this.onstop()
      }
    },
  )
  vi.stubGlobal(
    'AudioContext',
    class {
      decodeAudioData = async () => ({ duration: 1 })
      close = async () => {}
    },
  )
  vi.stubGlobal(
    'OfflineAudioContext',
    class {
      destination = null
      createBufferSource = () => ({ connect() {}, start() {} })
      startRendering = async () => ({ getChannelData: () => new Float32Array(16_000) })
    },
  )
  return { stopped }
}

async function box(dictation: boolean, answer = json({ text: 'the weeks' })) {
  const hub = hubStandIn({ 'GET /api/v1/agents': [agents], 'POST /api/v1/dictation': [answer] })
  vi.stubGlobal('fetch', hub.fetch)
  const session = useSessionStore()
  session.person = { id: 'ada', name: 'Ada' }
  session.dictation = dictation
  session.formKey = 'key'
  const props = { address: { team: null, name: 'one' }, draft: 'new', placeholder: 'Write' }
  const page = await mountSuspended(MessageBox, { props })
  await flushPromises()
  const press = async (name: string) => {
    await page.find(`button[aria-label="${name}"]`).trigger('click')
    await flushPromises()
  }
  return { hub, page, press }
}

afterEach(() => {
  useChatStore().forget()
  vi.unstubAllGlobals()
})

describe('dictation', () => {
  it('has no button where the hub has none', async () => {
    microphone()
    const { page } = await box(false)
    expect(page.find('button[aria-label="Dictate"]').exists()).toBe(false)
  })

  it('puts the words after what is written, for the person to send', async () => {
    const { stopped } = microphone()
    const { hub, page, press } = await box(true)
    await page.find('textarea').setValue('Compare')
    await press('Dictate')
    await press('Stop recording')
    await vi.waitFor(() => expect(page.find('textarea').element.value).toBe('Compare the weeks'))

    expect(stopped).toHaveBeenCalled()
    const [sent] = hub.to('POST', '/api/v1/dictation')
    expect(sent!.headers.get('content-type')).toBe('audio/wav')
    expect(sent!.headers.get('x-form-key')).toBe('key')
    expect(String(sent!.body).startsWith('RIFF')).toBe(true)
    // Nothing was sent as a message.
    expect(hub.asked.filter(({ path }) => path.endsWith('/messages'))).toEqual([])
  })

  it('says why there are no words', async () => {
    microphone()
    const { page, press } = await box(true, refused('limit_reached', 409))
    await press('Dictate')
    await press('Stop recording')
    await vi.waitFor(() =>
      expect(page.find('[role=alert]').text()).toContain('The spending limit is used up.'),
    )
    expect(page.find('textarea').element.value).toBe('')
  })

  it('says when the browser gives no microphone', async () => {
    microphone(true)
    const { page, press } = await box(true)
    await press('Dictate')
    expect(page.find('[role=alert]').text()).toContain('The browser gave no microphone.')
    expect(page.find('button[aria-label="Dictate"]').exists()).toBe(true)
  })
})
