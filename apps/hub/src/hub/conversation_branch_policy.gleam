//// Evidence that a fresh text conversation can use the source's live policy.
//// Every read here is local to the transaction holding the source session.

import api_keys
import autonomy_store
import delegation
import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/access
import hub/context.{type Context, Context}
import hub/key_session
import hub/message_intake
import hub/model_setting
import hub/person_answers
import hub/reply
import hub/skills.{type Address}
import hub/written_agent
import mattermost_rooms
import people
import person_autonomy
import pog
import rights
import session_branches
import sessions
import skill_hub
import task_threads
import wisp.{type Response}

pub type Proof {
  Proof(
    model: String,
    sandbox: String,
    mode: Option(person_autonomy.ConversationMode),
    agent: Option(Address),
  )
}

pub fn read(
  context: Context,
  tx: pog.Connection,
  person: String,
  team: Option(String),
  name: String,
  source: String,
) -> Result(Proof, Response) {
  use Nil <- result.try(standing(tx, person, team, name, source))
  let deny = fn() { Error(unavailable()) }
  use <- bool.lazy_guard(
    context.reports != [] || result.is_ok(api_keys.key_of_conversation(name)),
    deny,
  )
  use payer <- result.try(
    api_keys.payer(tx, session_id: source)
    |> result.map_error(fn(trouble) {
      key_session.log(trouble)
      retry()
    }),
  )
  use <- bool.lazy_guard(option.is_some(payer), deny)
  use #(sandbox, model, authored, restricted) <- result.try(
    session_branches.source_properties(tx, source)
    |> result.map_error(reply.refuse),
  )
  let expected = case team {
    None ->
      case access.sandbox(context) {
        Some(sandbox) -> sandbox.name_of(person)
        None -> person
      }
    Some(_) -> sessions.per_turn_sandbox
  }
  let same_sandbox =
    sandbox == expected || { team == None && sandbox == person }
  use <- bool.lazy_guard(
    restricted
      || !same_sandbox
      || { option.is_some(team) && option.is_none(access.sandbox(context)) },
    deny,
  )
  use Nil <- result.try(provenance(tx, person, team, source, authored))
  let available = model_setting.names(context.model, context.additional_models)
  use model <- result.try(case model {
    Some(model) ->
      case list.contains(available, model) {
        True -> Ok(model)
        False -> Error(unavailable())
      }
    None -> Error(unavailable())
  })
  // Non-task personal sessions use this override directly. With no override,
  // the same person's effective installation/default rules apply to both.
  // Team sessions use the installation level, not personal conversation rules.
  use mode <- result.try(case team {
    Some(_) -> Ok(None)
    None -> {
      use Nil <- result.try(
        autonomy_store.lock(tx, person:)
        |> result.map_error(fn(_) { retry() }),
      )
      autonomy_store.conversation(tx, session_id: source)
      |> result.map(option.map(_, fn(rule) { rule.mode }))
      |> result.map_error(fn(_) { retry() })
    }
  })
  use chosen <- result.try(
    written_agent.chosen(Context(..context, database: tx), source)
    |> result.map_error(agent_refusal),
  )
  let agent = option.map(chosen, fn(chosen) { chosen.0 })
  Ok(Proof(model, sandbox, mode, agent))
}

fn standing(
  tx: pog.Connection,
  person: String,
  team: Option(String),
  name: String,
  source: String,
) -> Result(Nil, Response) {
  let store = rights.in_transaction(tx)
  let scoped = option.map(team, fn(team) { "team/" <> team })
  use active <- result.try(case access.is_local(person) {
    True -> Ok(True)
    False ->
      people.lock_active(tx, person_id: person)
      |> result.map_error(fn(_) { retry() })
  })
  use <- bool.guard(!active, Error(unknown()))
  use Nil <- result.try(case scoped {
    None -> Ok(Nil)
    Some(scope) ->
      rights.check_locked(tx, person:, action: rights.Use, scope:)
      |> result.map_error(rights_refusal)
  })
  use found <- result.try(
    case team {
      Some(team) -> rights.find_team_session(store, person:, team:, name:)
      None if person == people.local_user.id -> Ok(name)
      None -> rights.find_session(store, person:, name:)
    }
    |> result.map_error(rights_refusal),
  )
  use <- bool.guard(found != source, Error(unknown()))
  use right <- result.try(
    rights.session_right(
      store,
      session_id: source,
      otherwise: people.local_user.id,
    )
    |> result.map_error(rights_refusal),
  )
  case right.person == person && right.team == scoped {
    True -> Ok(Nil)
    False -> Error(unknown())
  }
}

