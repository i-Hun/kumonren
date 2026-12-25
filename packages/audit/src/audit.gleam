//// Public entry of the audit module. Other packages import only this file.
////
//// The types are repeated in `audit/domain`, because the slices need them and
//// cannot import this file.

import audit/domain
import audit/export_turn/postgres as export_turn
import audit/find_actions/postgres as find_actions
import audit/follow_turn/handler as follow_handler
import audit/follow_turn/postgres as follow_postgres
import audit/forward_actions/postgres as forward_actions
import audit/list_actions/postgres as list_actions
import audit/ports
import audit/read_turn/postgres as read_turn
import audit/record_action/postgres as record_action_postgres
import audit/record_event/postgres as record_event
import audit/settle_actions/postgres as settle_actions
import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/time/timestamp.{type Timestamp}
import pog
import storage

/// What an entry may say. Neither kind has room for a text of a person.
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
pub type Journal =
  ports.Journal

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
    team: Option(TeamEntries),
  )
}

/// What makes an entry one of a team: its target or its fact `board` or `team`
/// is the scope; or its target is in `targets`; or it is of a turn of one of
/// `sessions`.
pub type TeamEntries {
  TeamEntries(scope: String, targets: List(String), sessions: List(String))
}

/// A piece of the action log, the newest first. `older` is what to give as
/// `below` for the next piece, `None` after the last one.
pub type Listing {
  Listing(entries: List(RecordedAction), older: Option(Int))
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

/// Why there is no page.
pub type Refusal {
  UnknownTurn
  /// No event of this turn has this number.
  UnknownSequence
  TryAgain
  Failed(detail: String)
}

/// Only for reading. The writing functions take the connection themselves.
pub fn postgres(db: pog.Connection) -> Journal {
  ports.Journal(read_after: follow_postgres.adapter(db))
}

/// Called by the postgres adapter of another module inside ITS transaction, so
/// the event and the change it describes are stored or rolled back together.
/// The counter row of the turn stays locked until that transaction ends.
/// After the final event it answers `Constraint("turn_has_ended")`, and the
/// caller must roll back.
pub fn record(
  tx: pog.Connection,
  event: Event,
) -> Result(Nil, storage.Failure) {
  checked(event, record_event.append(tx, _))
}

/// The event that ends the turn: the journal is closed under it for good.
/// Any later `record` answers `Constraint("turn_has_ended")`. Rules of `record`.
pub fn record_final(
  tx: pog.Connection,
  event: Event,
) -> Result(Nil, storage.Failure) {
  checked(event, record_event.append_final(tx, _))
}

/// Money of a request that was admitted while the turn ran: its price may
/// become known after the final event, and losing it would falsify the budget.
/// While the turn runs it is a step of the journal, rules of `record`; after
/// the final event it goes to the late series and never opens the journal.
pub fn record_late(
  tx: pog.Connection,
  event: Event,
) -> Result(Nil, storage.Failure) {
  checked(event, record_event.append_late(tx, _))
}

/// Adds one entry to the append-only action log. Give the transaction of the
/// change that the entry describes, so both are stored or neither; a pool works
/// for an entry that describes no change. A refused entry is a `Defect` that
/// does not repeat the refused value.
pub fn record_action(
  db: pog.Connection,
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
    Ok(action) -> record_action_postgres.insert(db, action)
    Error(invalid) ->
      Error(storage.Defect("audit action refused: " <> domain.describe(invalid)))
  }
}

/// Entries with an id above `after`, in id order, at most `limit`. A plain
/// listing, not a follow: writers that run at once may commit out of order, so
/// a lower id can appear after a higher one was read.
pub fn actions(
  db: pog.Connection,
  after after: Int,
  limit limit: Int,
) -> Result(List(RecordedAction), storage.Failure) {
  list_actions.list(db, after, limit)
  |> result.map(list.map(_, recorded_to_public))
}

fn recorded_to_public(
  recorded: #(Int, domain.Action, Timestamp),
) -> RecordedAction {
  let #(id, action, created_at) = recorded
  RecordedAction(id:, action: domain_action_to_public(action), created_at:)
}

/// The newest entries with an id below `below`, at most `limit`. Without
/// `below` it starts at the newest entry that no other one can still precede,
/// so pages that follow `older` miss none and repeat none, whatever is written
/// meanwhile. Without `below` give a pool: it takes a transaction of its own.
pub fn latest_actions(
  db: pog.Connection,
  filter: Filter,
  below below: Option(Int),
  limit limit: Int,
) -> Result(Listing, storage.Failure) {
  use below <- result.try(case below {
    Some(id) -> Ok(id)
    None -> settle_actions.newest(db) |> result.map(int.add(_, 1))
  })
  let #(scope, targets, sessions) = case filter.team {
    Some(TeamEntries(scope:, targets:, sessions:)) -> #(
      scope,
      targets,
      sessions,
    )
    None -> #("", [], [])
  }
  let seconds = fn(time: Option(Timestamp), open: Float) {
    option.map(time, timestamp.to_unix_seconds) |> option.unwrap(open)
  }
  use found <- result.map(find_actions.find(
    db,
    find_actions.Query(
      below:,
      person: option.unwrap(filter.person, ""),
      name: option.unwrap(filter.name, ""),
      from: seconds(filter.from, 0.0),
      // Later than any entry.
      until: seconds(filter.until, 100_000_000_000.0),
      scope:,
      targets:,
      sessions:,
      // One more tells whether there are older ones.
      limit: limit + 1,
    ),
  ))
  let entries = list.map(list.take(found, limit), recorded_to_public)
  let older = case list.drop(found, limit), list.last(entries) {
    [_, ..], Ok(last) -> Some(last.id)
    _, _ -> None
  }
  Listing(entries:, older:)
}

