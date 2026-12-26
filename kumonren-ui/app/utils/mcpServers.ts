import type { paths } from '~/types/api'

export type McpServers =
  paths['/api/v1/mcp-servers']['get']['responses'][200]['content']['application/json']
export type McpServer = McpServers['servers'][number]

export type ToolMode = 'allow' | 'ask' | 'ask_alone'

/** A tool of a published text. What this page does not change stays as it is. */
export interface ServerTool {
  name: string
  description: string
  mode: ToolMode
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

/** Who answers for a yes, in words, under the level of the installation. */
export function autonomyText(level: McpServers['autonomy']): string {
  if (level === 'full') {
    return 'Agents here ask nobody, whatever you choose for a tool: whoever runs Kumonren has set KUMONREN_AUTONOMY to full.'
  }
  if (level === 'reversible') {
    return 'Agents here ask only before tools marked as impossible to undo (KUMONREN_AUTONOMY is reversible).'
  }
  return 'Agents here ask before every tool that you mark (KUMONREN_AUTONOMY is read).'
}

export const toolModes: { value: ToolMode; label: string }[] = [
  { value: 'allow', label: 'No question' },
  { value: 'ask', label: 'Ask for a yes' },
  { value: 'ask_alone', label: 'Ask, cannot be undone' },
]

/** Why the hub did not do it, with what it says is wrong with the server. */
export function serverProblem(answer: { code: string; status: number; problem?: string }): string {
  const known: Record<string, string> = {
    mcp_off: 'This installation runs no tool servers.',
    server_name_taken: 'A server of a team or of a person has this name already.',
    server_off: 'Switch the server on first.',
    no_sign_in: 'The sign-in is over. Read the tools again.',
    invalid_server_name: 'A name has up to 63 lowercase letters, digits and inner hyphens.',
    invalid_key: 'A key has visible characters, up to 8 KB.',
    invalid_header: 'This header cannot carry a key.',
    invalid_teams: 'Choose at least one team.',
    personal_keys: 'Each person gives this server a key of their own. Only client_secret is kept.',
    hidden_text: 'The text has characters that nobody sees. Take them out of the descriptions.',
    forbidden: 'Only an administrator manages tool servers.',
  }
  if (answer.problem && answer.code === 'server_not_read') {
    return `The server gave no tools: ${answer.problem}`
  }
  if (answer.problem) return `The hub refused the server: ${answer.problem}`
  return known[answer.code] ?? problemText(answer)
}
