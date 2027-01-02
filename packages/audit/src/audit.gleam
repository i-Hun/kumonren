//// Public entry of the audit module. Slices use the types in `audit/domain`.

import audit/action_delivery
import audit/domain
import audit/export_turn/postgres as export_turn
import audit/find_positions/postgres as find_positions
import audit/follow_turn/handler as follow_handler
import audit/list_actions/postgres as list_actions
import audit/read_turn/postgres as read_turn
import audit/record_action/postgres as record_action_postgres
import audit/record_event/postgres as record_event
import audit/search_actions/postgres as search_actions
import gleam/dict.{type Dict}
import gleam/list
import gleam/option.{type Option}
import gleam/result
import gleam/time/timestamp.{type Timestamp}
import pog
import storage

pub type Fact {
  /// A count, a size or an amount in microdollars.
  Number(Int)
  /// An identifier, a digest or a code. Never the text of a report, a request
  /// or an answer.
  Code(String)
}

/// One step of a turn. The names in `facts` follow the rule of `Code`.
pub type Event {
  Event(turn_id: String, kind: String, facts: Dict(String, Fact))
}

/// An event as it is stored. `sequence` counts from 1 within its turn.
pub type Recorded {
  Recorded(sequence: Int, event: Event, created_at: Timestamp)
}

/// The events of a turn as a reader follows them. Built by `postgres`.
pub opaque type Journal {
  Journal(pog.Connection)
}

/// Who did an action. `Person` holds the id that sign-in gave them.
pub type Actor {
  Person(id: String)
  Engine
  Installation
  Anonymous
}

/// How the action ended, as far as the hub knows.
pub type Outcome {
  Allowed
  Denied
  Done
  /// Sent out, and nobody answered.
  Unconfirmed
}

/// One entry of the action log. `on_behalf_of` is a person id. Ids, `name`,
/// `target` and codes follow the rule of `Code`: no text of a person fits.
pub type Action {
  Action(
    actor: Actor,
    on_behalf_of: Option(String),
    name: String,
    target: String,
    outcome: Outcome,
    facts: Dict(String, Fact),
  )
}

/// An entry as it is stored. `id` counts over the whole log.
pub type RecordedAction {
  RecordedAction(id: Int, action: Action, created_at: Timestamp)
}

