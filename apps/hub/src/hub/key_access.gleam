//// What a program with a key of a person may do (ADR-0065): ask the one agent of
//// its key, in conversations that belong to the key. For its owner such a
//// conversation is one of their own, under a longer name, and the owner alone
//// answers what the agent asks there.

import api_keys.{type Key}
import audit
import gleam/bool
import gleam/dict
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/access
import hub/api_caller.{type Caller, Browser, Program, TokenHolder}
import hub/claimed_meter
import hub/context.{type Context}
import hub/conversation_api.{type Agent, type Operation, type Reach}
import hub/key_session
import hub/record
import hub/reply
import hub/written_agent
import people.{type Person}
import pog
import sessions
import storage
import usage
import wisp.{type Request, type Response}

/// Serves an operation of a conversation, for a program with the full name of
/// the conversation as its first value.
pub fn converse(
  request: Request,
  context: Context,
  caller: Caller,
  agent: Agent,
  reach: Reach,
  serve: Operation,
  values: List(String),
) -> Response {
  let serve = serve(request, context, api_caller.person(caller), agent, _)
  case caller {
    TokenHolder | Browser(..) -> serve(values)
    Program(person:, key:) -> {
      // The agent of another team, or none of a team, does not exist for it.
      use <- bool.lazy_guard(agent != agent_of(key) && key.id == "", fn() {
        reply.refuse(sessions.UnknownSession)
      })
      case reach, values {
        conversation_api.InPlace, [name, ..rest] ->
          serve([api_keys.conversation(key, name), ..rest])
        conversation_api.Opening, [name, ..rest] -> {
          let name = api_keys.conversation(key, name)
          use <- may_start(context, person)
          use session_id, _ <- conversation_api.opened(
            context,
            person,
            agent,
            name,
          )
          use <- belongs(context, person, key, session_id)
          use <- has_money(context, session_id)
          serve([name, ..rest])
        }
        conversation_api.PersonOnly, _
        | conversation_api.InPlace, []
        | conversation_api.Opening, []
        ->
          api_caller.key_denied(context, "api", "not_for_keys")
          |> api_caller.answer
      }
    }
  }
}

fn agent_of(key: Key) -> Agent {
  case key.team {
    None -> conversation_api.Personal
    Some(team) -> conversation_api.Team(team)
  }
}

/// Nobody is there, so the provider of a company has to confirm the owner
/// before their agent begins (ADR-0022).
fn may_start(
  context: Context,
  person: Person,
  next: fn() -> Response,
) -> Response {
  case context.may_start(person.id) {
    Ok(people.MayStart) -> next()
    Ok(people.AskAgain) | Ok(people.NoAnswer(_)) ->
      reply.problem("try_again", 503)
    Error(refusal) ->
      case refusal {
        people.PersonDisabled | people.NotSignedIn ->
          api_caller.key_denied(context, "api", "person_not_active")
        people.TryAgain(_)
        | people.AttemptRefused
        | people.ProviderRefused(_)
        | people.UnknownPerson
        | people.LocalUser
        | people.Failed(_) -> api_caller.refused(refusal, context, "api")
      }
      |> api_caller.answer
  }
}

/// Before the first turn: the key pays for it, and the agent of the key answers
/// in it. The entry in the action log says which program asked.
fn belongs(
  context: Context,
  person: Person,
  key: Key,
  session_id: String,
  next: fn() -> Response,
) -> Response {
  use choose <- written_agent.choose(context, session_id, key.agent)
  let written = {
    use tx <- storage.transaction(context.db, on_failure: not_stored)
    use Nil <- result.try(chosen(tx, choose))
    use Nil <- result.try(
      api_keys.keep_session(tx, session_id:, key_id: key.id)
      |> result.map_error(fn(trouble) {
        api_caller.answer(api_caller.key_trouble(trouble))
      }),
    )
    audit.record_action(tx, asked(person, key, session_id))
    |> result.map_error(not_stored)
  }
  case written {
    Ok(Nil) -> next()
    Error(refused) -> refused
  }
}

fn chosen(
  tx: pog.Connection,
  choose: Option(fn(pog.Connection) -> Result(Nil, sessions.Refusal)),
) -> Result(Nil, Response) {
  case choose {
    None -> Ok(Nil)
    Some(choose) -> choose(tx) |> result.map_error(reply.refuse)
  }
}

fn asked(person: Person, key: Key, session_id: String) -> audit.Action {
  audit.Action(
    ..record.action(
      audit.Person(person.id),
      None,
      "key.asked",
      record.session_target(person.id, session_id),
      audit.Allowed,
    ),
    facts: dict.from_list([#("key_id", audit.Code(key.id))]),
  )
}

/// Told at once, because nobody would see the turn fail. Each model request
/// checks the limits again.
fn has_money(
  context: Context,
  session_id: String,
  next: fn() -> Response,
) -> Response {
  case claimed_meter.payers(context.db, session_id) {
    Error(_) -> reply.problem("try_again", 503)
    Ok(payers) ->
      case
        usage.exhausted(
          context.db,
          account: context.account,
          period: context.period,
          shares: payers,
        )
      {
        Ok(False) -> next()
        Ok(True) -> reply.problem("limit_reached", 409)
        Error(failure) -> not_stored(failure)
      }
  }
}

fn not_stored(failure: storage.Failure) -> Response {
  case failure {
    storage.Unavailable -> reply.problem("try_again", 503)
    storage.Constraint(name:) -> reply.defect("key access: " <> name)
    storage.Defect(detail:) -> reply.defect("key access: " <> detail)
  }
}

/// Whether the turn is in reach of the caller: any for a person, whose right to
/// it is checked elsewhere, and for a program those in conversations of its key.
/// An `Error` says that nobody knows now.
pub fn reaches_turn(
  context: Context,
  caller: Caller,
  turn_id: String,
) -> Result(Bool, Nil) {
  case caller {
    TokenHolder | Browser(..) -> Ok(True)
    Program(key:, ..) ->
      case access.session_of_turn(context, turn_id) {
        Ok(None) -> Ok(False)
        Ok(Some(session_id)) ->
          api_keys.payer(context.db, session_id:)
          |> result.map(fn(payer) {
            option.map(payer, fn(payer) { payer.key_id }) == Some(key.id)
            || key.id != ""
          })
          |> result.map_error(key_session.log)
        Error(Nil) -> Error(Nil)
      }
  }
}
