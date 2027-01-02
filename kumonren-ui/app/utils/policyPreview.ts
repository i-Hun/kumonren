import type { paths } from '~/types/api'
import { t } from '~/utils/i18n'

type Preview =
  paths['/api/v1/policy-preview']['post']['responses'][200]['content']['application/json']
type Decision = Preview['rows'][number]['after']
type Missing = Decision['missing'][number]
type Gap = Preview['gaps'][number]['gap']

const reasons: Record<Decision['reason'], string> = {
  mark: 'admin.byMark',
  level: 'admin.byLevel',
  person: 'admin.byPerson',
  team: 'admin.byTeam',
  rule: 'admin.byRule',
  shut_out: 'admin.byShutOut',
  not_in_team: 'admin.byNotInTeam',
  no_server: 'admin.byNoServer',
  not_for_them: 'admin.byNotForThem',
  no_tool: 'admin.byNoTool',
  unreadable: 'admin.byUnreadable',
}

const notes = {
  missing: {
    address: 'admin.missingAddress',
    call_count: 'admin.missingCallCount',
    connection: 'admin.missingConnection',
    sign_in: 'admin.missingSignIn',
    no_approver: 'admin.missingNoApprover',
  } satisfies Record<Missing, string>,
  gap: {
    no_tool_servers: 'admin.gapNoToolServers',
    no_recent_calls: 'admin.gapNoRecentCalls',
    unknown_tool: 'admin.gapUnknownTool',
  } satisfies Record<Gap, string>,
}

export function noteKey(kind: 'missing', one: Missing): string
export function noteKey(kind: 'gap', one: Gap): string
export function noteKey(kind: 'missing' | 'gap', one: Missing | Gap): string {
  return (notes[kind] as Record<string, string>)[one]!
}

/** A decision and what made it, in words. */
export function decisionText(decision: Decision): string {
  const people = decision.approvers.map((one) => one.name).join(', ')
  const verdict =
    decision.decision === 'allow'
      ? t('admin.decisionAllow')
      : decision.decision === 'deny'
        ? t('admin.decisionDeny')
        : people
          ? t('admin.decisionAskWho', { people })
          : t('admin.decisionAsk')
  return t('admin.decisionWhy', { decision: verdict, reason: t(reasons[decision.reason]) })
}
