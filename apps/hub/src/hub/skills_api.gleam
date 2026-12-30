//// The skills in the public API: versions, review and the version in use.

import agent_fence
import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/agent_access
import hub/agent_retirement
import hub/context.{type Context}
import hub/skill_agent_history
import hub/skill_import_api
import hub/skill_replies
import hub/skills.{Skill}
import hub/team_scope
import hub/working_scope
import people.{type Person}
import registry
import rights
import skill_hub
import skill_kinds
import wisp.{type Request, type Response}

/// A skill takes up to a megabyte, and a client may send each letter outside
/// ASCII as an escape of three times its size.
pub const text_body_limit = 3_500_000

/// The skills in use and the newest versions the person writes. With `team`,
/// only skills and agents belonging to that team.
pub fn index(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  let words = skill_replies.query(request, "words") |> option.unwrap("")
  case skill_replies.query(request, "team") {
    None -> inventory(context, person, words, None)
    Some(team) -> {
      use scope <- team_scope.require(context, person, team)
      inventory(context, person, words, Some(scope))
    }
  }
}

fn inventory(
  context: Context,
  person: Person,
  words: String,
  team: Option(String),
) -> Response {
  skill_replies.answer({
    use found <- result.try(in_use(context, person, words, team))
    use write_in <- result.try(skills.scopes(context, person.id, rights.Write))
    let write_in = case team {
      Some(scope) -> list.filter(write_in, fn(writable) { writable == scope })
      None -> write_in
    }
    use newest <- result.try(
      registry.list_newest(
        registry.postgres(context.database),
        scopes: write_in,
        kind: registry.Skill,
      )
      |> skills.in_registry,
    )
    use written <- result.map(list.try_map(newest, with_kind(context, _)))
    [
      #("in_use", json.array(found, skill_replies.found_json)),
      #("written", json.array(written, skill_replies.written_json)),
    ]
  })
}

fn in_use(
  context: Context,
  person: Person,
  words: String,
  team: Option(String),
) -> Result(List(skill_hub.Found), skills.Stop) {
  let store = skills.store(context)
  let label = working_scope.in_use
  case team {
    Some(scope) ->
      skill_hub.find_skills(
        skill_hub.owned_skill_list(store),
        scopes: [scope],
        label:,
        words:,
      )
      |> result.map_error(Skill)
    None -> {
      use scopes <- result.try(skills.scopes(context, person.id, rights.Use))
      use found <- result.map(
        skill_hub.find_skills(store, scopes:, label:, words:)
        |> result.map_error(Skill),
      )
      list.filter(found, fn(card) {
        !card.agent || working_scope.vouched(card.scope, person.id, None)
      })
    }
  }
}

/// The version in use, for whoever puts the skill to use. It may be shared with
/// a scope of the person.
pub fn read(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use skill, _ <- skill_replies.addressed(request, values)
  skill_replies.answer({
    use use_in <- result.try(skills.scopes(context, person.id, rights.Use))
    use found <- result.try(
      skill_hub.read_skill(
        skills.store(context),
        scopes: use_in,
        scope: skill.scope,
        name: skill.name,
        label: working_scope.in_use,
      )
      |> result.map_error(Skill),
    )
    use found <- result.map(case found.agent {
      False -> Ok(found)
      True -> {
        use blocked <- result.try(
          agent_fence.blocked(context.database, skill.scope, skill.name)
          |> result.replace_error(Skill(skill_hub.Refused(registry.TryAgain))),
        )
        case blocked, list.contains(use_in, skill.scope) {
          True, _ -> {
            use Nil <- result.map(skills.may(
              context,
              person.id,
              rights.Write,
              skill.scope,
            ))
            found
          }
          False, True -> Ok(found)
          False, False -> agent_access.read(context, person.id, None, skill)
        }
      }
    })
    [
      #("name", json.string(found.name)),
      #("description", json.string(found.description)),
      #("version", json.int(found.version)),
      #("sha256", json.string(found.sha256)),
      #("files", json.array(found.files, skill_replies.file_json)),
    ]
  })
}

/// Every version with who wrote and released it, which one is in use, every
/// change of that and of retirement, for whoever writes the skill.
pub fn history(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use skill, _ <- skill_replies.addressed(request, values)
  skill_replies.answer({
    use Nil <- result.try(skills.may(
      context,
      person.id,
      rights.Write,
      skill.scope,
    ))
    use may <- result.try(skills.scopes(context, person.id, rights.Publish))
    use skill_agent_history.Snapshot(history, resource, revision, changes) <- result.try(
      skill_agent_history.read(context, person.id, skill),
    )
    let away = Skill(skill_hub.Refused(registry.TryAgain))
    use decisions <- result.try(
      agent_fence.retirements(context.database, skill.scope, skill.name)
      |> result.replace_error(away),
    )
    let released =
      list.filter(history.moves, fn(move) { move.label == working_scope.in_use })
    let actors =
      list.flatten([
        list.flat_map(history.versions, fn(v) { [v.author, v.changed_by] }),
        list.map(released, fn(move) { move.moved_by }),
        list.map(decisions, fn(decision) { decision.actor }),
      ])
    use names <- result.try(
      agent_retirement.names(context, actors) |> result.replace_error(away),
    )
    Ok([
      #("versions", json.array(history.versions, skill_replies.version_json)),
      #("in_use", json.nullable(skills.current(history), json.int)),
      #("moves", json.int(skills.moves(history))),
      #("archive_revision", json.int(revision)),
      #("resource_id", json.string(resource)),
      #("may_publish", json.bool(list.contains(may, skill.scope))),
      #("releases", json.array(released, skill_replies.move_json)),
      #("people", names),
      #("agent_changes", changes),
      ..agent_retirement.history_json(decisions)
    ])
  })
}

