import type {
  Address,
  ChatFile,
  Checkpoint,
  CheckpointChanges,
  Conversation,
  ConversationPage,
  Decision,
} from '~/types/chat'
import { outcome, type Outcome } from './outcome'
import type { useHub } from '~/composables/useHub'
import type { components } from '~/types/api'
import { teamPath } from './teamSpace'

type Hub = ReturnType<typeof useHub>

/** The page of a conversation, and its key wherever one is needed. */
export function pathOf({ team, name }: Address): string {
  const encoded = encodeURIComponent(name)
  return team === null ? `/c/${encoded}` : `/t/${encodeURIComponent(team)}/${encoded}`
}

export function teamConversationPath(team: string, name: string): string {
  return teamPath(team, `conversations/c/${encodeURIComponent(name)}`)
}

/**
 * One page of the list; `null` is the first. An unattended reading is one that
 * the person did not cause, and it does not keep their session.
 */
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
  files: string[],
  model: string | undefined,
  key: string,
  agent?: string,
): Promise<Outcome<unknown>> {
  const header = { 'idempotency-key': key }
  const body = {
    text,
    ...(model && { model }),
    ...(files.length > 0 && { files }),
    ...(agent && { agent }),
  }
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

export type BranchPoint = components['schemas']['ConversationBranch']

/** Starts a new conversation in the same scope, without sending a message. */
export function branchConversation(
  hub: Hub,
  { team, name }: Address,
  body: BranchPoint,
  key: string,
): Promise<Outcome<{ name: string }>> {
  const header = { 'idempotency-key': key }
  return team === null
    ? outcome(
        hub.POST('/api/v1/sessions/{name}/branch', { params: { path: { name }, header }, body }),
      )
    : outcome(
        hub.POST('/api/v1/teams/{team}/sessions/{name}/branch', {
          params: { path: { team, name }, header },
          body,
        }),
      )
}

/** Takes the last message and its answer back; the reply has its text and files. */
export function undoExchange(
  hub: Hub,
  { team, name }: Address,
  key: string,
): Promise<Outcome<{ text: string; files: ChatFile[] }>> {
  const header = { 'idempotency-key': key }
  return team === null
    ? outcome(hub.POST('/api/v1/sessions/{name}/undo', { params: { path: { name }, header } }))
    : outcome(
        hub.POST('/api/v1/teams/{team}/sessions/{name}/undo', {
          params: { path: { team, name }, header },
        }),
      )
}

export function retryExchange(
  hub: Hub,
  { team, name }: Address,
  key: string,
): Promise<Outcome<unknown>> {
  const header = { 'idempotency-key': key }
  return team === null
    ? outcome(hub.POST('/api/v1/sessions/{name}/retry', { params: { path: { name }, header } }))
    : outcome(
        hub.POST('/api/v1/teams/{team}/sessions/{name}/retry', {
          params: { path: { team, name }, header },
        }),
      )
}

export function compactConversation(hub: Hub, { team, name }: Address): Promise<Outcome<unknown>> {
  return team === null
    ? outcome(hub.POST('/api/v1/sessions/{name}/compact', { params: { path: { name } } }))
    : outcome(
        hub.POST('/api/v1/teams/{team}/sessions/{name}/compact', {
          params: { path: { team, name } },
        }),
      )
}

export function cancelMessage(
  hub: Hub,
  { team, name }: Address,
  sequence: number,
): Promise<Outcome<unknown>> {
  return team === null
    ? outcome(
        hub.DELETE('/api/v1/sessions/{name}/messages/{sequence}', {
          params: { path: { name, sequence } },
        }),
      )
    : outcome(
        hub.DELETE('/api/v1/teams/{team}/sessions/{name}/messages/{sequence}', {
          params: { path: { team, name, sequence } },
        }),
      )
}

export function reorderMessages(
  hub: Hub,
  { team, name }: Address,
  sequences: number[],
): Promise<Outcome<unknown>> {
  const body = { sequences }
  return team === null
    ? outcome(hub.PUT('/api/v1/sessions/{name}/queue', { params: { path: { name } }, body }))
    : outcome(
        hub.PUT('/api/v1/teams/{team}/sessions/{name}/queue', {
          params: { path: { team, name } },
          body,
        }),
      )
}

export function changeSettings(
  hub: Hub,
  { team, name }: Address,
  body: { model: string } | { agent: string | null },
): Promise<Outcome<unknown>> {
  return team === null
    ? outcome(hub.PUT('/api/v1/sessions/{name}/settings', { params: { path: { name } }, body }))
    : outcome(
        hub.PUT('/api/v1/teams/{team}/sessions/{name}/settings', {
          params: { path: { team, name } },
          body,
        }),
      )
}

export function listFiles(
  hub: Hub,
  { team, name }: Address,
): Promise<Outcome<{ files: ChatFile[] }>> {
  return team === null
    ? outcome(hub.GET('/api/v1/sessions/{name}/files', { params: { path: { name } } }))
    : outcome(
        hub.GET('/api/v1/teams/{team}/sessions/{name}/files', { params: { path: { team, name } } }),
      )
}

/** A request whose body is the file. */
export function bytesOf(file: File) {
  return {
    // The document has no better type for bytes than text.
    body: file as unknown as string,
    bodySerializer: () => file,
    headers: { 'content-type': 'application/octet-stream' },
  }
}

export function uploadFile(
  hub: Hub,
  { team, name }: Address,
  file: File,
): Promise<Outcome<ChatFile>> {
  const query = { name: file.name }
  const sent = bytesOf(file)
  return team === null
    ? outcome(
        hub.POST('/api/v1/sessions/{name}/files', { params: { path: { name }, query }, ...sent }),
      )
    : outcome(
        hub.POST('/api/v1/teams/{team}/sessions/{name}/files', {
          params: { path: { team, name }, query },
          ...sent,
        }),
      )
}

/** Where a browser downloads a file. */
export function filePath({ team, name }: Address, id: string): string {
  const conversation = `sessions/${encodeURIComponent(name)}/files/${id}`
  return team === null
    ? `/api/v1/${conversation}`
    : `/api/v1/teams/${encodeURIComponent(team)}/${conversation}`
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

export type ApprovalReview = components['schemas']['ApprovalReview']

export function readApprovalReview(
  hub: Hub,
  { team, name }: Address,
  turnId: string,
  id: string,
  signal: AbortSignal,
): Promise<Outcome<ApprovalReview>> {
  const path = { name, turn_id: turnId, id }
  return team === null
    ? outcome(
        hub.GET('/api/v1/sessions/{name}/turns/{turn_id}/approvals/{id}', {
          params: { path },
          cache: 'no-store',
          signal,
        }),
      )
    : outcome(
        hub.GET('/api/v1/teams/{team}/sessions/{name}/turns/{turn_id}/approvals/{id}', {
          params: { path: { ...path, team } },
          cache: 'no-store',
          signal,
        }),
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
  reviewProof?: string,
): Promise<Outcome<unknown>> {
  const body = {
    decision,
    action_digest: digest,
    ...(decision === 'approve' && reviewProof !== undefined && { review_proof: reviewProof }),
  }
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

export interface QuestionAnswer {
  turnId: string
  id: string
  /** The text of an option, or own words. It permits no action. */
  answer: string
}

export function answerQuestion(
  hub: Hub,
  { team, name }: Address,
  { turnId, id, answer }: QuestionAnswer,
): Promise<Outcome<unknown>> {
  const body = { answer }
  return team === null
    ? outcome(
        hub.POST('/api/v1/sessions/{name}/turns/{turn_id}/questions/{id}', {
          params: { path: { name, turn_id: turnId, id } },
          body,
        }),
      )
    : outcome(
        hub.POST('/api/v1/teams/{team}/sessions/{name}/turns/{turn_id}/questions/{id}', {
          params: { path: { team, name, turn_id: turnId, id } },
          body,
        }),
      )
}

// Checkpoints are of the own agent: a team has none.

export function listCheckpoints(
  hub: Hub,
  name: string,
): Promise<Outcome<{ checkpoints: Checkpoint[] }>> {
  return outcome(hub.GET('/api/v1/sessions/{name}/checkpoints', { params: { path: { name } } }))
}

export function readCheckpoint(
  hub: Hub,
  name: string,
  id: string,
): Promise<Outcome<CheckpointChanges>> {
  return outcome(
    hub.GET('/api/v1/sessions/{name}/checkpoints/{id}', { params: { path: { name, id } } }),
  )
}

export function restoreCheckpoint(hub: Hub, name: string, id: string): Promise<Outcome<unknown>> {
  return outcome(
    hub.POST('/api/v1/sessions/{name}/checkpoints/{id}/restore', {
      params: { path: { name, id } },
    }),
  )
}
