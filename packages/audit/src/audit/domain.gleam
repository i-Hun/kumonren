//// Rules of the audit journal. Pure: no database, clock, network or process.

import gleam/bool
import gleam/dict.{type Dict}
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/time/timestamp.{type Timestamp}

const code_limit = 128

const code_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.:/"

/// What an entry may say. Neither kind has room for a text of a person.
pub type Fact {
  Number(Int)
  Code(String)
}

/// An audit event that passed every rule. Only `event` can build one.
pub opaque type Event {
  Event(turn_id: String, kind: String, facts: Dict(String, Fact))
}

/// An event as it is stored. `sequence` counts from 1 within its turn.
pub type Recorded {
  Recorded(sequence: Int, event: Event, created_at: Timestamp)
}

/// Who did an action.
pub type Actor {
  Person(id: String)
  Engine
  Installation
  Anonymous
}

/// How an action ended, as far as the hub knows.
pub type Outcome {
  Allowed
  Denied
  Done
  Unconfirmed
}

/// An entry of the action log that passed every rule. Only `action` builds one.
pub opaque type Action {
  Action(
    actor: Actor,
    on_behalf_of: Option(String),
    name: String,
    target: String,
    outcome: Outcome,
    facts: Dict(String, Fact),
  )
}

/// Which part of an entry breaks the rule of codes. The value itself is not
/// told.
pub type Invalid {
  InvalidActor
  InvalidOnBehalfOf
  InvalidName
  InvalidTarget
  InvalidTurnId
  InvalidKind
  InvalidFactName
  InvalidCode(fact: String)
}

/// Why a stored row is no entry of the journal or of the action log.
pub type RowProblem {
  UnknownActor(text: String)
  UnknownOutcome(text: String)
  FactsNotRead(error: json.DecodeError)
  /// The columns break a rule that every new entry has to pass.
  RefusedRow(Invalid)
}

/// An impossible row, named by its number.
pub type RowDefect {
  ActionDefect(id: Int, problem: RowProblem)
  EventDefect(sequence: Int, problem: RowProblem)
}

/// Gives the first part that is not valid.
pub fn event(
  turn_id turn_id: String,
  kind kind: String,
  facts facts: Dict(String, Fact),
) -> Result(Event, Invalid) {
  use <- bool.guard(!is_code(turn_id), Error(InvalidTurnId))
  use <- bool.guard(!is_code(kind), Error(InvalidKind))
  use _ <- result.map(check_facts(facts))
  Event(turn_id:, kind:, facts:)
}

/// Ids, names and targets are codes like `Code`, so no text fits in an entry.
pub fn action(
  actor actor: Actor,
  on_behalf_of on_behalf_of: Option(String),
  name name: String,
  target target: String,
  outcome outcome: Outcome,
  facts facts: Dict(String, Fact),
) -> Result(Action, Invalid) {
  let actor_is_code = case actor {
    Person(id) -> is_code(id)
    Engine | Installation | Anonymous -> True
  }
  use <- bool.guard(!actor_is_code, Error(InvalidActor))
  use <- bool.guard(
    option.map(on_behalf_of, is_code) == Some(False),
    Error(InvalidOnBehalfOf),
  )
  use <- bool.guard(!is_code(name), Error(InvalidName))
  use <- bool.guard(!is_code(target), Error(InvalidTarget))
  use _ <- result.map(check_facts(facts))
  Action(actor:, on_behalf_of:, name:, target:, outcome:, facts:)
}

/// The stored form of an actor.
pub fn actor_to_text(actor: Actor) -> String {
  case actor {
    Person(id) -> "person/" <> id
    Engine -> "engine"
    Installation -> "installation"
    Anonymous -> "anonymous"
  }
}

fn actor_from_text(text: String) -> Result(Actor, RowProblem) {
  case text {
    "person/" <> id -> Ok(Person(id))
    "engine" -> Ok(Engine)
    "installation" -> Ok(Installation)
    "anonymous" -> Ok(Anonymous)
    _ -> Error(UnknownActor(text))
  }
}

/// The word in the database.
pub fn outcome_to_text(outcome: Outcome) -> String {
  case outcome {
    Allowed -> "allowed"
    Denied -> "denied"
    Done -> "done"
    Unconfirmed -> "unconfirmed"
  }
}

fn outcome_from_text(text: String) -> Result(Outcome, RowProblem) {
  case text {
    "allowed" -> Ok(Allowed)
    "denied" -> Ok(Denied)
    "done" -> Ok(Done)
    "unconfirmed" -> Ok(Unconfirmed)
    _ -> Error(UnknownOutcome(text))
  }
}

/// Who did it.
pub fn actor(action: Action) -> Actor {
  action.actor
}

/// The person for whom it was done, if any.
pub fn on_behalf_of(action: Action) -> Option(String) {
  action.on_behalf_of
}

/// What was done, such as `role.changed`.
pub fn name(action: Action) -> String {
  action.name
}

/// What it was done to.
pub fn target(action: Action) -> String {
  action.target
}

/// How it ended.
pub fn outcome(action: Action) -> Outcome {
  action.outcome
}

