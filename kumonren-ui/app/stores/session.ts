import { defineStore } from 'pinia'
import type { Person, SignInWay } from '~/types/chat'
import { outcome, problemText, type Failure, type Outcome } from '~/utils/outcome'
import { browserLanguage, setInterfaceLocale, t, type Language } from '~/utils/i18n'
import { rememberPackChoice, useLanguagePack } from '~/composables/useLanguagePack'
import { useChatStore } from '~/stores/chat'
import { useConversationsStore } from '~/stores/conversations'

/** `unknown` until the hub has answered who this is. */
type Status = 'unknown' | 'out' | 'in' | 'unreachable'

/** Who is signed in. The secret of the session is in a cookie that no script can read. */
export const useSessionStore = defineStore('session', () => {
  const status = ref<Status>('unknown')
  const person = ref<Person | null>(null)
  /** Whether this person decides who enters. */
  const administrator = ref(false)
  /** Whether this person reads what an administrator reads and changes none of it. */
  const operator = ref(false)
  const auditor = ref(false)
  /** Who runs the technical side of the installation. */
  const operates = computed(() => administrator.value || operator.value)
  /** Who sees how the company is managed. The hub checks every request again. */
  const reviews = computed(() => operates.value || auditor.value)
  /** Whether the hub writes down recordings. */
  const dictation = ref(false)
  /** Whether the hub reads a text aloud. */
  const speech = ref(false)
  const setupAvailable = ref(false)
  const teamSetupAvailable = ref(false)
  const versionAvailable = ref(false)
  const formKey = ref<string | null>(null)
  const way = ref<SignInWay | null>(null)
  const preference = ref<Language | null>(null)
  const browserDefault = ref(browserLanguage())
  const pack = useLanguagePack()
  const owner = computed(() =>
    person.value ? `person:${person.value.id}` : status.value === 'out' ? 'visitor' : null,
  )
  const languageChoice = computed(() => {
    const current = pack.value
    return current && owner.value !== null && current.owners.has(owner.value)
      ? current.locale
      : (preference.value ?? '')
  })
  const effectiveLanguage = computed(() => languageChoice.value || browserDefault.value)
  watch(effectiveLanguage, setInterfaceLocale, { immediate: true, flush: 'sync' })
  const savingLanguage = ref(false)
  const languageFailure = ref<Failure>()
  const failure = ref<Failure>()
  const problem = computed(() => {
    if (!failure.value) return null
    if (failure.value.status === 401) return t('shell.badToken')
    if (failure.value.code === 'company_sign_in') return t('shell.emergencyOff')
    return problemText(failure.value)
  })
  let revision = 0
  let ownerEpoch = 0
  /**
   * Whose pages are open. They stay while this person signs in again, with what
   * was typed on them, and close for anybody else.
   */
  const pagesOf = ref<string | null>(null)

  const api = () =>
    useApiClient({
      baseUrl: window.location.origin,
      fetch: (request) => globalThis.fetch(request),
    })

  async function load() {
    const request = ++revision
    const me = await outcome(api().GET('/api/v1/me'))
    if (request !== revision) return
    if (me.ok) return enter(me.data)
    if (me.status === 401) return expired()
    status.value = 'unreachable'
    failure.value = me
  }

  function enter(me: {
    person: Person
    form_key: string | null
    administrator: boolean
    operator?: boolean
    auditor?: boolean
    dictation?: boolean
    speech?: boolean
    setup_available?: boolean
    team_setup_available?: boolean
    version_available?: boolean
    language?: Language | null
  }) {
    // A profile refresh for the same signed-in person does not end their language save.
    if (person.value?.id !== me.person.id) resetLanguageAction()
    // What somebody else has written here is not for this person.
    if (pagesOf.value !== null && pagesOf.value !== me.person.id) forget()
    pagesOf.value = me.person.id
    person.value = me.person
    administrator.value = me.administrator
    operator.value = me.operator === true
    auditor.value = me.auditor === true
    dictation.value = me.dictation === true
    speech.value = me.speech === true
    setupAvailable.value = me.setup_available === true
    teamSetupAvailable.value = me.team_setup_available === true
    versionAvailable.value = me.version_available === true
    formKey.value = me.form_key
    failure.value = undefined
    applyLanguagePreference(me.language ?? null)
    status.value = 'in'
  }

  function applyLanguagePreference(choice: Language | null) {
    if (choice === null) browserDefault.value = browserLanguage()
    preference.value = choice
  }

  function resetLanguageAction() {
    ownerEpoch++
    savingLanguage.value = false
    languageFailure.value = undefined
  }

  async function chooseLanguage(choice: string) {
    const scope = owner.value
    if (scope === null || savingLanguage.value) return
    if (pack.value?.locale === choice) {
      rememberPackChoice(pack.value, scope, true)
      languageFailure.value = undefined
      return
    }
    if (choice !== 'en' && choice !== 'ru') return
    if (status.value === 'out') {
      // A signed-out visitor cannot change the next person's profile.
      if (pack.value) rememberPackChoice(pack.value, scope, false)
      applyLanguagePreference(choice)
      return
    }
    if (!person.value || !formKey.value) return
    const requestEpoch = ownerEpoch
    savingLanguage.value = true
    languageFailure.value = undefined
    const answer = await outcome(
      api().PUT('/api/v1/me/language', {
        params: { header: { 'x-form-key': formKey.value } },
        body: { language: choice },
      }),
    )
    if (requestEpoch !== ownerEpoch) return
    savingLanguage.value = false
    if (answer.ok) {
      if (pack.value) rememberPackChoice(pack.value, scope, false)
      applyLanguagePreference(choice)
    } else if (answer.status === 401) await expired()
    else if (answer.code === 'invalid_form_key') await load()
    else languageFailure.value = answer
  }

  function forget() {
    useChatStore().forget()
    useConversationsStore().forget()
  }

  /** The session is over. The address stays, so the person comes back to it. */
  async function expired() {
    const request = ++revision
    resetLanguageAction()
    applyLanguagePreference(null)
    person.value = null
    administrator.value = false
    operator.value = false
    auditor.value = false
    setupAvailable.value = false
    teamSetupAvailable.value = false
    versionAvailable.value = false
    formKey.value = null
    const ways = await outcome(api().GET('/api/v1/sign-in'))
    if (request !== revision) return
    if (ways.ok) {
      way.value = ways.data
      failure.value = undefined
      status.value = 'out'
    } else {
      failure.value = ways
      status.value = 'unreachable'
    }
  }

  async function signIn(token: string) {
    const signedIn = await outcome(api().POST('/api/v1/browser-session', { body: { token } }))
    // Its answer does not say who is an administrator.
    if (signedIn.ok) return load()
    failure.value = signedIn
  }

  async function signOut(): Promise<Outcome<unknown>> {
    const header = formKey.value === null ? {} : { 'x-form-key': formKey.value }
    const ended = await outcome(api().DELETE('/api/v1/browser-session', { params: { header } }))
    if (ended.ok || ended.status === 401) {
      forget()
      pagesOf.value = null
      await expired()
    } else if (ended.code === 'invalid_form_key') {
      await load()
    }
    return ended
  }

  return {
    /** A program in a terminal asks: whoever is signed in here has to choose too. */
    choose: expired,
    status,
    person,
    administrator,
    operator,
    auditor,
    operates,
    reviews,
    dictation,
    speech,
    setupAvailable,
    teamSetupAvailable,
    versionAvailable,
    pagesOf,
    formKey,
    way,
    problem,
    pack,
    languageChoice,
    chooseLanguage,
    savingLanguage,
    languageFailure,
    load,
    expired,
    signIn,
    signOut,
  }
})
