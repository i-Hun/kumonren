import type { components } from '~/types/api'
import type { ResultChecks } from '~/composables/useTeamBoard'
import { t } from './i18n'
import { parseDollars } from './money'
import { emptyDraft, type PlanDraft, planRequest, unixSeconds } from './plan'

type Check = components['schemas']['ResultCheck']
export type CardCheck = components['schemas']['CardCheck']
export type CheckedBy = ResultChecks['default']

/** Who checks the result of a new card, as the form holds it. */
export interface CheckDraft {
  /** Null until the person chooses: then the hub decides by its autonomy level. */
  by: CheckedBy | null
  goal: PlanDraft
  evidence: boolean
  verifier: string
  reviewer: string
  /** One name in a line. */
  checks: string
  attempts: string
  /** Dollars. */
  budget: string
  /** Local time, as a `datetime-local` input gives it. */
  deadline: string
  artifact: string
  repo: string
  pull: string
  head: string
}

export function emptyCheck(): CheckDraft {
  return {
    by: null,
    goal: { ...emptyDraft(), mode: 'goal' },
    evidence: false,
    verifier: '',
    reviewer: '',
    checks: '',
    attempts: '3',
    budget: '',
    deadline: '',
    artifact: '',
    repo: '',
    pull: '',
    head: '',
  }
}

const whole = (text: string) => (/^\s*\d+\s*$/.test(text) ? Number(text) : null)

/** What the hub gets, nothing without a choice, or the field that cannot be sent.
 * The hub judges the values. */
export function checkRequest(draft: CheckDraft): { check?: Check } | { field: string } {
  switch (draft.by) {
    case null:
      return {}
    case 'nobody':
      return { check: { by: 'nobody' } }
    case 'person':
      return { check: { by: 'person', ...(draft.evidence && { evidence: true }) } }
    case 'automatic': {
      const read = planRequest(draft.goal)
      if ('field' in read) return read
      const { mode: _, criterion, ...limits } = read.plan
      return { check: { by: 'automatic', criterion: criterion ?? '', ...limits } }
    }
    case 'agent': {
      if (!draft.reviewer && !draft.verifier) return { field: 'reviewer' }
      const checks = draft.checks
        .split('\n')
        .map((name) => name.trim())
        .filter(Boolean)
      if (!checks.length) return { field: 'checks' }
      const attempts = whole(draft.attempts)
      if (attempts === null) return { field: 'max_attempts' }
      const budget = parseDollars(draft.budget)
      if (budget === null) return { field: 'budget_micro' }
      const deadline = unixSeconds(draft.deadline)
      if (deadline === null) return { field: 'deadline' }
      const both = !!draft.reviewer && !!draft.verifier
      const pull = whole(draft.pull)
      if (both && pull === null) return { field: 'pull' }
      return {
        check: {
          by: 'agent',
          ...(draft.verifier && { verifier: draft.verifier }),
          ...(draft.reviewer && { reviewer: draft.reviewer }),
          checks,
          max_attempts: attempts,
          deadline,
          budget_micro: budget,
          ...(draft.artifact.trim() && { artifact: draft.artifact.trim() }),
          ...(both && { repo: draft.repo.trim(), pull, head_sha: draft.head.trim() }),
        },
      }
    }
  }
}

/** The options of the form. One that is not available says why. */
export function checkOptions(offered: ResultChecks) {
  const help = {
    nobody: t('resultCheck.nobodyHelp'),
    automatic: offered.person_accepts
      ? t('resultCheck.automaticThenPerson')
      : t('resultCheck.automaticHelp'),
    agent: t('resultCheck.agentHelp'),
    person: t('resultCheck.personHelp'),
  }
  const labels = {
    nobody: t('resultCheck.nobody'),
    automatic: t('resultCheck.automatic'),
    agent: t('resultCheck.agent'),
    person: t('resultCheck.person'),
  }
  const reasons = {
    acceptance_required: t('resultCheck.acceptanceRequired'),
    team_boards_only: t('resultCheck.teamBoardsOnly'),
    full_autonomy_required: t('resultCheck.fullAutonomyRequired'),
    no_agents: t('resultCheck.noAgents'),
  }
  return offered.options.map(({ by, reason }) => ({
    value: by,
    label: labels[by],
    description: reason ? `${help[by]} ${reasons[reason]}` : help[by],
    disabled: reason !== null,
  }))
}

/** Who checks a card, in order, as one phrase. */
export function checkedBy(check: CardCheck): string {
  const steps = {
    automatic: t('resultCheck.stepAutomatic'),
    verifier: t('resultCheck.stepVerifier'),
    reviewer: t('resultCheck.stepReviewer'),
    person: t('resultCheck.stepPerson'),
  }
  if (!check.by.length) return t('resultCheck.nobody')
  const text = check.by
    .map((step) => steps[step])
    .reduceRight((next, first) => t('resultCheck.steps', { first, next }))
  return text.charAt(0).toLocaleUpperCase() + text.slice(1)
}

export function missingText(check: CardCheck): string[] {
  const words = {
    result: t('resultCheck.missingResult'),
    evidence: t('resultCheck.missingEvidence'),
    artifact: t('resultCheck.missingArtifact', { name: check.policy?.artifact }),
    change: t('resultCheck.missingChange'),
    automatic: t('resultCheck.missingAutomatic'),
    verifier: t('resultCheck.missingVerifier'),
    reviewer: t('resultCheck.missingReviewer'),
    person: t('resultCheck.missingPerson'),
  }
  return check.missing.map((one) => words[one])
}