/// What else is known about the action.
pub fn action_facts(action: Action) -> Dict(String, Fact) {
  action.facts
}

/// The stored columns of an entry, or the defect of an impossible row. An empty
/// `on_behalf_of` is nobody.
pub fn recorded_action(
  id id: Int,
  actor actor: String,
  on_behalf_of on_behalf_of: String,
  name name: String,
  target target: String,
  outcome outcome: String,
  facts facts: String,
) -> Result(Action, RowDefect) {
  let defect = fn(problem) { ActionDefect(id:, problem:) }
  use actor <- result.try(actor_from_text(actor) |> result.map_error(defect))
  use outcome <- result.try(
    outcome_from_text(outcome) |> result.map_error(defect),
  )
  use facts <- result.try(facts_from_json(facts) |> result.map_error(defect))
  let on_behalf_of = case on_behalf_of {
    "" -> None
    person -> Some(person)
  }
  action(actor:, on_behalf_of:, name:, target:, outcome:, facts:)
  |> result.map_error(fn(invalid) { defect(RefusedRow(invalid)) })
}

// A fact name is checked before its codes, so `describe` never names a bad one.
fn check_facts(facts: Dict(String, Fact)) -> Result(Nil, Invalid) {
  use <- bool.guard(
    list.any(dict.keys(facts), fn(name) { !is_code(name) }),
    Error(InvalidFactName),
  )
  list.try_each(dict.to_list(facts), check_fact)
}

/// The turn that the event belongs to.
pub fn turn_id(event: Event) -> String {
  event.turn_id
}

/// What happened.
pub fn kind(event: Event) -> String {
  event.kind
}

/// What else is known about the event.
pub fn facts(event: Event) -> Dict(String, Fact) {
  event.facts
}

/// The detail of a refusal. It never contains the refused value.
pub fn describe(invalid: Invalid) -> String {
  case invalid {
    InvalidActor -> "actor id is not 1..128 characters from A-Za-z0-9-_.:/"
    InvalidOnBehalfOf ->
      "on_behalf_of is not 1..128 characters from A-Za-z0-9-_.:/"
    InvalidName -> "name is not 1..128 characters from A-Za-z0-9-_.:/"
    InvalidTarget -> "target is not 1..128 characters from A-Za-z0-9-_.:/"
    InvalidTurnId -> "turn id is not 1..128 characters from A-Za-z0-9-_.:/"
    InvalidKind -> "kind is not 1..128 characters from A-Za-z0-9-_.:/"
    InvalidFactName ->
      "a fact name is not 1..128 characters from A-Za-z0-9-_.:/"
    InvalidCode(fact) ->
      "the code of fact " <> fact <> " is not an identifier or a code"
  }
}

/// The detail of a defect. It never contains the stored value.
pub fn row_defect_to_string(defect: RowDefect) -> String {
  case defect {
    ActionDefect(id:, problem:) ->
      "audit action "
      <> int.to_string(id)
      <> ": "
      <> row_problem_to_string(problem)
    EventDefect(sequence:, problem:) ->
      "audit event "
      <> int.to_string(sequence)
      <> ": "
      <> row_problem_to_string(problem)
  }
}

fn row_problem_to_string(problem: RowProblem) -> String {
  case problem {
    UnknownActor(_) -> "actor"
    UnknownOutcome(_) -> "outcome"
    FactsNotRead(_) -> "facts"
    RefusedRow(invalid) -> describe(invalid)
  }
}

/// An object with one field for each fact.
pub fn facts_to_json(facts: Dict(String, Fact)) -> json.Json {
  json.dict(facts, fn(name) { name }, fn(fact) {
    case fact {
      Number(value) -> json.int(value)
      Code(value) -> json.string(value)
    }
  })
}

/// Reads what `facts_to_json` wrote. It does not check the codes.
pub fn facts_from_json(text: String) -> Result(Dict(String, Fact), RowProblem) {
  let fact_decoder =
    decode.one_of(decode.map(decode.int, Number), or: [
      decode.map(decode.string, Code),
    ])
  json.parse(from: text, using: decode.dict(decode.string, fact_decoder))
  |> result.map_error(FactsNotRead)
}

/// The stored columns of an event, or the defect of an impossible row.
pub fn recorded(
  turn_id turn_id: String,
  sequence sequence: Int,
  kind kind: String,
  facts facts: String,
  created_at created_at: Timestamp,
) -> Result(Recorded, RowDefect) {
  let defect = fn(problem) { EventDefect(sequence:, problem:) }
  use facts <- result.try(facts_from_json(facts) |> result.map_error(defect))
  use event <- result.map(
    event(turn_id:, kind:, facts:)
    |> result.map_error(fn(invalid) { defect(RefusedRow(invalid)) }),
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

/// Whether the value can be an id, a name, a target or a code of an entry.
pub fn is_code(value: String) -> Bool {
  let characters = string.to_graphemes(value)
  let length = list.length(characters)
  length > 0
  && length <= code_limit
  && list.all(characters, string.contains(code_characters, _))
}
