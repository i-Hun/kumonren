//// The skills in the public API. The steps are in `hub/skills`; here are the
//// bodies and the answers. A skill is named by the path, its owner by the
//// query `scope`. One that the person may not use looks to them as if it did
//// not exist.

import gleam/dynamic/decode.{type Decoder, type Dynamic}
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None}
import gleam/result
import hub/context.{type Context}
import hub/reply
import hub/skills.{type Address, type Stop, Address, Rights, Skill}
import people.{type Person}
import registry
import rights
import skill_hub
import wisp.{type Request, type Response}

/// A skill takes up to a megabyte, and a client may send each letter outside
/// ASCII as an escape of three times its size.
const draft_body_limit = 3_500_000

/// The skills in use that the person may use, and the newest version of every
/// skill that they write.
pub fn index(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  let words = query(request, "words") |> result.unwrap("")
  answer({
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
    use written <- result.map(
      registry.list_newest(
        registry.postgres(context.db),
        scopes: write_in,
        kind: registry.Skill,
      )
      |> skills.in_registry,
    )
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
  use skill, _ <- addressed(request, values)
  answer({
    use use_in <- result.try(skills.scopes(context, person.id, rights.Use))
    use found <- result.map(
      skill_hub.read_skill(
        skill_hub.postgres(context.db),
        scopes: [skill.scope, ..use_in],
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
      #("files", json.array(found.files, file_json)),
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
  use skill, _ <- addressed(request, values)
  answer({
    use Nil <- result.try(skills.may(
      context,
      person.id,
      rights.Write,
      skill.scope,
    ))
    use may_publish <- result.try(
      case skills.may(context, person.id, rights.Publish, skill.scope) {
        Ok(Nil) -> Ok(True)
        Error(Rights(rights.Denied)) -> Ok(False)
        Error(stop) -> Error(stop)
      },
    )
    use history <- result.map(skills.history(context, skill))
    [
      #("versions", json.array(history.versions, version_json)),
      #("in_use", json.nullable(skills.current(history), json.int)),
      #("moves", json.int(skills.moves(history))),
      #("may_publish", json.bool(may_publish)),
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
  use skill, rest <- addressed(request, values)
  use number <- numbered(rest)
  answer({
    use Nil <- result.try(skills.may(
      context,
      person.id,
      rights.Write,
      skill.scope,
    ))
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
      #("files", json.array(found.files, file_json)),
      #("findings", json.array(found.findings, finding_json)),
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
  let request = wisp.set_max_body_size(request, draft_body_limit)
  use skill, rest <- addressed(request, values)
  use number <- numbered(rest)
  let draft = {
    use files <- decode.field("files", decode.list(file()))
    use seen <- decode.optional_field(
      "seen",
      None,
      decode.optional(decode.string),
    )
    decode.success(#(files, seen))
  }
  use #(files, seen) <- body(request, draft)
  written(skills.save(context, person.id, skill, number, files, seen))
}

/// Sends a draft to review, publishes it or rejects it.
pub fn step(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use skill, rest <- addressed(request, values)
  use number <- numbered(rest)
  let taken = {
    use step <- decode.field("step", step_decoder())
    use sha256 <- decode.field("sha256", decode.string)
    decode.success(#(step, sha256))
  }
  use #(step, sha256) <- body(request, taken)
  written(skills.change(context, person.id, skill, number, sha256, step))
}

/// Puts a published version to use. `moves` is the number that the history
/// showed, so of two people who saw the same, the second looks again.
pub fn put_in_use(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use skill, _ <- addressed(request, values)
  let move = {
    use version <- decode.field("version", decode.int)
    use moves <- decode.field("moves", decode.int)
    decode.success(#(version, moves))
  }
  use #(number, moves) <- body(request, move)
  case moves < 0 {
    True -> invalid("moves")
    False ->
      written(skills.put_to_use(context, person.id, skill, number, moves))
  }
}

fn query(request: Request, name: String) -> Result(String, Nil) {
  wisp.get_query(request) |> list.key_find(name)
}

/// The values of the path start with the name of the skill.
fn addressed(
  request: Request,
  values: List(String),
  next: fn(Address, List(String)) -> Response,
) -> Response {
  case values, query(request, "scope") {
    [name, ..rest], Ok(scope) -> next(Address(scope, name), rest)
    [_, ..], Error(Nil) -> reply.problem("missing_scope", 422)
    [], _ -> wisp.not_found()
  }
}

fn numbered(values: List(String), next: fn(Int) -> Response) -> Response {
  case values {
    [value] ->
      case int.parse(value) {
        Ok(number) -> next(number)
        Error(Nil) -> invalid("version")
      }
    _ -> wisp.not_found()
  }
}

fn body(
  request: Request,
  decoder: Decoder(a),
  next: fn(a) -> Response,
) -> Response {
  use data: Dynamic <- wisp.require_json(request)
  case decode.run(data, decoder) {
    Ok(wanted) -> next(wanted)
    Error(_) -> invalid("body")
  }
}

fn file() -> Decoder(skill_hub.File) {
  use path <- decode.field("path", decode.string)
  use text <- decode.field("text", decode.string)
  decode.success(skill_hub.File(path:, text:))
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
  ])
}

fn written_json(newest: #(registry.Record, registry.Version)) -> Json {
  let #(record, version) = newest
  json.object([
    #("scope", json.string(record.scope)),
    #("name", json.string(record.name)),
    #("version", json.int(version.number)),
    #("state", json.string(state_name(version.state))),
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

fn file_json(file: skill_hub.File) -> Json {
  json.object([
    #("path", json.string(file.path)),
    #("text", json.string(file.text)),
  ])
}

fn finding_json(finding: skill_hub.Finding) -> Json {
  json.object([
    #("file", json.string(finding.file)),
    #("code", json.string(finding.code)),
    #("detail", json.string(finding.detail)),
  ])
}

fn answer(result: Result(List(#(String, Json)), Stop)) -> Response {
  case result {
    Ok(fields) -> reply.ok(fields, 200)
    Error(stop) -> refuse(stop)
  }
}

fn written(result: Result(registry.Outcome, Stop)) -> Response {
  answer(
    result.map(result, fn(outcome) {
      [#("replayed", json.bool(outcome == registry.Repeated))]
    }),
  )
}

fn invalid(field: String) -> Response {
  reply.ok(
    [#("error", json.string("invalid")), #("field", json.string(field))],
    422,
  )
}

fn unknown() -> Response {
  reply.problem("unknown_skill", 404)
}

fn refuse(stop: Stop) -> Response {
  case stop {
    Rights(rights.NotFound) | Rights(rights.Invalid(_)) -> unknown()
    Rights(rights.Denied) -> reply.problem("forbidden", 403)
    Rights(rights.TryAgain) -> reply.problem("try_again", 503)
    Rights(rights.Failed(detail:)) -> reply.defect("rights: " <> detail)
    Rights(rights.TeamExists)
    | Rights(rights.RoleChanged)
    | Rights(rights.LastAdministrator)
    | Rights(rights.AdministratorExists) ->
      reply.defect("skills: unexpected refusal of rights")
    Skill(skill_hub.CheckFailed(findings:)) ->
      reply.ok(
        [
          #("error", json.string("check_failed")),
          #("findings", json.array(findings, finding_json)),
        ],
        422,
      )
    Skill(skill_hub.NeverChecked) -> reply.problem("never_checked", 409)
    Skill(skill_hub.Refused(refusal)) -> refused(refusal)
    Skill(skill_hub.AccessChanged)
    | Skill(skill_hub.ProposalIdReused)
    | Skill(skill_hub.AlreadyDecided) ->
      reply.defect("skills: unexpected refusal")
  }
}

fn refused(refusal: registry.Refusal) -> Response {
  case refusal {
    registry.NotFound -> unknown()
    // The registry's word for the stored text is the files of the request.
    registry.Invalid(field: "body") -> invalid("files")
    registry.Invalid(field:) -> invalid(field)
    registry.DraftExists(_) -> reply.problem("draft_exists", 409)
    registry.VersionNotNext(_) -> reply.problem("version_not_next", 409)
    registry.ReviewBusy(_) -> reply.problem("review_busy", 409)
    registry.WrongState(_) -> reply.problem("wrong_state", 409)
    registry.TextChanged -> reply.problem("text_changed", 409)
    registry.LabelMoved -> reply.problem("label_moved", 409)
    registry.TryAgain -> reply.problem("try_again", 503)
    registry.Failed(detail:) -> reply.defect("skills: " <> detail)
  }
}