/// Which entries of the action log a reader wants. `None` filters nothing.
pub type Filter {
  Filter(
    /// Who did it, or for whom it was done.
    person: Option(String),
    name: Option(String),
    /// From this moment on, and before `until`.
    from: Option(Timestamp),
    until: Option(Timestamp),
    /// Only one team: its scope, which is a target or a fact `board` or `team`
    /// of its entries, its other targets, and the sessions of its turns.
    team: Option(#(String, List(String), List(String))),
  )
}

/// Events of a turn after a number.
pub type Page {
  Page(events: List(Recorded), next: Next)
}

/// What a reader does after a page.
pub type Next {
  /// More events are already stored.
  ReadOn(after: Int)
  /// The page reaches the last stored event, and the turn still runs.
  Wait(after: Int)
  /// The page reaches the final event. Nothing follows it.
  Ended
}

pub type Position =
  find_positions.Position

pub const position = find_positions.Position

/// Why the requested event or page could not be read.
pub type Refusal {
  UnknownTurn
  /// No event of this turn has this number.
  UnknownSequence
  TryAgain
  Failed(detail: String)
}

/// Only for reading. The writing functions take the connection themselves.
pub fn postgres(database: pog.Connection) -> Journal {
  Journal(database)
}

/// Called by the postgres adapter of another module inside ITS transaction, so
/// the event and the change it describes are stored or rolled back together.
/// The counter row of the turn stays locked until that transaction ends.
/// After the final event it answers `Constraint("turn_has_ended")`, and the
/// caller must roll back.
pub fn record(
  transaction: pog.Connection,
  event: Event,
) -> Result(Nil, storage.Failure) {
  use checked <- result.try(check_event(event))
  record_event.append(transaction, checked)
}

/// The event that ends the turn: the journal is closed under it for good.
/// Any later `record` answers `Constraint("turn_has_ended")`. Rules of `record`.
pub fn record_final(
  transaction: pog.Connection,
  event: Event,
) -> Result(Nil, storage.Failure) {
  use checked <- result.try(check_event(event))
  record_event.append_final(transaction, checked)
}

/// Money of an admitted request: its price may become known after the final
/// event, and losing it would falsify the budget. Before that event it is a step
/// of the journal, rules of `record`; after it, one of the late series.
pub fn record_late(
  transaction: pog.Connection,
  event: Event,
) -> Result(Nil, storage.Failure) {
  use checked <- result.try(check_event(event))
  record_event.append_late(transaction, checked)
}

/// Adds one entry to the append-only action log. Give the transaction of the
/// change that it describes, so both are stored or neither; a pool works for no
/// change. A refused entry is a `Defect` that does not repeat the refused value.
pub fn record_action(
  database: pog.Connection,
  action: Action,
) -> Result(Nil, storage.Failure) {
  case
    domain.action(
      actor: actor_to_domain(action.actor),
      on_behalf_of: action.on_behalf_of,
      name: action.name,
      target: action.target,
      outcome: outcome_to_domain(action.outcome),
      facts: facts_to_domain(action.facts),
    )
  {
    Ok(action) -> record_action_postgres.insert(database, action)
    Error(invalid) ->
      Error(storage.Defect("audit action refused: " <> domain.describe(invalid)))
  }
}

/// Entries with an id above `after`, in id order, at most `limit`. Not a follow:
/// writers at once may commit out of order, so a lower id can appear later.
pub fn actions(
  database: pog.Connection,
  after after: Int,
  limit limit: Int,
) -> Result(List(RecordedAction), storage.Failure) {
  list_actions.list(database, after, limit)
  |> result.map(list.map(_, recorded_to_public))
}

/// Exact matches, newest first; `None` matches entries made on nobody's behalf.
/// Uses the caller's connection without waiting for other action log writers.
pub fn exact_actions(
  database: pog.Connection,
  name name: String,
  target target: String,
  actor actor: Actor,
  on_behalf_of person: Option(String),
  outcome outcome: Outcome,
) -> Result(List(RecordedAction), storage.Failure) {
  let actor = actor_to_domain(actor)
  let outcome = outcome_to_domain(outcome)
  list_actions.exact(database, name, target, actor, person, outcome)
  |> result.map(list.map(_, recorded_to_public))
}

fn recorded_to_public(recorded: search_actions.Stored) -> RecordedAction {
  let #(id, action, created_at) = recorded
  RecordedAction(id:, action: domain_action_to_public(action), created_at:)
}

/// At most `limit` newest entries below `below`, with a cursor for older ones.
/// The first page takes a transaction to start at a settled id so that later
/// pages miss none and repeat none while others write.
pub fn latest_actions(
  database: pog.Connection,
  filter: Filter,
  below below: Option(Int),
  limit limit: Int,
) -> Result(#(List(RecordedAction), Option(Int)), storage.Failure) {
  let Filter(person:, name:, from:, until:, team:) = filter
  let query = search_actions.Query(person:, name:, from:, until:, team:)
  let stored = search_actions.latest(database, query, below:, limit:)
  use #(found, older) <- result.map(stored)
  #(list.map(found, recorded_to_public), older)
}

/// The oldest unsent entries, leased for a minute. Without `actions_sent` they return.
pub fn take_unsent_actions(
  database: pog.Connection,
  limit limit: Int,
) -> Result(List(RecordedAction), storage.Failure) {
  action_delivery.unsent(database, limit)
  |> result.map(list.map(_, recorded_to_public))
}

/// The destination took every entry up to this id.
pub const actions_sent = search_actions.move

/// Whether a text can be an id or a name of an entry.
pub const is_code = domain.is_code

fn actor_to_domain(actor: Actor) -> domain.Actor {
  case actor {
    Person(id) -> domain.Person(id)
    Engine -> domain.Engine
    Installation -> domain.Installation
    Anonymous -> domain.Anonymous
  }
}

fn outcome_to_domain(outcome: Outcome) -> domain.Outcome {
  case outcome {
    Allowed -> domain.Allowed
    Denied -> domain.Denied
    Done -> domain.Done
    Unconfirmed -> domain.Unconfirmed
  }
}

pub fn domain_action_to_public(action: domain.Action) -> Action {
  Action(
    actor: case domain.actor(action) {
      domain.Person(id) -> Person(id)
      domain.Engine -> Engine
      domain.Installation -> Installation
      domain.Anonymous -> Anonymous
    },
    on_behalf_of: domain.on_behalf_of(action),
    name: domain.name(action),
    target: domain.target(action),
    outcome: case domain.outcome(action) {
      domain.Allowed -> Allowed
      domain.Denied -> Denied
      domain.Done -> Done
      domain.Unconfirmed -> Unconfirmed
    },
    facts: dict.map_values(domain.action_facts(action), domain_fact_to_public),
  )
}

fn check_event(event: Event) -> Result(domain.Event, storage.Failure) {
  domain.event(event.turn_id, event.kind, facts_to_domain(event.facts))
  |> result.map_error(fn(invalid) {
    storage.Defect("audit event refused: " <> domain.describe(invalid))
  })
}

/// The events of one turn in order. An unknown turn has no events.
pub fn events(
  database: pog.Connection,
  turn_id: String,
) -> Result(List(Recorded), storage.Failure) {
  read_turn.read(database, turn_id)
  |> result.map(list.map(_, domain_recorded_to_public))
}

/// Money of an admitted request recorded after the final event of its turn, in
/// order. `events` does not hold these, and they have numbers of their own.
pub fn late_events(
  database: pog.Connection,
  turn_id: String,
) -> Result(List(Recorded), storage.Failure) {
  read_turn.read_late(database, turn_id)
  |> result.map(list.map(_, domain_recorded_to_public))
}

/// Leases an ended turn for a minute: first those never taken, oldest first.
/// Without `mark_exported` it comes back, up to an hour after its end. `None`
/// may also mean that another hub took the same turn at once.
pub const take_ended_turn = export_turn.take

pub const latest_model = read_turn.latest_model

pub const reserved_by_claim = read_turn.reserved_by_claim

/// The export of the turn is over: nobody gets it again.
pub const mark_exported = export_turn.mark

/// The next events after a number, at most a hundred, from 0 and on with `next`:
/// numbers have no gaps and show in order. Without the late money events.
pub fn events_after(
  journal: Journal,
  turn_id turn_id: String,
  after after: Int,
) -> Result(Page, Refusal) {
  let Journal(database) = journal
  use page <- result.map(
    follow_handler.handle(database, follow_handler.Command(turn_id:, after:))
    |> result.map_error(not_followed),
  )
  Page(
    events: list.map(page.events, domain_recorded_to_public),
    next: handler_next_to_public(page.next),
  )
}

/// The event that opened a turn: its facts name the session. It never changes.
pub fn first_event(
  journal: Journal,
  turn_id turn_id: String,
) -> Result(Recorded, Refusal) {
  let Journal(database) = journal
  follow_handler.first(database, turn_id)
  |> result.map(domain_recorded_to_public)
  |> result.map_error(not_followed)
}

fn not_followed(refusal: follow_handler.Refusal) -> Refusal {
  case refusal {
    follow_handler.UnknownTurn -> UnknownTurn
    follow_handler.UnknownSequence -> UnknownSequence
    follow_handler.TryAgain -> TryAgain
    follow_handler.Failed(detail:) -> Failed(detail)
  }
}

/// How far the journals of these turns go, in any order and in one question
/// for all of them. A turn without events is not in the answer. A reader whose
/// number differs has something to read with `events_after`.
pub const positions = find_positions.find

fn handler_next_to_public(next: follow_handler.Next) -> Next {
  case next {
    follow_handler.ReadOn(after:) -> ReadOn(after)
    follow_handler.Wait(after:) -> Wait(after)
    follow_handler.Ended -> Ended
  }
}

fn facts_to_domain(facts: Dict(String, Fact)) -> Dict(String, domain.Fact) {
  use _, fact <- dict.map_values(facts)
  case fact {
    Number(value) -> domain.Number(value)
    Code(value) -> domain.Code(value)
  }
}

pub fn domain_recorded_to_public(recorded: domain.Recorded) -> Recorded {
  let source = recorded.event
  let event =
    Event(
      turn_id: domain.turn_id(source),
      kind: domain.kind(source),
      facts: dict.map_values(domain.facts(source), domain_fact_to_public),
    )
  Recorded(recorded.sequence, event, recorded.created_at)
}

fn domain_fact_to_public(_name: String, fact: domain.Fact) -> Fact {
  case fact {
    domain.Number(value) -> Number(value)
    domain.Code(value) -> Code(value)
  }
}