/// The next entries for the destination of the log, the oldest first, leased to
/// the caller for a minute. Empty when there is none, or another caller has
/// them. Without `actions_sent` they come again. Give a pool.
pub fn take_unsent_actions(
  db: pog.Connection,
  limit limit: Int,
) -> Result(List(RecordedAction), storage.Failure) {
  use position <- result.try(forward_actions.take(db))
  case position {
    None -> Ok([])
    Some(sent) -> {
      use newest <- result.try(settle_actions.newest(db))
      use entries <- result.try(actions(db, after: sent, limit:))
      case list.filter(entries, fn(entry) { entry.id <= newest }) {
        // Nothing to send: the lease ends at once.
        [] -> forward_actions.move(db, sent) |> result.replace([])
        settled -> Ok(settled)
      }
    }
  }
}

/// The destination took every entry up to this id.
pub fn actions_sent(
  db: pog.Connection,
  up_to: Int,
) -> Result(Nil, storage.Failure) {
  forward_actions.move(db, up_to)
}

/// Whether a text can be an id or a name of an entry.
pub fn is_code(text: String) -> Bool {
  domain.is_code(text)
}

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

fn domain_action_to_public(action: domain.Action) -> Action {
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
    facts: dict.map_values(domain.action_facts(action), fn(_, fact) {
      domain_fact_to_public(fact)
    }),
  )
}

fn checked(
  event: Event,
  append: fn(domain.Event) -> Result(Nil, storage.Failure),
) -> Result(Nil, storage.Failure) {
  case domain.event(event.turn_id, event.kind, facts_to_domain(event.facts)) {
    Ok(domain_event) -> append(domain_event)
    Error(invalid) -> Error(refused(invalid))
  }
}

/// The events of one turn in order. An unknown turn has no events.
pub fn events(
  db: pog.Connection,
  turn_id: String,
) -> Result(List(Recorded), storage.Failure) {
  read_turn.read(db, turn_id)
  |> result.map(list.map(_, domain_recorded_to_public))
}

/// Money of an admitted request recorded after the final event of its turn, in
/// order. These events are no steps of the turn: `events` does not hold them,
/// and they have numbers of their own series.
pub fn late_events(
  db: pog.Connection,
  turn_id: String,
) -> Result(List(Recorded), storage.Failure) {
  read_turn.read_late(db, turn_id)
  |> result.map(list.map(_, domain_recorded_to_public))
}

/// Leases an ended turn to the caller for a minute: the one that ended first
/// among those never taken, then those that come back.
/// Without `mark_exported` it comes back after that, up to an hour after its
/// end. `None` may also mean that another hub took the same turn at once.
pub fn take_ended_turn(
  db: pog.Connection,
) -> Result(Option(String), storage.Failure) {
  export_turn.take(db)
}

/// The export of the turn is over: nobody gets it again.
pub fn mark_exported(
  db: pog.Connection,
  turn_id: String,
) -> Result(Nil, storage.Failure) {
  export_turn.mark(db, turn_id)
}

/// The next events after a number, at most a hundred. Start with 0 and go on
/// with the number in `next`: no event is missed or repeated, because numbers
/// of a turn have no gaps and become visible in order. Late money events are
/// not a part of this reading.
pub fn events_after(
  journal: Journal,
  turn_id turn_id: String,
  after after: Int,
) -> Result(Page, Refusal) {
  case
    follow_handler.handle(journal, follow_handler.Command(turn_id:, after:))
  {
    Ok(page) ->
      Ok(Page(
        events: list.map(page.events, domain_recorded_to_public),
        next: handler_next_to_public(page.next),
      ))
    Error(follow_handler.UnknownTurn) -> Error(UnknownTurn)
    Error(follow_handler.UnknownSequence) -> Error(UnknownSequence)
    Error(follow_handler.TryAgain) -> Error(TryAgain)
    Error(follow_handler.Failed(detail:)) -> Error(Failed(detail))
  }
}

fn handler_next_to_public(next: follow_handler.Next) -> Next {
  case next {
    follow_handler.ReadOn(after:) -> ReadOn(after)
    follow_handler.Wait(after:) -> Wait(after)
    follow_handler.Ended -> Ended
  }
}

fn refused(invalid: domain.Invalid) -> storage.Failure {
  storage.Defect("audit event refused: " <> domain.describe(invalid))
}

fn facts_to_domain(facts: Dict(String, Fact)) -> Dict(String, domain.Fact) {
  dict.map_values(facts, fn(_, fact) { fact_to_domain(fact) })
}

fn fact_to_domain(fact: Fact) -> domain.Fact {
  case fact {
    Number(value) -> domain.Number(value)
    Code(value) -> domain.Code(value)
  }
}

fn domain_recorded_to_public(recorded: domain.Recorded) -> Recorded {
  Recorded(
    sequence: recorded.sequence,
    event: domain_event_to_public(recorded.event),
    created_at: recorded.created_at,
  )
}

fn domain_event_to_public(event: domain.Event) -> Event {
  Event(
    turn_id: domain.turn_id(event),
    kind: domain.kind(event),
    facts: dict.map_values(domain.facts(event), fn(_, fact) {
      domain_fact_to_public(fact)
    }),
  )
}

fn domain_fact_to_public(fact: domain.Fact) -> Fact {
  case fact {
    domain.Number(value) -> Number(value)
    domain.Code(value) -> Code(value)
  }
}
