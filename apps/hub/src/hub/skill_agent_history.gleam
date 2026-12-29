//// The changes that an agent made to its owner's personal skill. The action
//// log holds only ids, versions and the provenance flag, not conversation text.

import audit
import gleam/bool
import gleam/dict.{type Dict}
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/set
import gleam/time/calendar
import gleam/time/timestamp.{type Timestamp}
import hub/access
import hub/context.{type Context}
import hub/record as action_record
import hub/skills.{type Address, type Stop}
import pog
import registry
import skill_curator
import skill_hub
import storage
import turn_sessions

const action_name = "skill.agent_changed"

pub type Snapshot {
  Snapshot(
    history: registry.History,
    resource: String,
    archive_revision: Int,
    changes: Json,
  )
}

type Change {
  Change(
    before: Option(Int),
    after: Int,
    session_target: String,
    turn_id: String,
    outside: Bool,
    changed_at: Timestamp,
  )
}

/// Must be in the same transaction as the version and label change.
pub fn record(
  tx: pog.Connection,
  person: String,
  name: String,
  conversation: String,
  turn_id: String,
  before: Option(Int),
  after: Int,
  outside: Bool,
) -> Result(Nil, storage.Failure) {
  let skill = skills.Address(personal(person), name)
  use resource <- result.try(
    identity(tx, skill)
    |> result.map_error(fn(refusal) {
      case refusal {
        registry.TryAgain -> storage.Unavailable
        registry.Invalid(_)
        | registry.NotFound
        | registry.VersionNotNext(_)
        | registry.DraftExists(_)
        | registry.ReviewBusy(_)
        | registry.WrongState(_)
        | registry.TextChanged
        | registry.LabelMoved
        | registry.Failed(_) ->
          storage.Defect("cannot identify the saved skill")
      }
    }),
  )
  let facts =
    dict.from_list([
      #("before", audit.Number(option.unwrap(before, 0))),
      #("after", audit.Number(after)),
      #(
        "conversation",
        audit.Code(action_record.session_target(person, conversation)),
      ),
      #("turn_id", audit.Code(turn_id)),
      #(
        "outside",
        audit.Number(case outside {
          True -> 1
          False -> 0
        }),
      ),
    ])
  audit.record_action(
    tx,
    audit.Action(
      actor: audit.Engine,
      on_behalf_of: Some(person),
      name: action_name,
      target: target(int.to_string(resource)),
      outcome: audit.Done,
      facts:,
    ),
  )
}

/// Already authorized to read the skill. Only its personal owner sees agent
/// provenance, newest first. An erased conversation does not erase the change.
pub fn read(
  context: Context,
  person: String,
  skill: Address,
) -> Result(Snapshot, Stop) {
  // A name may be reused after erasure. Read history, its identity and the
  // archive revision from one snapshot, not separate pool statements.
  let found =
    storage.snapshot(context.database, fn(db) {
      use history <- result.try(
        registry.read_history(
          registry.postgres(db),
          scopes: [skill.scope],
          record: record_of(skill),
        )
        |> result.map_error(in_registry),
      )
      use resource <- result.try(
        identity(db, skill) |> result.map_error(in_registry),
      )
      use state <- result.try(
        skill_curator.archive_state(db, skill.scope, skill.name)
        |> result.map_error(failed),
      )
      let resource = int.to_string(resource)
      use changes <- result.map(case skill.scope == personal(person) {
        True -> changes(db, person, resource)
        False -> Ok([])
      })
      #(history, resource, state, changes)
    })
    |> result.map_error(failed)
    |> result.flatten
  use #(history, resource, #(revision, archived), changes) <- result.try(found)
  use <- bool.guard(
    changes == [],
    Ok(Snapshot(history, resource, revision, json.preprocessed_array([]))),
  )
  let turns = list.map(changes, fn(change) { change.turn_id }) |> list.unique
  // Erasure deletes the originating turn. A later conversation under the same
  // name cannot bring back this link, even if it reuses the session ID.
  use sessions <- result.try(
    turn_sessions.read(context.database, turns) |> result.map_error(failed),
  )
  let local = access.is_local(person)
  use names <- result.try(live_names(context, person, sessions, local))
  let archivable = case archived {
    True -> None
    False -> creation_version(history)
  }
  Ok(Snapshot(
    history,
    resource,
    revision,
    json.array(changes, fields(person, sessions, names, local, archivable, _)),
  ))
}

/// Only the first production move can be undone by archiving. A later draft,
/// release or even a move away and back is another decision to keep.
pub fn creation_version(history: registry.History) -> Option(Int) {
  use version <- option.then(skills.current(history))
  bool.guard(
    skills.moves(history) != 1
      || list.any(history.versions, fn(later) { later.number > version }),
    None,
    fn() { Some(version) },
  )
}

pub fn was_created(
  tx: pog.Connection,
  person: String,
  skill: Address,
  version: Int,
  expected_resource: String,
) -> Result(Bool, Stop) {
  use resource <- result.try(
    identity(tx, skill) |> result.map_error(in_registry),
  )
  use <- bool.guard(int.to_string(resource) != expected_resource, Ok(False))
  use changes <- result.map(changes(tx, person, expected_resource))
  list.any(changes, is_creation(_, version))
}

