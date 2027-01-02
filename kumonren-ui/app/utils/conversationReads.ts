// What the pages read of conversations. An unattended reading is one that the
// person did not cause, and it does not keep their session.

import type { useHub } from '~/composables/useHub'
import type { Address, ChatFile, Conversation, ConversationPage, StepsPage } from '~/types/chat'
import { outcome, type Outcome } from '~/utils/outcome'

type Hub = ReturnType<typeof useHub>

/** One page of the list; `null` is the first. */
export function listConversations(
  hub: Hub,
  cursor: string | null,
  unattended: boolean,
  team: string | null,
): Promise<Outcome<ConversationPage>> {
  const query = { ...(cursor !== null && { cursor }), ...(team !== null && { team }) }
  const header = unattended ? { 'x-unattended': '1' as const } : {}
  return outcome(hub.GET('/api/v1/sessions', { params: { query, header } }))
}

// The same requests for both kinds of agents.

export function byItself(unattended: boolean): Record<string, string> {
  return unattended ? { 'x-unattended': '1' } : {}
}

export function readConversation(
  hub: Hub,
  { team, name }: Address,
  unattended: boolean,
): Promise<Outcome<Conversation>> {
  const headers = byItself(unattended)
  return team === null
    ? outcome(hub.GET('/api/v1/sessions/{name}', { params: { path: { name } }, headers }))
    : outcome(
        hub.GET('/api/v1/teams/{team}/sessions/{name}', {
          params: { path: { team, name } },
          headers,
        }),
      )
}

/** The steps of a turn that are new or changed after the cursor of the last page. */
export function readSteps(
  hub: Hub,
  turnId: string,
  after: string | undefined,
  unattended: boolean,
): Promise<Outcome<StepsPage>> {
  return outcome(
    hub.GET('/api/v1/turns/{turn_id}/steps', {
      params: { path: { turn_id: turnId }, query: { limit: 200, after } },
      headers: byItself(unattended),
    }),
  )
}

export function listFiles(
  hub: Hub,
  { team, name }: Address,
  unattended: boolean,
): Promise<Outcome<{ files: ChatFile[] }>> {
  const headers = byItself(unattended)
  return team === null
    ? outcome(hub.GET('/api/v1/sessions/{name}/files', { params: { path: { name } }, headers }))
    : outcome(
        hub.GET('/api/v1/teams/{team}/sessions/{name}/files', {
          params: { path: { team, name } },
          headers,
        }),
      )
}
