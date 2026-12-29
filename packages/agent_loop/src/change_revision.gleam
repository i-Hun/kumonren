//// The durable change protocol. Only the turn that withdrew evidence may
//// complete that observation. Superseding an unfinished one assumes movement.

import change_github.{type Pin, type Problem, Mismatch}
import gleam/bit_array
import gleam/crypto
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub type Check {
  Check(workflow: Int, run: Int, outcome: String)
}

pub type Feedback {
  Feedback(review: Int, author: Int, state: String)
}

pub type Evidence {
  Evidence(checks: List(Check), feedback: List(Feedback))
}

pub type Revision {
  Revision(
    number: Int,
    head: String,
    generation: Int,
    past: List(String),
    interrupted: Bool,
    retired: List(Int),
    active: Option(List(Int)),
  )
}

type Snapshot {
  Reading(rev: Revision, turn: String)
  Observed(rev: Revision, evidence: Evidence)
}

pub fn first(number: Int, pin: Pin) -> Revision {
  Revision(number, pin.head, 1, [], False, [], None)
}

pub fn advance(rev: Revision, head: String) -> Revision {
  Revision(
    rev.number,
    head,
    rev.generation + 1,
    list.unique([rev.head, ..rev.past]),
    rev.interrupted,
    list.append(rev.retired, option.unwrap(rev.active, [])),
    None,
  )
}

/// An abandoned read may have seen runs for any future head. Keep this
/// uncertainty across moves: later listings need not include all old IDs.
pub fn baseline(rev: Revision) -> Bool {
  rev.active == None && { rev.interrupted || list.contains(rev.past, rev.head) }
}

pub fn finish(
  rev: Revision,
  excluded: List(Int),
  evidence: Evidence,
) -> Revision {
  let runs =
    list.filter_map(evidence.checks, fn(check) {
      case check.run > 0 {
        True -> Ok(check.run)
        False -> Error(Nil)
      }
    })
  Revision(
    ..rev,
    retired: list.unique(list.append(rev.retired, excluded)),
    active: Some(list.unique(list.append(option.unwrap(rev.active, []), runs))),
  )
}

pub fn check() -> decode.Decoder(Check) {
  use workflow <- decode.field("workflow", decode.int)
  use run <- decode.field("run", decode.int)
  use outcome <- decode.field("outcome", decode.string)
  decode.success(Check(workflow, run, outcome))
}

fn feedback() -> decode.Decoder(Feedback) {
  use review <- decode.field("review", decode.int)
  use author <- decode.field("author", decode.int)
  use state <- decode.field("state", decode.string)
  decode.success(Feedback(review, author, state))
}

fn snapshot() -> decode.Decoder(Snapshot) {
  use number <- decode.field("number", decode.int)
  use head <- decode.field("head", decode.string)
  use generation <- decode.field("generation", decode.int)
  use past <- decode.optional_field("past", [], decode.list(decode.string))
  use interrupted <- decode.optional_field("interrupted", False, decode.bool)
  use retired <- decode.optional_field("retired", [], decode.list(decode.int))
  use active <- decode.optional_field(
    "active",
    None,
    decode.optional(decode.list(decode.int)),
  )
  let rev =
    Revision(number, head, generation, past, interrupted, retired, active)
  use key <- decode.optional_field(
    "revision",
    None,
    decode.optional(decode.string),
  )
  case key {
    None -> {
      use turn <- decode.optional_field("observer", "", decode.string)
      decode.success(Reading(rev, turn))
    }
    Some(_) -> {
      use checks <- decode.field("checks", decode.list(check()))
      use reviews <- decode.field("feedback", decode.list(feedback()))
      let evidence = Evidence(checks, reviews)
      // Existing records predate the run journal. Retain their check IDs too.
      decode.success(Observed(finish(rev, [], evidence), evidence))
    }
  }
}

