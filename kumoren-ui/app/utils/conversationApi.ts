import type { Address, Conversation, ConversationPage, Decision } from '~/types/chat'
import { outcome, type Outcome } from './outcome'
import type { useHub } from '~/composables/useHub'

type Hub = ReturnType<typeof useHub>

/** The page of a conversation, and its key wherever one is needed. */
export function pathOf({ team, name }: Address): string {
  const encoded = encodeURIComponent(name)
  return team === null ? `/c/${encoded}` : `/t/${encodeURIComponent(team)}/${encoded}`
}

/** One page of the list; `null` is the first. */
export function listConversations(
  hub: Hub,
  cursor: string | null,
): Promise<Outcome<ConversationPage>> {
  const query = cursor === null ? {} : { cursor }
  return outcome(hub.GET('/api/v1/sessions', { params: { query } }))
}

// The same requests for both kinds of agents.

export function readConversation(
  hub: Hub,
  { team, name }: Address,
): Promise<Outcome<Conversation>> {
  return team === null
    ? outcome(hub.GET('/api/v1/sessions/{name}', { params: { path: { name } } }))
    : outcome(hub.GET('/api/v1/teams/{team}/sessions/{name}', { params: { path: { team, name } } }))
}

export function sendMessage(
  hub: Hub,
  { team, name }: Address,
  text: string,
  key: string,
): Promise<Outcome<unknown>> {
  const header = { 'idempotency-key': key }
  const body = { text }
  return team === null
    ? outcome(
        hub.POST('/api/v1/sessions/{name}/messages', { params: { path: { name }, header }, body }),
      )
    : outcome(
        hub.POST('/api/v1/teams/{team}/sessions/{name}/messages', {
          params: { path: { team, name }, header },
          body,
        }),
      )
}

export function stopTurn(
  hub: Hub,
  { team, name }: Address,
  turnId: string,
): Promise<Outcome<unknown>> {
  return team === null
    ? outcome(
        hub.POST('/api/v1/sessions/{name}/turns/{turn_id}/stop', {
          params: { path: { name, turn_id: turnId } },
        }),
      )
    : outcome(
        hub.POST('/api/v1/teams/{team}/sessions/{name}/turns/{turn_id}/stop', {
          params: { path: { team, name, turn_id: turnId } },
        }),
      )
}

export function renameConversation(
  hub: Hub,
  { team, name }: Address,
  title: string,
): Promise<Outcome<{ title: string }>> {
  const body = { title }
  return team === null
    ? outcome(hub.PUT('/api/v1/sessions/{name}/title', { params: { path: { name } }, body }))
    : outcome(
        hub.PUT('/api/v1/teams/{team}/sessions/{name}/title', {
          params: { path: { team, name } },
          body,
        }),
      )
}

export function removeConversation(hub: Hub, { team, name }: Address): Promise<Outcome<unknown>> {
  return team === null
    ? outcome(hub.DELETE('/api/v1/sessions/{name}', { params: { path: { name } } }))
    : outcome(
        hub.DELETE('/api/v1/teams/{team}/sessions/{name}', { params: { path: { team, name } } }),
      )
}

export interface CardAnswer {
  turnId: string
  id: string
  /** What the person saw: the hub refuses an answer to anything else. */
  digest: string
  decision: Decision
}

export function answerCard(
  hub: Hub,
  { team, name }: Address,
  { turnId, id, digest, decision }: CardAnswer,
): Promise<Outcome<unknown>> {
  const body = { decision, action_digest: digest }
  return team === null
    ? outcome(
        hub.POST('/api/v1/sessions/{name}/turns/{turn_id}/approvals/{id}', {
          params: { path: { name, turn_id: turnId, id } },
          body,
        }),
      )
    : outcome(
        hub.POST('/api/v1/teams/{team}/sessions/{name}/turns/{turn_id}/approvals/{id}', {
          params: { path: { team, name, turn_id: turnId, id } },
          body,
        }),
      )
}