fn provenance(
  tx: pog.Connection,
  person: String,
  team: Option(String),
  source: String,
  authored: Bool,
) -> Result(Nil, Response) {
  let unavailable = Error(unavailable())
  use split <- result.try(
    delegation.of_part(tx, source) |> result.map_error(fn(_) { retry() }),
  )
  use <- bool.guard(option.is_some(split), unavailable)
  use led <- result.try(
    delegation.led_by(tx, source) |> result.map_error(fn(_) { retry() }),
  )
  use <- bool.guard(led != [], unavailable)
  use shared <- result.try(
    mattermost_rooms.mark_of(tx, source) |> result.map_error(fn(_) { retry() }),
  )
  use <- bool.guard(option.is_some(shared), unavailable)
  let board = case team {
    None -> "person/" <> person
    Some(team) -> "team/" <> team
  }
  use task <- result.try(
    task_threads.task_of(tx, board, source)
    |> result.map_error(fn(_) { retry() }),
  )
  use <- bool.guard(option.is_some(task), unavailable)
  case team, access.is_local(person), authored {
    // Local personal names bypass rights on opening, so absent positive
    // provenance this could be a pre-browser conversation of another kind.
    None, True, False -> unavailable
    _, _, _ -> Ok(Nil)
  }
}

pub fn own(
  tx: pog.Connection,
  person: String,
  team: Option(String),
  destination: String,
) -> Result(Nil, Response) {
  let store = rights.in_transaction(tx)
  let opened = case team {
    None ->
      rights.open_session(
        store,
        person:,
        name: destination,
        new_id: destination,
      )
    Some(team) ->
      rights.open_team_session(
        store,
        person:,
        team:,
        name: destination,
        new_id: destination,
      )
  }
  use found <- result.try(result.map_error(opened, rights_refusal))
  case found == destination {
    True -> Ok(Nil)
    False -> Error(retry())
  }
}

pub fn keep(
  tx: pog.Connection,
  person: String,
  destination: String,
  proof: Proof,
) -> Result(Nil, Response) {
  use Nil <- result.try(case proof.mode {
    None -> Ok(Nil)
    Some(mode) ->
      autonomy_store.set_conversation(
        tx,
        person:,
        session_id: destination,
        value: Some(person_autonomy.Conversation(mode, quote: None)),
      )
      |> result.map_error(fn(_) { retry() })
  })
  case proof.agent {
    None -> Ok(Nil)
    Some(agent) -> {
      use Nil <- result.try(
        written_agent.in_service(tx, agent) |> result.map_error(agent_refusal),
      )
      use stored <- result.try(
        skill_hub.choose_agent(
          tx,
          conversation: destination,
          scope: agent.scope,
          name: agent.name,
        )
        |> result.map_error(written_agent.refused)
        |> result.map_error(agent_refusal),
      )
      use <- bool.guard(!stored, Error(retry()))
      message_intake.admit(tx, destination)
      |> result.map_error(fn(reason) {
        use <- bool.lazy_guard(
          reason == sessions.UnknownSession
            || reason == sessions.AgentQuarantined,
          unavailable,
        )
        reply.refuse(reason)
      })
    }
  }
}

pub fn unavailable() -> Response {
  reply.problem("branch_unavailable", 409)
}

fn unknown() -> Response {
  reply.refuse(sessions.UnknownSession)
}

fn retry() -> Response {
  reply.refuse(sessions.TryAgain)
}

fn rights_refusal(reason: rights.Refusal) -> Response {
  case reason {
    rights.Denied | rights.NotFound | rights.Invalid(_) -> unknown()
    rights.TeamExists
    | rights.RoleChanged
    | rights.LastAdministrator
    | rights.AdministratorExists
    | rights.TryAgain
    | rights.Failed(_) -> person_answers.refused(reason)
  }
}

fn agent_refusal(reason: written_agent.Stop) -> Response {
  case reason {
    written_agent.NotThere -> unavailable()
    written_agent.Unknown -> retry()
  }
}
