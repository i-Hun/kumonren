//// What an agent writes to the skills of its person: a new skill, a
//// patch of one and the way back. Only the own scope of the person; the skills
//// of a team keep their review.

import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/skill_version.{type Stores, Stores}
import hub/skills
import pog
import registry
import skill_curator
import skill_hub
import storage

const instructions = "SKILL.md"

pub type Write {
  Create(
    name: String,
    description: String,
    instructions: String,
    files: List(skill_hub.File),
  )
  Patch(name: String, old_text: String, new_text: String, file: String)
  Undo(name: String)
}

/// `Refused` says in words for the model why nothing was written.
pub type Failure {
  Refused(reason: String)
  Unavailable
}

/// The fields of a call that writes; `action` is one of the three.
pub fn decoder(action: String) -> Decoder(Write) {
  let text = fn(field, next) {
    decode.optional_field(field, "", decode.string, next)
  }
  use name <- text("name")
  case action {
    "create" -> {
      use description <- text("description")
      use body <- text("instructions")
      let file = {
        use path <- decode.field("path", decode.string)
        use text <- decode.field("text", decode.string)
        decode.success(skill_hub.File(path:, text:))
      }
      use files <- decode.optional_field("files", [], decode.list(file))
      decode.success(Create(name, description, body, files))
    }
    "patch" -> {
      use old <- text("old_text")
      use new <- text("new_text")
      use file <- decode.optional_field("file", instructions, decode.string)
      decode.success(Patch(name, old, new, file))
    }
    _ -> decode.success(Undo(name))
  }
}

/// The version in use, its production move, and the approved destination for undo.
pub type Base {
  Base(resource: String, version: Int, moves: Int, destination: Option(Int))
}

/// A replay that changes nothing has no new version to record.
pub type Outcome {
  Saved(text: String, before: Option(Int), after: Int)
  Unchanged(text: String)
}

fn stores(context: Context) -> Stores {
  Stores(skills.store(context), registry.postgres(context.database))
}

pub fn base(
  context: Context,
  person: String,
  write: Write,
) -> Result(Base, Failure) {
  let scope = "personal/" <> person
  let record = registry.Record(scope, registry.Skill, write.name)
  storage.snapshot(context.database, fn(db) {
    use resource <- result.try(resource_id(db, record))
    use found <- result.try(
      from_registry(registry.read_history(
        registry.postgres(db),
        scopes: [scope],
        record:,
      )),
    )
    let destination = undo_destination(write, found)
    use observed <- result.try(snapshot(resource, found, destination))
    case write {
      Undo(_) -> restore_point(destination) |> result.replace(observed)
      Create(..) | Patch(..) -> Ok(observed)
    }
  })
  |> result.replace_error(Unavailable)
  |> result.flatten
}

fn undo_destination(
  write: Write,
  history: registry.History,
) -> Option(#(Int, Int)) {
  case write {
    Undo(_) -> skill_version.previous(history)
    Create(..) | Patch(..) -> None
  }
}

