import type { paths } from '~/types/api'
import { t } from './i18n'

export type McpServers =
  paths['/api/v1/mcp-servers']['get']['responses'][200]['content']['application/json']
export type McpServer = McpServers['servers'][number]

export type ToolMode = 'allow' | 'ask' | 'ask_alone'

/** A tool of a published text. What this page does not change stays as it is. */
export interface ServerTool {
  name: string
  description: string
  mode: ToolMode
  /** Whether agents see what the server says of a failed call. */
  show_error_text?: boolean
  /** For whoever reads the text, such as what of an answer the model sees. */
  remark?: string
  [other: string]: unknown
}

/** How each person signs in at the provider of a server. */
export interface SignInClient {
  authorization_endpoint: string
  token_endpoint: string
  client_id: string
  scope: string
  [other: string]: unknown
}

/** The published text of a server. */
export interface ServerText {
  url: string
  protocol: string
  key: 'shared' | SignInClient
  description: string
  tools: ServerTool[]
}

export function readText(text: string): ServerText {
  return JSON.parse(text) as ServerText
}

/** Whether both say the same: the order of a list counts, that of fields does not. */
export function sameJson(one: unknown, other: unknown): boolean {
  const canonical = (value: unknown) =>
    JSON.stringify(value, (_, part: unknown) =>
      part && typeof part === 'object' && !Array.isArray(part)
        ? Object.fromEntries(Object.entries(part).sort(([a], [b]) => (a < b ? -1 : 1)))
        : part,
    )
  return canonical(one) === canonical(other)
}

/** Who answers for a yes, in words, under the level of the installation. */
export function autonomyText(level: McpServers['autonomy']): string {
  if (level === 'full') return t('admin.full')
  if (level === 'critical') return t('admin.critical')
  if (level === 'reversible') return t('admin.reversible')
  return t('admin.readMode')
}

export function toolModes(): { value: ToolMode; label: string }[] {
  return [
    { value: 'allow', label: t('admin.noQuestion') },
    { value: 'ask', label: t('admin.ask') },
    { value: 'ask_alone', label: t('admin.askAlone') },
  ]
}

/** Why the hub did not do it, with what it says is wrong with the server. */
export function serverProblem(answer: { code: string; status: number; problem?: string }): string {
  if (answer.problem && answer.code === 'server_not_read') {
    return t('admin.noTools', { problem: answer.problem })
  }
  if (answer.problem) return t('admin.serverRefused', { problem: answer.problem })
  switch (answer.code) {
    case 'mcp_off':
      return t('admin.serversOff')
    case 'server_name_taken':
      return t('admin.serverNameTaken')
    case 'server_off':
      return t('admin.serverOff')
    case 'no_sign_in':
      return t('admin.signInOver')
    case 'invalid_server_name':
      return t('admin.invalidName')
    case 'invalid_key':
      return t('admin.invalidKey')
    case 'invalid_header':
      return t('admin.invalidHeader')
    case 'invalid_teams':
      return t('admin.invalidTeams')
    case 'personal_keys':
      return t('admin.personalKeys')
    case 'hidden_text':
      return t('admin.hiddenText')
    case 'forbidden':
      return t('admin.serversAdmin')
    default:
      return problemText(answer)
  }
}