fn valid(pin: Pin, rev: Revision) -> Bool {
  rev.number > 0
  && { pin.pull == 0 || rev.number == pin.pull }
  && rev.generation > 0
  && change_github.sha(rev.head)
  && rev.head != pin.start
  && { rev.generation != 1 || rev.head == pin.head }
}

pub fn withdraw(pin: Pin, state: String) -> Result(Revision, Problem) {
  use before <- result.try(change_github.parse(state, snapshot()))
  let rev = case before {
    Observed(rev, _) -> rev
    Reading(rev, _) -> advance(Revision(..rev, interrupted: True), rev.head)
  }
  case valid(pin, before.rev) {
    True -> Ok(rev)
    False -> Error(Mismatch)
  }
}

/// Continue only a withdrawal by this turn. A takeover goes through `withdraw`.
pub fn reading(
  pin: Pin,
  state: String,
  turn: String,
) -> Result(Revision, Problem) {
  case change_github.parse(state, snapshot()) {
    Ok(Reading(rev, observer)) if observer == turn ->
      case valid(pin, rev) {
        True -> Ok(rev)
        False -> Error(Mismatch)
      }
    Ok(Reading(..)) | Ok(Observed(..)) -> Error(Mismatch)
    Error(problem) -> Error(problem)
  }
}

/// A completed observation, for a consumer that must bind a decision to it.
pub type Seen {
  Seen(number: Int, head: String, key: String, turn: String, evidence: Evidence)
}

/// Nothing while a read is unfinished or before the first one.
pub fn seen(state: String) -> Option(Seen) {
  let decoder = {
    use number <- decode.field("number", decode.int)
    use head <- decode.field("head", decode.string)
    use key <- decode.field("revision", decode.string)
    use turn <- decode.field("observer", decode.string)
    use checks <- decode.field("checks", decode.list(check()))
    use reviews <- decode.field("feedback", decode.list(feedback()))
    decode.success(Seen(number, head, key, turn, Evidence(checks, reviews)))
  }
  json.parse(state, decoder) |> option.from_result
}

pub fn checks_json(checks: List(Check)) -> json.Json {
  json.array(checks, fn(check) {
    json.object([
      #("workflow", json.int(check.workflow)),
      #("run", json.int(check.run)),
      #("outcome", json.string(check.outcome)),
    ])
  })
}

fn fields(evidence: Evidence) -> List(#(String, json.Json)) {
  let reviews =
    json.array(evidence.feedback, fn(review) {
      json.object([
        #("review", json.int(review.review)),
        #("author", json.int(review.author)),
        #("state", json.string(review.state)),
      ])
    })
  [#("checks", checks_json(evidence.checks)), #("feedback", reviews)]
}

pub fn encode(
  task: String,
  operation: String,
  pin: Pin,
  rev: Revision,
  turn: String,
  evidence: Option(Evidence),
) -> String {
  let identity = [
    #("task", json.string(task)),
    #("repository_id", json.int(pin.id)),
    #("pull", json.string(change_github.link(pin, rev.number))),
    #("number", json.int(rev.number)),
    #("head", json.string(rev.head)),
    #("generation", json.int(rev.generation)),
  ]
  let history = [
    #("past", json.array(rev.past, json.string)),
    #("interrupted", json.bool(rev.interrupted)),
    #("retired", json.array(rev.retired, json.int)),
    #("active", json.nullable(rev.active, json.array(_, json.int))),
  ]
  let data = case evidence {
    None -> [#("observer", json.string(turn))]
    Some(evidence) -> {
      let key = json.object(identity) |> json.to_string
      let revision =
        crypto.hash(crypto.Sha256, <<operation:utf8, 0, key:utf8>>)
        |> bit_array.base16_encode
        |> string.lowercase
      [
        #("revision", json.string(revision)),
        #("observer", json.string(turn)),
        ..fields(evidence)
      ]
    }
  }
  json.object(list.flatten([identity, history, data])) |> json.to_string
}