fn is_creation(change: Change, version: Int) -> Bool {
  change.before == None && change.after == version
}

fn changes(
  db: pog.Connection,
  person: String,
  resource: String,
) -> Result(List(Change), Stop) {
  let found = {
    use entries <- result.try(audit.exact_actions(
      db,
      name: action_name,
      target: target(resource),
      actor: audit.Engine,
      on_behalf_of: Some(person),
      outcome: audit.Done,
    ))
    list.try_map(entries, fn(entry) {
      decode(entry.action.facts, entry.created_at)
    })
  }
  found |> result.map_error(failed)
}

fn personal(person: String) -> String {
  "personal/" <> person
}

pub fn target(resource: String) -> String {
  "skill/resource-" <> resource
}

fn record_of(skill: Address) -> registry.Record {
  registry.Record(skill.scope, registry.Skill, skill.name)
}

fn identity(
  db: pog.Connection,
  skill: Address,
) -> Result(Int, registry.Refusal) {
  registry.resource_id(db, scopes: [skill.scope], record: record_of(skill))
}

fn in_registry(refusal: registry.Refusal) -> Stop {
  skills.Skill(skill_hub.Refused(refusal))
}

fn decode(
  facts: Dict(String, audit.Fact),
  changed_at: Timestamp,
) -> Result(Change, storage.Failure) {
  use before <- result.try(number(facts, "before"))
  use after <- result.try(number(facts, "after"))
  use session_target <- result.try(code(facts, "conversation"))
  use turn_id <- result.try(code(facts, "turn_id"))
  use outside <- result.map(number(facts, "outside"))
  let before = case before {
    0 -> None
    version -> Some(version)
  }
  Change(
    before:,
    after:,
    session_target:,
    turn_id:,
    outside: outside == 1,
    changed_at:,
  )
}

fn number(
  facts: Dict(String, audit.Fact),
  key: String,
) -> Result(Int, storage.Failure) {
  case dict.get(facts, key) {
    Ok(audit.Number(number)) -> Ok(number)
    Ok(audit.Code(_)) | Error(Nil) -> Error(bad_fact(key))
  }
}

fn code(
  facts: Dict(String, audit.Fact),
  key: String,
) -> Result(String, storage.Failure) {
  case dict.get(facts, key) {
    Ok(audit.Code(code)) -> Ok(code)
    Ok(audit.Number(_)) | Error(Nil) -> Error(bad_fact(key))
  }
}

fn bad_fact(key: String) -> storage.Failure {
  storage.Defect("invalid agent skill history fact: " <> key)
}

fn live_names(
  context: Context,
  person: String,
  sessions: Dict(String, String),
  local: Bool,
) -> Result(Dict(String, String), Stop) {
  use <- bool.guard(dict.is_empty(sessions), Ok(dict.new()))
  let live = dict.values(sessions) |> set.from_list
  case local {
    True -> {
      use names, id <- list.try_fold(set.to_list(live), dict.new())
      use right <- result.map(
        context.conversations.right(id) |> result.map_error(skills.Rights),
      )
      case right.person == person && right.team == None {
        True -> dict.insert(names, id, id)
        False -> names
      }
    }
    False -> {
      use owned <- result.map(
        context.conversations.of_person(person) |> result.map_error(failed),
      )
      list.fold(owned, dict.new(), fn(names, owned) {
        // Only personal routes can be constructed from a name alone.
        case owned {
          #(id, name, None) ->
            case set.contains(live, id) {
              True -> dict.insert(names, id, name)
              False -> names
            }
          #(_, _, Some(_)) -> names
        }
      })
    }
  }
}

fn fields(
  person: String,
  sessions: Dict(String, String),
  names: Dict(String, String),
  local: Bool,
  archivable: Option(Int),
  change: Change,
) -> Json {
  let route = {
    use id <- option.then(
      dict.get(sessions, change.turn_id) |> option.from_result,
    )
    use <- bool.guard(
      action_record.session_target(person, id) != change.session_target,
      None,
    )
    use name <- option.map(dict.get(names, id) |> option.from_result)
    #(id, name)
  }
  let conversation = case local {
    // The local user supplies their session name. It is not an opaque ID.
    True -> None
    False -> option.map(route, fn(address) { address.0 })
  }
  json.object([
    #("before", json.nullable(change.before, json.int)),
    #("after", json.int(change.after)),
    #("conversation", json.nullable(conversation, json.string)),
    #(
      "conversation_name",
      json.nullable(option.map(route, fn(address) { address.1 }), json.string),
    ),
    #("outside", json.bool(change.outside)),
    #(
      "can_archive",
      json.bool(change.before == None && archivable == Some(change.after)),
    ),
    #(
      "changed_at",
      json.string(timestamp.to_rfc3339(change.changed_at, calendar.utc_offset)),
    ),
  ])
}

fn failed(failure: storage.Failure) -> Stop {
  let refusal = case failure {
    storage.Unavailable -> registry.TryAgain
    storage.Constraint(name:) ->
      registry.Failed("skill action history constraint: " <> name)
    storage.Defect(detail:) -> registry.Failed(detail)
  }
  skills.Skill(skill_hub.Refused(refusal))
}
