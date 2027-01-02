//// Proposed changes to skills, in the public API. The one who proposes chooses
//// the id, so a repeat proposes nothing twice.

import gleam/dynamic/decode.{type Decoder}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/time/calendar
import gleam/time/timestamp
import hub/agent_retirement
import hub/context.{type Context}
import hub/read_scope
import hub/reply
import hub/skill_replies
import hub/skills.{Address}
import hub/skills_api
import people.{type Person}
import registry
import skill_hub
import wisp.{type Request, type Response}

const unknown = "unknown_proposal"

/// Those to the skills that the person writes and those that their scopes
/// sent, the oldest first, without their files.
pub fn index(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  skill_replies.answer({
    use found <- result.try(skills.proposals(context, person.id))
    use names <- result.map(names(context, found))
    let each = fn(proposal) { json.object(fields(proposal)) }
    [#("proposals", json.array(found, each)), #("people", names)]
  })
}

/// What to call those who proposed and who decided.
fn names(
  context: Context,
  proposals: List(skill_hub.Proposal),
) -> Result(Json, skills.Stop) {
  let ids =
    list.flat_map(proposals, fn(proposal) {
      let by = option.map(proposal.decided, fn(decided) { decided.by })
      [proposal.proposed_by, option.unwrap(by, "")]
    })
  agent_retirement.names(context, ids)
  |> result.replace_error(skills.Skill(skill_hub.Refused(registry.TryAgain)))
}

/// One proposal with its files.
pub fn read(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use id <- named(values)
  let found = {
    use #(proposal, files) <- result.try(skills.proposal(context, person.id, id))
    use names <- result.map(names(context, [proposal]))
    #(proposal, files, names)
  }
  case found {
    Error(stop) -> skill_replies.answer_about(unknown, Error(stop))
    Ok(#(proposal, files, names)) ->
      list.append(fields(proposal), [
        #("files", json.array(files, skill_replies.file_json)),
        #("people", names),
      ])
      |> reply.ok(200)
      |> read_scope.of(proposal.scope)
  }
}

/// The files are checked first. A text that is no skill reaches nobody.
pub fn propose(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  let request = wisp.set_max_body_size(request, skills_api.text_body_limit)
  use id <- named(values)
  let wanted = {
    use scope <- decode.field("scope", decode.string)
    use name <- decode.field("name", decode.string)
    use from <- decode.field("from", decode.string)
    use base <- decode.field("base", decode.int)
    use files <- decode.field("files", decode.list(skill_replies.file()))
    use note <- decode.field("note", decode.string)
    decode.success(#(Address(scope, name), from, base, files, note))
  }
  use #(skill, from, base, files, note) <- skill_replies.body(request, wanted)
  skills.propose(context, person.id, skill, from, id, base, files, note)
  |> skill_replies.written
}

/// For whoever may publish the skill. A decision is final.
pub fn decide(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use id <- named(values)
  use decision <- skill_replies.body(request, decision_decoder())
  let decided =
    skills.decide(context, person.id, id, decision)
    |> result.map(skill_replies.outcome_fields)
  skill_replies.answer_about(unknown, decided)
}

fn named(values: List(String), next: fn(String) -> Response) -> Response {
  case values {
    [id] -> next(id)
    _ -> wisp.not_found()
  }
}

/// `take` with the number of the draft that the files become, or `decline`
/// with the answer why not.
fn decision_decoder() -> Decoder(skill_hub.Decision) {
  use word <- decode.field("decision", decode.string)
  case word {
    "take" -> {
      use version <- decode.field("version", decode.int)
      decode.success(skill_hub.Take(version:))
    }
    "decline" -> {
      use answer <- decode.field("answer", decode.string)
      decode.success(skill_hub.Decline(answer:))
    }
    _ -> decode.failure(skill_hub.Decline(""), "decision")
  }
}

fn fields(proposal: skill_hub.Proposal) -> List(#(String, Json)) {
  let #(state, version, answer, by) = case proposal.decided {
    None -> #("waiting", None, None, None)
    Some(decided) ->
      case decided.result {
        Ok(version) -> #("taken", Some(version), None, Some(decided.by))
        Error(declined) -> #(
          "declined",
          None,
          Some(declined.answer),
          Some(decided.by),
        )
      }
  }
  [
    #("id", json.string(proposal.id)),
    #("scope", json.string(proposal.scope)),
    #("name", json.string(proposal.name)),
    #("from", json.string(proposal.from)),
    #("base", json.int(proposal.base)),
    #("sha256", json.string(proposal.sha256)),
    #("note", json.string(proposal.note)),
    #("proposed_by", json.string(proposal.proposed_by)),
    #(
      "proposed_at",
      json.string(timestamp.to_rfc3339(
        proposal.proposed_at,
        calendar.utc_offset,
      )),
    ),
    #("state", json.string(state)),
    #("version", json.nullable(version, json.int)),
    #("answer", json.nullable(answer, json.string)),
    #("decided_by", json.nullable(by, json.string)),
  ]
}