fn snapshot(
  resource: String,
  history: registry.History,
  destination: Option(#(Int, Int)),
) -> Result(Base, Failure) {
  use version <- result.map(current(history))
  case destination {
    Some(#(target, moves)) -> Base(resource, version, moves, Some(target))
    None -> Base(resource, version, skills.moves(history), None)
  }
}

fn resource_id(
  db: pog.Connection,
  record: registry.Record,
) -> Result(String, Failure) {
  registry.resource_id(db, scopes: [record.scope], record:)
  |> from_registry
  |> result.map(int.to_string)
}

fn from_registry(found: Result(a, registry.Refusal)) -> Result(a, Failure) {
  written(
    result.map_error(found, fn(refusal) {
      skill_version.Refused(skill_hub.Refused(refusal))
    }),
  )
}

fn restore_point(
  destination: Option(#(Int, Int)),
) -> Result(#(Int, Int), Failure) {
  option.to_result(
    destination,
    Refused("there is no earlier version to go back to"),
  )
}

/// Runs within the caller's transaction and uses its exact version snapshot.
pub fn run(
  context: Context,
  person: String,
  write: Write,
  expected: Option(Base),
) -> Result(Outcome, Failure) {
  let scope = "personal/" <> person
  let stores = stores(context)
  let record = registry.Record(scope, registry.Skill, write.name)
  let read = registry.locked_history(context.database, scopes: [scope], record:)
  use found <- result.try(case write {
    Create(..) if read == Error(registry.NotFound) ->
      Ok(registry.History([], []))
    Create(..) | Patch(..) | Undo(..) -> from_registry(read)
  })
  use archived <- result.try(is_archived(context.database, scope, write.name))
  use <- bool.guard(
    archived,
    Error(Refused("the skill is archived: your person can restore it")),
  )
  let destination = undo_destination(write, found)
  use Nil <- result.try(case expected {
    None -> Ok(Nil)
    Some(base) -> {
      use resource <- result.try(resource_id(context.database, record))
      bool.guard(
        Ok(base) != snapshot(resource, found, destination),
        Error(Refused("edited meanwhile")),
        fn() { Ok(Nil) },
      )
    }
  })
  use agent <- result.try(is_agent(stores, scope, write.name, found))
  let brings_agent = case write {
    Create(_, _, _, files) -> list.any(files, agent_file)
    Patch(..) | Undo(_) -> False
  }
  use <- bool.guard(
    agent || brings_agent,
    Error(Refused("an agent is written only through review")),
  )
  case write {
    Create(name, description, body, files) ->
      create(stores, person, scope, name, description, body, files, found)
    Patch(name, old, new, file) ->
      patch(stores, person, scope, name, old, new, file, found)
    Undo(name) -> undo(stores, person, scope, name, found, destination)
  }
}

fn is_archived(
  database: pog.Connection,
  scope: String,
  name: String,
) -> Result(Bool, Failure) {
  skill_curator.archived(database, [scope])
  |> result.map(list.any(_, fn(one) { one.name == name }))
  |> result.replace_error(Unavailable)
}

fn agent_file(file: skill_hub.File) -> Bool {
  file.path == "AGENT.md"
}

/// Any version counts: a draft of an agent has no label yet.
fn is_agent(
  stores: skill_version.Stores,
  scope: String,
  name: String,
  history: registry.History,
) -> Result(Bool, Failure) {
  list.try_fold(history.versions, False, fn(found, version) {
    use <- bool.guard(found, Ok(True))
    use files <- result.map(
      written(skill_version.files(stores, scope, name, version.number)),
    )
    list.any(files, agent_file)
  })
}

fn create(
  stores: skill_version.Stores,
  person: String,
  scope: String,
  name: String,
  description: String,
  body: String,
  files: List(skill_hub.File),
  history: registry.History,
) -> Result(Outcome, Failure) {
  let skill_md =
    "---\nname: "
    <> name
    <> "\ndescription: "
    <> json.to_string(json.string(description))
    <> "\n---\n"
    <> body
    <> "\n"
  let files = [skill_hub.File(instructions, skill_md), ..files]
  use <- bool.guard(
    string.trim(body) == "",
    Error(Refused("instructions are empty")),
  )
  case skill_hub.findings(name, files) {
    [] -> {
      case skills.current(history) {
        Some(version) -> {
          use stored <- result.try(
            written(skill_version.files(stores, scope, name, version)),
          )
          case same_files(stored, files) {
            True -> Ok(Unchanged(saved(name, version)))
            False -> Error(Refused("a skill of this name exists: patch it"))
          }
        }
        None -> {
          use version <- result.map(
            written(skill_version.write_from(
              stores,
              scope,
              name,
              files,
              history,
              person,
              True,
            )),
          )
          Saved(saved(name, version), None, version)
        }
      }
    }
    findings ->
      Error(
        Refused(
          skill_version.failure_to_string(
            skill_version.Refused(skill_hub.CheckFailed(findings)),
          ),
        ),
      )
  }
}

fn same_files(a: List(skill_hub.File), b: List(skill_hub.File)) -> Bool {
  let sorted = list.sort(_, fn(one: skill_hub.File, other: skill_hub.File) {
    string.compare(one.path, other.path)
  })
  sorted(a) == sorted(b)
}

fn patch(
  stores: skill_version.Stores,
  person: String,
  scope: String,
  name: String,
  old: String,
  new: String,
  file: String,
  history: registry.History,
) -> Result(Outcome, Failure) {
  use base <- result.try(current(history))
  use files <- result.try(
    written(skill_version.files(stores, scope, name, base)),
  )
  use found <- result.try(
    list.find(files, fn(one) { one.path == file })
    |> result.replace_error(Refused("the skill has no file " <> file)),
  )
  use parts <- result.try(case old, string.split(found.text, old) {
    "", _ -> Error(Refused("old_text is empty"))
    _, [first, rest] -> Ok(#(first, rest))
    _, _ -> Error(Refused("old_text must occur exactly once in " <> file))
  })
  let changed = skill_hub.File(file, parts.0 <> new <> parts.1)
  let files =
    list.map(files, fn(one) {
      case one.path == file {
        True -> changed
        False -> one
      }
    })
  use version <- result.try(
    written(skill_version.write_from(
      stores,
      scope,
      name,
      files,
      history,
      person,
      True,
    )),
  )
  Ok(Saved(saved(name, version), Some(base), version))
}

fn undo(
  stores: skill_version.Stores,
  person: String,
  scope: String,
  name: String,
  history: registry.History,
  destination: Option(#(Int, Int)),
) -> Result(Outcome, Failure) {
  use base <- result.try(current(history))
  use #(version, seen) <- result.try(restore_point(destination))
  use Nil <- result.map(
    written(skill_version.move(stores, scope, name, version, seen, person)),
  )
  Saved(
    "Version "
      <> int.to_string(version)
      <> " of "
      <> name
      <> " is in use again.",
    Some(base),
    version,
  )
}

fn current(history: registry.History) -> Result(Int, Failure) {
  skills.current(history)
  |> option.to_result(Refused("the skill is not in use"))
}

fn saved(name: String, version: Int) -> String {
  "Saved version "
  <> int.to_string(version)
  <> " of "
  <> name
  <> ", it is in use. The action undo takes it back."
}

fn written(result: Result(a, skill_version.Failure)) -> Result(a, Failure) {
  result.map_error(result, fn(failure) {
    let is = fn(refusal) {
      failure == skill_version.Refused(skill_hub.Refused(refusal))
    }
    use <- bool.guard(is(registry.TryAgain), Unavailable)
    use <- bool.guard(is(registry.NotFound), Refused("there is no such skill"))
    Refused(skill_version.failure_to_string(failure))
  })
}
