//// Rules of the audit journal. Pure: no database, clock, network or process.

import gleam/bool
import gleam/dict.{type Dict}
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/result
import gleam/string
import gleam/time/timestamp.{type Timestamp}

const code_limit = 128

const code_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.:/"

pub type Fact {
  Number(Int)
  Code(String)
}

/// An audit event that passed every rule. Only `event` can build one.
pub opaque type Event {
  Event(turn_id: String, kind: String, facts: Dict(String, Fact))
}

pub type Recorded {
  Recorded(sequence: Int, event: Event, created_at: Timestamp)
}

pub type Invalid {
  InvalidTurnId
  InvalidKind
  InvalidFactName
  InvalidCode(fact: String)
}

pub fn event(
  turn_id turn_id: String,
  kind kind: String,
  facts facts: Dict(String, Fact),
) -> Result(Event, Invalid) {
  use <- bool.guard(!is_code(turn_id), Error(InvalidTurnId))
  use <- bool.guard(!is_code(kind), Error(InvalidKind))
  // A fact name is checked before its codes, so `describe` never names a bad one.
  use <- bool.guard(
    list.any(dict.keys(facts), fn(name) { !is_code(name) }),
    Error(InvalidFactName),
  )
  use _ <- result.map(list.try_each(dict.to_list(facts), check_fact))
  Event(turn_id:, kind:, facts:)
}

pub fn turn_id(event: Event) -> String {
  event.turn_id
}

pub fn kind(event: Event) -> String {
  event.kind
}

pub fn facts(event: Event) -> Dict(String, Fact) {
  event.facts
}

/// The detail of a refusal. It never contains the refused value.
pub fn describe(invalid: Invalid) -> String {
  case invalid {
    InvalidTurnId -> "turn id is not 1..128 characters from A-Za-z0-9-_.:/"
    InvalidKind -> "kind is not 1..128 characters from A-Za-z0-9-_.:/"
    InvalidFactName ->
      "a fact name is not 1..128 characters from A-Za-z0-9-_.:/"
    InvalidCode(fact) ->
      "the code of fact " <> fact <> " is not an identifier or a code"
  }
}

pub fn facts_to_json(facts: Dict(String, Fact)) -> json.Json {
  json.dict(facts, fn(name) { name }, fn(fact) {
    case fact {
      Number(value) -> json.int(value)
      Code(value) -> json.string(value)
    }
  })
}

pub fn facts_from_json(text: String) -> Result(Dict(String, Fact), Nil) {
  let fact_decoder =
    decode.one_of(decode.map(decode.int, Number), or: [
      decode.map(decode.string, Code),
    ])
  json.parse(from: text, using: decode.dict(decode.string, fact_decoder))
  |> result.replace_error(Nil)
}

/// The stored columns of an event, or the defect of an impossible row.
pub fn recorded(
  turn_id turn_id: String,
  sequence sequence: Int,
  kind kind: String,
  facts facts: String,
  created_at created_at: Timestamp,
) -> Result(Recorded, String) {
  let defect = fn(detail) {
    "audit event " <> int.to_string(sequence) <> ": " <> detail
  }
  use facts <- result.try(
    facts_from_json(facts) |> result.replace_error(defect("facts")),
  )
  use event <- result.map(
    event(turn_id:, kind:, facts:)
    |> result.map_error(fn(invalid) { defect(describe(invalid)) }),
  )
  Recorded(sequence:, event:, created_at:)
}

fn check_fact(fact: #(String, Fact)) -> Result(Nil, Invalid) {
  case fact {
    #(name, Code(code)) ->
      bool.guard(!is_code(code), Error(InvalidCode(name)), fn() { Ok(Nil) })
    #(_, Number(_)) -> Ok(Nil)
  }
}

fn is_code(value: String) -> Bool {
  let characters = string.to_graphemes(value)
  let length = list.length(characters)
  length > 0
  && length <= code_limit
  && list.all(characters, string.contains(code_characters, _))
}
