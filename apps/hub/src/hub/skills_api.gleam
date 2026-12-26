//// The skills in the public API: versions, review and the version in use. The
//// steps are in `hub/skills`, what every skill request shares in
//// `hub/skill_replies`.

import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None}
import gleam/result
import hub/context.{type Context}
import hub/skill_import_api
import hub/skill_replies
import hub/skills.{Skill}
import people.{type Person}
import registry
import rights
import skill_hub
import skill_kinds
import wisp.{type Request, type Response}

/// A skill takes up to a megabyte, and a client may send each letter outside
/// ASCII as an escape of three times its size.
pub const text_body_limit = 3_500_000

/// The skills in use that the person may use, and the newest version of every
/// skill that they write.
pub fn index(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  let words = skill_replies.query(request, "words") |> option.unwrap("")
  skill_replies.answer({
    use use_in <- result.try(skills.scopes(context, person.id, rights.Use))
    use write_in <- result.try(skills.scopes(context, person.id, rights.Write))
    use found <- result.try(
      skill_hub.find_skills(
        skill_hub.postgres(context.db),
        scopes: use_in,
        label: skills.in_use,
        words:,
      )
      |> result.map_error(Skill),
    )
    use newest <- result.try(
      registry.list_newest(
        registry.postgres(context.db),
        scopes: write_in,
        kind: registry.Skill,
      )
      |> skills.in_registry,
    )
    use written <- result.map(list.try_map(newest, with_kind(context, _)))
    [
      #("in_use", json.array(found, found_json)),
      #("written", json.array(written, written_json)),
    ]
  })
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
    use found <- result.map(
      skill_hub.read_skill(
        skill_hub.postgres(context.db),
        scopes: use_in,
        scope: skill.scope,
        name: skill.name,
        label: skills.in_use,
      )
      |> result.map_error(Skill),
    )
    [
      #("name", json.string(found.name)),
      #("description", json.string(found.description)),
      #("version", json.int(found.version)),
      #("sha256", json.string(found.sha256)),
      #("files", json.array(found.files, skill_replies.file_json)),
    ]
  })
}

/// Every version and which one is in use, for whoever writes the skill.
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
    use publish_in <- result.try(skills.scopes(
      context,
      person.id,
      rights.Publish,
    ))
    use history <- result.map(skills.history(context, skill))
    [
      #("versions", json.array(history.versions, version_json)),
      #("in_use", json.nullable(skills.current(history), json.int)),
      #("moves", json.int(skills.moves(history))),
      #("may_publish", json.bool(list.contains(publish_in, skill.scope))),
    ]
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
        skill_hub.postgres(context.db),
        scope: skill.scope,
        name: skill.name,
        version: number,
      )
      |> result.map_error(Skill),
    )
    use found <- result.map(
      skill_hub.inspect(
        skill_hub.postgres(context.db),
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

/// Puts a published version to use. `moves` is the number that the history
/// showed, so of two people who saw the same, the second looks again.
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
    decode.success(#(version, moves))
  }
  use #(number, moves) <- skill_replies.body(request, move)
  case moves < 0 {
    True -> skill_replies.invalid("moves")
    False ->
      skill_replies.written(skills.put_to_use(
        context,
        person.id,
        skill,
        number,
        moves,
      ))
  }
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

fn found_json(found: skill_hub.Found) -> Json {
  json.object([
    #("scope", json.string(found.scope)),
    #("name", json.string(found.name)),
    #("description", json.string(found.description)),
    #("version", json.int(found.version)),
    #("sha256", json.string(found.sha256)),
    #("agent", json.bool(found.agent)),
  ])
}

/// A draft is checked by nobody yet, so only its files say what it is meant as.
fn with_kind(
  context: Context,
  newest: #(registry.Record, registry.Version),
) -> Result(#(registry.Record, registry.Version, Bool), skills.Stop) {
  let #(record, version) = newest
  skill_hub.inspect(
    skill_hub.postgres(context.db),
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

fn written_json(written: #(registry.Record, registry.Version, Bool)) -> Json {
  let #(record, version, agent) = written
  json.object([
    #("scope", json.string(record.scope)),
    #("name", json.string(record.name)),
    #("version", json.int(version.number)),
    #("state", json.string(state_name(version.state))),
    #("agent", json.bool(agent)),
  ])
}

fn version_json(version: registry.Version) -> Json {
  json.object([
    #("version", json.int(version.number)),
    #("state", json.string(state_name(version.state))),
    #("sha256", json.string(version.sha256)),
  ])
}

fn state_name(state: registry.State) -> String {
  case state {
    registry.Draft -> "draft"
    registry.InReview -> "in_review"
    registry.Published -> "published"
    registry.Rejected -> "rejected"
  }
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