/// The files of one version in any state and what the check says about them.
pub fn version(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use skill, rest <- skill_replies.addressed(request, values)
  use number <- numbered(rest)
  skill_replies.answer({
    use Nil <- result.try(skills.may(
      context,
      person.id,
      rights.Write,
      skill.scope,
    ))
    use origin <- result.try(
      skill_hub.origin(
        skill_hub.postgres(context.database),
        scope: skill.scope,
        name: skill.name,
        version: number,
      )
      |> result.map_error(Skill),
    )
    use found <- result.map(
      skill_hub.inspect(
        skills.store(context),
        scopes: [skill.scope],
        scope: skill.scope,
        name: skill.name,
        version: number,
      )
      |> result.map_error(Skill),
    )
    [
      #("version", json.int(number)),
      #("sha256", json.string(found.sha256)),
      #("files", json.array(found.files, skill_replies.file_json)),
      #("findings", json.array(found.findings, skill_replies.finding_json)),
      #("imported_from", skill_import_api.origin_json(origin)),
    ]
  })
}

/// Starts a version or changes the draft. `seen` is the digest of the draft
/// that the person changed, and left out for a new version.
pub fn save(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  let request = wisp.set_max_body_size(request, text_body_limit)
  use skill, rest <- skill_replies.addressed(request, values)
  use number <- numbered(rest)
  let draft = {
    use files <- decode.field("files", decode.list(skill_replies.file()))
    use seen <- decode.optional_field(
      "seen",
      None,
      decode.optional(decode.string),
    )
    decode.success(#(files, seen))
  }
  use #(files, seen) <- skill_replies.body(request, draft)
  skill_replies.written(skills.save(
    context,
    person.id,
    skill,
    number,
    files,
    seen,
  ))
}

/// Sends a draft to review, publishes it or rejects it.
pub fn step(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use skill, rest <- skill_replies.addressed(request, values)
  use number <- numbered(rest)
  let taken = {
    use step <- decode.field("step", step_decoder())
    use sha256 <- decode.field("sha256", decode.string)
    decode.success(#(step, sha256))
  }
  use #(step, sha256) <- skill_replies.body(request, taken)
  skill_replies.written(skills.change(
    context,
    person.id,
    skill,
    number,
    sha256,
    step,
  ))
}

/// Puts a published version to use from a known history snapshot.
pub fn put_in_use(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use skill, _ <- skill_replies.addressed(request, values)
  let move = {
    use version <- decode.field("version", decode.int)
    use moves <- decode.field("moves", decode.int)
    use resource <- decode.optional_field(
      "resource_id",
      None,
      decode.optional(decode.string),
    )
    decode.success(#(version, moves, resource))
  }
  use #(number, moves, resource) <- skill_replies.body(request, move)
  use <- bool.guard(moves < 0, skill_replies.invalid("moves"))
  skill_replies.written(skills.put_to_use(
    context,
    person.id,
    skill,
    number,
    moves,
    resource,
  ))
}

fn step_decoder() -> Decoder(registry.Step) {
  use word <- decode.then(decode.string)
  case word {
    "submit" -> decode.success(registry.Submit)
    "publish" -> decode.success(registry.Publish)
    "reject" -> decode.success(registry.Reject)
    _ -> decode.failure(registry.Submit, "step")
  }
}

fn with_kind(
  context: Context,
  newest: #(registry.Record, registry.Version),
) -> Result(#(registry.Record, registry.Version, Bool), skills.Stop) {
  let #(record, version) = newest
  skill_hub.inspect(
    skill_hub.postgres(context.database),
    scopes: [record.scope],
    scope: record.scope,
    name: record.name,
    version: version.number,
  )
  |> result.map(fn(found) {
    #(record, version, skill_kinds.is_agent(found.files))
  })
  |> result.map_error(Skill)
}

fn numbered(values: List(String), next: fn(Int) -> Response) -> Response {
  case values {
    [value] ->
      case int.parse(value) {
        Ok(number) -> next(number)
        Error(Nil) -> skill_replies.invalid("version")
      }
    _ -> wisp.not_found()
  }
}
