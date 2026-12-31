//// What the requests about skills share: how one is read and how it is
//// answered. A skill is named by the path, its owner by the query `scope`. One
//// that the person may not use looks to them as if it did not exist.

import gleam/dynamic/decode.{type Decoder, type Dynamic}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/time/calendar
import gleam/time/timestamp.{type Timestamp}
import hub/read_scope
import hub/reply
import hub/skills.{type Address, type Stop, Address, MergeChanged, Rights, Skill}
import registry
import rights
import skill_hub
import wisp.{type Request, type Response}

/// The first value of this name in the address.
pub fn query(request: Request, name: String) -> Option(String) {
  wisp.get_query(request) |> list.key_find(name) |> option.from_result
}

/// The values of the path start with the name of the skill.
pub fn addressed(
  request: Request,
  values: List(String),
  next: fn(Address, List(String)) -> Response,
) -> Response {
  case values, query(request, "scope") {
    [name, ..rest], Some(scope) ->
      next(Address(scope, name), rest) |> read_scope.of(scope)
    [_, ..], None -> reply.problem("missing_scope", 422)
    [], _ -> wisp.not_found()
  }
}

/// Hands the read body to `next`, or answers that it is not valid.
pub fn body(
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

/// One file of a skill in a request.
pub fn file() -> Decoder(skill_hub.File) {
  use path <- decode.field("path", decode.string)
  use text <- decode.field("text", decode.string)
  decode.success(skill_hub.File(path:, text:))
}

/// One file of a skill in an answer.
pub fn file_json(file: skill_hub.File) -> Json {
  json.object([
    #("path", json.string(file.path)),
    #("text", json.string(file.text)),
  ])
}

/// One finding of the check. Its code is for a program, not a sentence.
pub fn finding_json(finding: skill_hub.Finding) -> Json {
  json.object([
    #("file", json.string(finding.file)),
    #("code", json.string(finding.code)),
    #("detail", json.string(finding.detail)),
  ])
}

pub fn found_json(found: skill_hub.Found) -> Json {
  json.object([
    #("scope", json.string(found.scope)),
    #("name", json.string(found.name)),
    #("description", json.string(found.description)),
    #("version", json.int(found.version)),
    #("sha256", json.string(found.sha256)),
    #("agent", json.bool(found.agent)),
  ])
}

pub fn written_json(
  written: #(registry.Record, registry.Version, Bool),
) -> Json {
  let #(record, version, agent) = written
  json.object([
    #("scope", json.string(record.scope)),
    #("name", json.string(record.name)),
    #("version", json.int(version.number)),
    #("state", json.string(state_name(version.state))),
    #("agent", json.bool(agent)),
  ])
}

pub fn version_json(version: registry.Version) -> Json {
  json.object([
    #("version", json.int(version.number)),
    #("state", json.string(state_name(version.state))),
    #("sha256", json.string(version.sha256)),
    #("author", json.string(version.author)),
    #("changed_by", json.string(version.changed_by)),
    #("changed_at", time_json(version.changed_at)),
  ])
}

pub fn move_json(move: registry.Move) -> Json {
  json.object([
    #("move", json.int(move.number)),
    #("version", json.int(move.version)),
    #("moved_by", json.string(move.moved_by)),
    #("moved_at", time_json(move.moved_at)),
  ])
}

fn time_json(time: Timestamp) -> Json {
  json.string(timestamp.to_rfc3339(time, calendar.utc_offset))
}

fn state_name(state: registry.State) -> String {
  case state {
    registry.Draft -> "draft"
    registry.InReview -> "in_review"
    registry.Published -> "published"
    registry.Rejected -> "rejected"
  }
}

/// The fields, or a refusal about a skill.
pub fn answer(result: Result(List(#(String, Json)), Stop)) -> Response {
  answer_about("unknown_skill", result)
}

/// `unknown` is the word for something that is not there or not for this
/// person.
pub fn answer_about(
  unknown: String,
  result: Result(List(#(String, Json)), Stop),
) -> Response {
  case result {
    Ok(fields) -> reply.ok(fields, 200)
    Error(stop) -> refuse(stop, unknown)
  }
}

/// Whether the change is new or was already written.
pub fn written(result: Result(registry.Outcome, Stop)) -> Response {
  answer(result.map(result, outcome_fields))
}

/// `replayed` is true when the change was already written.
pub fn outcome_fields(outcome: registry.Outcome) -> List(#(String, Json)) {
  [#("replayed", json.bool(outcome == registry.Repeated))]
}

/// Names the part of the request that is wrong.
pub fn invalid(field: String) -> Response {
  reply.ok(
    [#("error", json.string("invalid")), #("field", json.string(field))],
    422,
  )
}

fn refuse(stop: Stop, unknown: String) -> Response {
  case stop {
    MergeChanged -> reply.problem("wrong_state", 409)
    Rights(rights.NotFound) | Rights(rights.Invalid(_)) ->
      reply.problem(unknown, 404)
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
    Skill(skill_hub.AccessChanged) -> reply.problem("access_changed", 409)
    Skill(skill_hub.ProposalIdReused) -> reply.problem("id_reused", 409)
    Skill(skill_hub.AlreadyDecided) -> reply.problem("already_decided", 409)
    Skill(skill_hub.Refused(refusal)) -> refused(refusal, unknown)
  }
}

fn refused(refusal: registry.Refusal, unknown: String) -> Response {
  case refusal {
    registry.NotFound -> reply.problem(unknown, 404)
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
