//// Public entry of the audit module. Other packages import only this file.
////
//// The types are repeated in `audit/domain`, because the slices need them and
//// cannot import this file.

import audit/domain
import audit/follow_turn/handler as follow_handler
import audit/follow_turn/postgres as follow_postgres
import audit/ports
import audit/read_turn/postgres as read_turn
import audit/record_event/postgres as record_event
import gleam/dict.{type Dict}
import gleam/list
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

pub type Event {
  Event(turn_id: String, kind: String, facts: Dict(String, Fact))
}

pub type Recorded {
  Recorded(sequence: Int, event: Event, created_at: Timestamp)
}

pub type Journal =
  ports.Journal

/// Events of a turn after a number.
pub type Page {
  Page(events: List(Recorded), next: Next)
}

pub type Next {
  /// More events are already stored.
  ReadOn(after: Int)
  /// The page reaches the last stored event, and the turn still runs.
  Wait(after: Int)
  /// The page reaches the final event. Nothing follows it.
  Ended
}

pub type Refusal {
  UnknownTurn
  /// No event of this turn has this number.
  UnknownSequence
  TryAgain
  Failed(detail: String)
}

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

fn checked(
  event: Event,
  append: fn(domain.Event) -> Result(Nil, storage.Failure),
) -> Result(Nil, storage.Failure) {
  case domain.event(event.turn_id, event.kind, to_domain_facts(event.facts)) {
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
  |> result.map(list.map(_, to_public))
}

/// Money of an admitted request recorded after the final event of its turn, in
/// order. These events are no steps of the turn: `events` does not hold them,
/// and they have numbers of their own series.
pub fn late_events(
  db: pog.Connection,
  turn_id: String,
) -> Result(List(Recorded), storage.Failure) {
  read_turn.read_late(db, turn_id)
  |> result.map(list.map(_, to_public))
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
        events: list.map(page.events, to_public),
        next: to_next(page.next),
      ))
    Error(follow_handler.UnknownTurn) -> Error(UnknownTurn)
    Error(follow_handler.UnknownSequence) -> Error(UnknownSequence)
    Error(follow_handler.TryAgain) -> Error(TryAgain)
    Error(follow_handler.Failed(detail:)) -> Error(Failed(detail))
  }
}

fn to_next(next: follow_handler.Next) -> Next {
  case next {
    follow_handler.ReadOn(after:) -> ReadOn(after)
    follow_handler.Wait(after:) -> Wait(after)
    follow_handler.Ended -> Ended
  }
}

fn refused(invalid: domain.Invalid) -> storage.Failure {
  storage.Defect("audit event refused: " <> domain.describe(invalid))
}

fn to_domain_facts(facts: Dict(String, Fact)) -> Dict(String, domain.Fact) {
  dict.map_values(facts, fn(_, fact) { to_domain_fact(fact) })
}

fn to_domain_fact(fact: Fact) -> domain.Fact {
  case fact {
    Number(value) -> domain.Number(value)
    Code(value) -> domain.Code(value)
  }
}

fn to_public(recorded: domain.Recorded) -> Recorded {
  Recorded(
    sequence: recorded.sequence,
    event: to_public_event(recorded.event),
    created_at: recorded.created_at,
  )
}

fn to_public_event(event: domain.Event) -> Event {
  Event(
    turn_id: domain.turn_id(event),
    kind: domain.kind(event),
    facts: dict.map_values(domain.facts(event), fn(_, fact) {
      to_public_fact(fact)
    }),
  )
}

fn to_public_fact(fact: domain.Fact) -> Fact {
  case fact {
    domain.Number(value) -> Number(value)
    domain.Code(value) -> Code(value)
  }
}
