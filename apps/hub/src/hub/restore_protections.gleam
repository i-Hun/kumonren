//// A rights file can keep restrictions, not grant new autonomy or bring an
//// agent back. Deployment limits and conversation choices are not imported.

import agent_fence
import autonomy_store
import erasure.{type Tombstone}
import gleam/bool
import gleam/dict.{type Dict}
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/set.{type Set}
import gleam/string
import hub/restore_limits
import people
import person_autonomy.{
  type Aspect, type Mode, type Value, AgentDecides, AskMe, Limited, Unlimited,
}
import pog
import registry
import storage

pub opaque type Marks {
  Marks(
    retired: Dict(#(String, String), Int),
    autonomy: Dict(String, Policy),
    limits: restore_limits.Limits,
  )
}

type Policy {
  Policy(mode: Option(Mode), asks: List(Aspect), tools: Dict(String, Value))
}

pub type Failure {
  Store(storage.Failure)
  Autonomy(autonomy_store.Refusal)
}

pub type InvalidMark {
  InvalidMark
}

pub fn empty() -> Marks {
  Marks(dict.new(), dict.new(), dict.new())
}

pub fn lines(
  db: pog.Connection,
  people: List(people.Listed),
  erased: List(Tombstone),
) -> Result(List(List(String)), storage.Failure) {
  use retired <- result.try(agent_fence.current_retirements(db))
  let erased = erased_people(erased, set.new())
  let persons = present(people, erased)
  use limits <- result.try(restore_limits.lines(db, erased))
  use saved <- result.map(autonomy_store.settings_for_people(db, persons))
  let policies =
    list.map(persons, fn(person) {
      ["person-autonomy", person, write_policy(settings_of(saved, person))]
    })
  let retired =
    list.filter_map(retired, fn(mark) {
      case erased_agent(mark.0, erased) {
        True -> Error(Nil)
        False -> Ok(["retired", mark.0, mark.1, int.to_string(mark.2)])
      }
    })
  list.flatten([retired, policies, limits])
}

fn settings_of(
  settings: Dict(String, person_autonomy.Settings),
  person: String,
) -> person_autonomy.Settings {
  dict.get(settings, person)
  |> result.lazy_unwrap(autonomy_store.default_settings)
}

fn write_policy(settings: person_autonomy.Settings) -> String {
  let asks =
    person_autonomy.aspects
    |> list.filter(fn(aspect) { aspect_value(settings, aspect) == AskMe })
  let tools =
    dict.to_list(settings.tools)
    |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
    |> list.map(fn(entry) {
      let value = case entry.1 {
        AskMe -> "ask"
        AgentDecides -> "agent"
      }
      #(entry.0, json.string(value))
    })
  json.object([
    #("mode", json.string(person_autonomy.mode_word(settings.mode))),
    #(
      "ask",
      json.array(asks, fn(aspect) {
        json.string(person_autonomy.aspect_id(aspect))
      }),
    ),
    #("tools", json.object(tools)),
  ])
  |> json.to_string
}

fn aspect_value(settings: person_autonomy.Settings, aspect: Aspect) -> Value {
  dict.get(settings.changes, aspect)
  |> result.lazy_unwrap(fn() {
    person_autonomy.mode_value(settings.mode, aspect)
  })
}

fn present(people: List(people.Listed), erased: Set(String)) -> List(String) {
  list.map(people, fn(one) { one.person.id })
  |> list.prepend(people.local_user.id)
  |> list.unique
  |> list.filter(fn(person) { !set.contains(erased, person) })
}

fn erased_people(marks: List(Tombstone), found: Set(String)) -> Set(String) {
  list.fold(marks, found, fn(found, mark) {
    case mark.subject {
      erasure.Person(person) -> set.insert(found, person)
      erasure.Conversation(_) -> found
    }
  })
}

fn erased_agent(scope: String, erased: Set(String)) -> Bool {
  case scope {
    "personal/" <> person -> set.contains(erased, person)
    _ -> False
  }
}

