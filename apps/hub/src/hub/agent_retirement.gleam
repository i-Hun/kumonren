//// Whoever publishes a written agent retires it from new turns or brings it
//// back. Versions, the version in use, shares and a quarantine stay
//// as they are, and a turn that has a version finishes it.

import agent_fence.{type Retirement, Retirement}
import audit
import gleam/bool
import gleam/dict
import gleam/dynamic/decode
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None}
import gleam/result
import gleam/string
import gleam/time/calendar
import gleam/time/timestamp
import hub/context.{type Context}
import hub/reply
import hub/skill_replies
import hub/skills.{type Address, Address}
import hub/team_roles
import people.{type Person}
import pog
import registry
import rights
import storage
import wisp.{type Request, type Response}

type Failure {
  Skill(skills.Stop)
  UnknownAgent
  /// Somebody else decided since the person looked.
  Changed
  Failed(storage.Failure)
}

/// `revision` is that of the latest decision in the history, 0 without one.
pub fn put(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use agent, _ <- skill_replies.addressed(request, values)
  let wanted = {
    use retired <- decode.field("retired", decode.bool)
    use revision <- decode.field("revision", decode.int)
    decode.success(#(retired, revision))
  }
  use #(retired, revision) <- skill_replies.body(request, wanted)
  use <- bool.guard(revision < 0, skill_replies.invalid("revision"))
  case decide(context, person.id, agent, retired, revision) {
    Ok(replayed) -> reply.ok([#("replayed", json.bool(replayed))], 200)
    Error(Skill(stop)) -> skill_replies.answer(Error(stop))
    Error(UnknownAgent) -> reply.problem("unknown_agent", 404)
    Error(Changed) -> reply.problem("retirement_changed", 409)
    Error(Failed(storage.Unavailable)) -> reply.problem("try_again", 503)
    Error(Failed(storage.Constraint(detail)))
    | Error(Failed(storage.Defect(detail))) ->
      reply.defect("agent retirement: " <> detail)
  }
}

/// `Ok(True)` when the same person sends the same decision again.
fn decide(
  context: Context,
  person: String,
  agent: Address,
  retired: Bool,
  revision: Int,
) -> Result(Bool, Failure) {
  use Nil <- result.try(
    skills.may(context, person, rights.Publish, agent.scope)
    |> result.map_error(Skill),
  )
  let Address(scope:, name:) = agent
  use transaction <- storage.transaction(context.database, Failed)
  // The lock of a quarantine: a consultation and a split hold it too.
  use _ <- result.try(
    agent_fence.lock(transaction, scope, name) |> result.map_error(Failed),
  )
  use Nil <- result.try(known(transaction, agent))
  use decisions <- result.try(
    agent_fence.retirements(transaction, scope, name)
    |> result.map_error(Failed),
  )
  let #(last, now, by) = case decisions {
    [] -> #(0, False, "")
    [Retirement(revision:, retired:, actor:, ..), ..] -> #(
      revision,
      retired,
      actor,
    )
  }
  use <- bool.guard(
    last == revision + 1 && now == retired && by == person,
    Ok(True),
  )
  use <- bool.guard(last != revision || now == retired, Error(Changed))
  use _ <- result.try(
    agent_fence.record_retirement(
      transaction,
      scope,
      name,
      last + 1,
      retired:,
      actor: person,
    )
    |> result.map_error(Failed),
  )
  record(transaction, agent, person, retired, last + 1)
  |> result.replace(False)
}

fn known(database: pog.Connection, agent: Address) -> Result(Nil, Failure) {
  case agent_fence.known(database, agent.scope, agent.name) {
    Ok(True) -> Ok(Nil)
    Ok(False) | Error(registry.NotFound) | Error(registry.Invalid(_)) ->
      Error(UnknownAgent)
    Error(registry.TryAgain) -> Error(Failed(storage.Unavailable))
    Error(registry.Failed(detail)) -> Error(Failed(storage.Defect(detail)))
    Error(registry.DraftExists(_) as other)
    | Error(registry.ReviewBusy(_) as other)
    | Error(registry.VersionNotNext(_) as other)
    | Error(registry.WrongState(_) as other)
    | Error(registry.TextChanged as other)
    | Error(registry.LabelMoved as other) ->
      Error(Failed(storage.Defect(string.inspect(other))))
  }
}

fn record(
  transaction: pog.Connection,
  agent: Address,
  person: String,
  retired: Bool,
  revision: Int,
) -> Result(Nil, Failure) {
  let action = case retired {
    True -> "agent.retire"
    False -> "agent.restore"
  }
  let facts =
    dict.from_list([
      #("name", audit.Code(agent.name)),
      #("revision", audit.Number(revision)),
    ])
  audit.record_action(
    transaction,
    audit.Action(
      audit.Person(person),
      None,
      action,
      agent.scope,
      audit.Done,
      facts,
    ),
  )
  |> result.map_error(Failed)
}

/// What the history of a record shows: whether it is retired, and who decided
/// it when, the newest first.
pub fn history_json(decisions: List(Retirement)) -> List(#(String, Json)) {
  let retired = case decisions {
    [] -> False
    [latest, ..] -> latest.retired
  }
  [
    #("retired", json.bool(retired)),
    #(
      "retirements",
      json.array(decisions, fn(decision) {
        json.object([
          #("revision", json.int(decision.revision)),
          #("retired", json.bool(decision.retired)),
          #("actor", json.string(decision.actor)),
          #(
            "changed_at",
            json.string(timestamp.to_rfc3339(
              decision.changed_at,
              calendar.utc_offset,
            )),
          ),
        ])
      }),
    ),
  ]
}

/// The names of those in `ids`, for a history that says who did what.
pub fn names(
  context: Context,
  ids: List(String),
) -> Result(Json, people.Refusal) {
  use everybody <- result.map(people.everybody(context.people))
  let known =
    list.filter(everybody, fn(one) { list.contains(ids, one.person.id) })
  json.array(known, fn(one) {
    json.object([
      #("id", json.string(one.person.id)),
      #("name", json.string(team_roles.label(one.person))),
    ])
  })
}