/// The outer rights file handles completeness, including whether this section
/// was supplied. Duplicate records in the section are ambiguous.
pub fn read(marks: Marks, fields: List(String)) -> Result(Marks, InvalidMark) {
  case fields {
    ["retired", scope, name, revision] -> {
      let key = #(scope, name)
      use <- bool.guard(dict.has_key(marks.retired, key), Error(InvalidMark))
      use revision <- result.try(
        int.parse(revision) |> result.replace_error(InvalidMark),
      )
      use <- bool.guard(revision <= 0, Error(InvalidMark))
      Ok(Marks(..marks, retired: dict.insert(marks.retired, key, revision)))
    }
    ["person-autonomy", person, text] -> {
      use <- bool.guard(
        dict.has_key(marks.autonomy, person),
        Error(InvalidMark),
      )
      use policy <- result.map(read_policy(text))
      Marks(..marks, autonomy: dict.insert(marks.autonomy, person, policy))
    }
    ["autonomy-limit", ..limit] ->
      restore_limits.read(marks.limits, limit)
      |> result.map(fn(limits) { Marks(..marks, limits:) })
      |> result.replace_error(InvalidMark)
    _ -> Error(InvalidMark)
  }
}

fn read_policy(text: String) -> Result(Policy, InvalidMark) {
  let wanted = {
    use mode <- decode.optional_field(
      "mode",
      None,
      decode.map(decode.string, Some),
    )
    use asks <- decode.field("ask", decode.list(decode.string))
    use tools <- decode.field(
      "tools",
      decode.dict(decode.string, decode.string),
    )
    decode.success(#(mode, asks, tools))
  }
  use #(mode, asks, tools) <- result.try(
    json.parse(text, wanted) |> result.replace_error(InvalidMark),
  )
  // Older files named the effective questions but not the default itself.
  use mode <- result.try(case mode {
    None -> Ok(None)
    // Files from before the three levels.
    Some("normal") -> Ok(Some(Limited))
    Some(word) ->
      person_autonomy.mode(word)
      |> result.map(Some)
      |> result.replace_error(InvalidMark)
  })
  use asks <- result.try(
    list.try_map(asks, person_autonomy.aspect)
    |> result.replace_error(InvalidMark),
  )
  use tools <- result.map(
    list.try_map(dict.to_list(tools), fn(entry) {
      case entry.1 {
        "ask" -> Ok(#(entry.0, AskMe))
        "agent" -> Ok(#(entry.0, AgentDecides))
        _ -> Error(InvalidMark)
      }
    }),
  )
  Policy(mode, asks, dict.from_list(tools))
}

pub fn reconcile(
  tx: pog.Connection,
  marks: Marks,
  people: List(people.Listed),
  erased: List(Tombstone),
  actor: String,
) -> Result(Nil, Failure) {
  use held <- result.try(erasure.all(tx) |> result.map_error(Store))
  let erased = erased_people(erased, erased_people(held, set.new()))
  use Nil <- result.try(
    list.try_each(dict.to_list(marks.retired), fn(mark) {
      let #(#(scope, name), revision) = mark
      use <- bool.guard(erased_agent(scope, erased), Ok(Nil))
      retire(tx, scope, name, revision, actor) |> result.map_error(Store)
    }),
  )
  use Nil <- result.try(
    restore_limits.reconcile(tx, marks.limits, erased)
    |> result.map_error(Store),
  )
  let found =
    list.filter_map(present(people, erased), fn(person) {
      use policy <- result.map(dict.get(marks.autonomy, person))
      #(person, policy)
    })
  use <- bool.guard(found == [], Ok(Nil))
  use settings <- result.try(
    autonomy_store.settings_for_people(tx, list.map(found, fn(row) { row.0 }))
    |> result.map_error(Store),
  )
  list.try_each(found, fn(row) {
    let #(person, policy) = row
    let settings = settings_of(settings, person)
    use <- bool.guard(
      lower_mode(settings, policy) == None
        && changes(settings, policy) == #([], [], []),
      Ok(Nil),
    )
    keep_policy(tx, person, policy)
  })
}

fn retire(
  tx: pog.Connection,
  scope: String,
  name: String,
  revision: Int,
  actor: String,
) -> Result(Nil, storage.Failure) {
  use Nil <- result.try(agent_fence.lock(tx, scope, name))
  use known <- result.try(case agent_fence.known(tx, scope, name) {
    Ok(known) -> Ok(known)
    Error(registry.NotFound) -> Ok(False)
    Error(registry.TryAgain) -> Error(storage.Unavailable)
    Error(registry.Failed(detail)) -> Error(storage.Defect(detail))
    Error(registry.Invalid(_) as reason)
    | Error(registry.DraftExists(_) as reason)
    | Error(registry.ReviewBusy(_) as reason)
    | Error(registry.VersionNotNext(_) as reason)
    | Error(registry.WrongState(_) as reason)
    | Error(registry.TextChanged as reason)
    | Error(registry.LabelMoved as reason) ->
      Error(storage.Defect(string.inspect(reason)))
  })
  use <- bool.guard(!known, Ok(Nil))
  use existing <- result.try(agent_fence.retirements(tx, scope, name))
  let next = case existing {
    [] -> Some(revision)
    [latest, ..] if latest.retired || latest.revision > revision -> None
    [latest, ..] -> Some(int.max(revision, latest.revision + 1))
  }
  case next {
    None -> Ok(Nil)
    Some(revision) ->
      agent_fence.record_retirement(
        tx,
        scope,
        name,
        revision,
        retired: True,
        actor:,
      )
  }
}

fn keep_policy(
  tx: pog.Connection,
  person: String,
  newer: Policy,
) -> Result(Nil, Failure) {
  use Nil <- result.try(
    autonomy_store.lock(tx, person:) |> result.map_error(Store),
  )
  use settings <- result.try(
    autonomy_store.settings(tx, person:) |> result.map_error(Store),
  )
  use settings <- result.try(keep_default(tx, person, settings, newer))
  let #(ask_aspects, remove_tools, ask_tools) = changes(settings, newer)
  use Nil <- result.try(
    list.try_each(ask_aspects, fn(aspect) {
      autonomy_store.set_aspect(
        tx,
        person:,
        level: Unlimited,
        aspect:,
        value: AskMe,
      )
      |> result.map_error(Autonomy)
    }),
  )
  use Nil <- result.try(
    list.try_each(remove_tools, set_tool(tx, person, _, None)),
  )
  list.try_each(ask_tools, set_tool(tx, person, _, Some(AskMe)))
}

/// The mode of the newer file where it asks more than what is stored.
fn lower_mode(
  settings: person_autonomy.Settings,
  newer: Policy,
) -> Option(Mode) {
  use mode <- option.then(newer.mode)
  let more = fn(aspect) {
    person_autonomy.mode_value(mode, aspect) == AskMe
    && person_autonomy.mode_value(settings.mode, aspect) == AgentDecides
  }
  case list.any(person_autonomy.aspects, more) {
    True -> Some(mode)
    False -> None
  }
}

fn keep_default(
  tx: pog.Connection,
  person: String,
  settings: person_autonomy.Settings,
  newer: Policy,
) -> Result(person_autonomy.Settings, Failure) {
  case lower_mode(settings, newer) {
    None -> Ok(settings)
    Some(mode) -> {
      use Nil <- result.map(
        autonomy_store.lower(tx, person:, mode:) |> result.map_error(Autonomy),
      )
      person_autonomy.Settings(..settings, mode:)
    }
  }
}

fn changes(
  settings: person_autonomy.Settings,
  newer: Policy,
) -> #(List(Aspect), List(String), List(String)) {
  let aspects =
    list.filter(newer.asks, fn(aspect) {
      aspect_value(settings, aspect) == AgentDecides
    })
  // An explicit permission must not override inherited questions in the
  // newer file. Removing it lets the merged aspects decide.
  let remove = case newer.asks {
    [] -> []
    _ ->
      dict.fold(settings.tools, [], fn(tools, tool, value) {
        case value == AgentDecides && !dict.has_key(newer.tools, tool) {
          True -> [tool, ..tools]
          False -> tools
        }
      })
  }
  let ask =
    dict.fold(newer.tools, [], fn(tools, tool, value) {
      case value == AskMe && dict.get(settings.tools, tool) != Ok(AskMe) {
        True -> [tool, ..tools]
        False -> tools
      }
    })
  #(aspects, remove, ask)
}

fn set_tool(
  tx: pog.Connection,
  person: String,
  tool: String,
  value: Option(Value),
) -> Result(Nil, Failure) {
  autonomy_store.set_tool(tx, person:, tool:, value:)
  |> result.map_error(Autonomy)
}
