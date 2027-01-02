//// This module contains the code to run the sql queries defined in
//// `./src/audit/read_turn/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/time/timestamp.{type Timestamp}
import pog

/// A row you get from running the `latest_model` query
/// defined in `./src/audit/read_turn/sql/latest_model.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LatestModelRow {
  LatestModelRow(kind: String, occurred: String)
}

/// The request starts with the executing turn, even when the lead pays.
/// Sequence numbers are local to each journal; only the clock spans both.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn latest_model(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
) -> Result(pog.Returned(LatestModelRow), pog.QueryError) {
  let decoder = {
    use kind <- decode.field(0, decode.string)
    use occurred <- decode.field(1, decode.string)
    decode.success(LatestModelRow(kind:, occurred:))
  }

  "-- The request starts with the executing turn, even when the lead pays.
-- Sequence numbers are local to each journal; only the clock spans both.
select kind, created_at::text as occurred
from audit.event
where kind in ('usage.sent', 'reply.text', 'usage.settled', 'usage.refused')
  and split_part(facts ->> 'request_id', '/', 1) = $1::text
  and split_part(facts ->> 'request_id', '/', 2) <> ''
  and created_at > $2::text::timestamptz
order by created_at desc limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_events` query
/// defined in `./src/audit/read_turn/sql/list_events.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListEventsRow {
  ListEventsRow(
    sequence: Int,
    kind: String,
    facts: String,
    created_at: Timestamp,
  )
}

/// The events of one turn in order. Squirrel has no timestamptz, so the time is
/// cast to a timestamp at UTC; the pog decoder reads a timestamp as UTC.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_events(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(ListEventsRow), pog.QueryError) {
  let decoder = {
    use sequence <- decode.field(0, decode.int)
    use kind <- decode.field(1, decode.string)
    use facts <- decode.field(2, decode.string)
    use created_at <- decode.field(3, pog.timestamp_decoder())
    decode.success(ListEventsRow(sequence:, kind:, facts:, created_at:))
  }

  "-- The events of one turn in order. Squirrel has no timestamptz, so the time is
-- cast to a timestamp at UTC; the pog decoder reads a timestamp as UTC.
select
  sequence,
  kind,
  facts,
  created_at at time zone 'utc' as created_at
from audit.event
where turn_id = $1
order by sequence;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_late_events` query
/// defined in `./src/audit/read_turn/sql/list_late_events.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListLateEventsRow {
  ListLateEventsRow(
    sequence: Int,
    kind: String,
    facts: String,
    created_at: Timestamp,
  )
}

/// Money of one turn recorded after its final event, in order. Squirrel has no
/// timestamptz, so the time is cast to a timestamp at UTC; the pog decoder reads
/// a timestamp as UTC.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_late_events(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(ListLateEventsRow), pog.QueryError) {
  let decoder = {
    use sequence <- decode.field(0, decode.int)
    use kind <- decode.field(1, decode.string)
    use facts <- decode.field(2, decode.string)
    use created_at <- decode.field(3, pog.timestamp_decoder())
    decode.success(ListLateEventsRow(sequence:, kind:, facts:, created_at:))
  }

  "-- Money of one turn recorded after its final event, in order. Squirrel has no
-- timestamptz, so the time is cast to a timestamp at UTC; the pog decoder reads
-- a timestamp as UTC.
select
  sequence,
  kind,
  facts,
  created_at at time zone 'utc' as created_at
from audit.late_event
where turn_id = $1
order by sequence;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_turns` query
/// defined in `./src/audit/read_turn/sql/list_turns.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListTurnsRow {
  ListTurnsRow(
    turn_id: String,
    late: Bool,
    sequence: Int,
    kind: String,
    facts: String,
    created_at: Timestamp,
  )
}

/// The events of these turns in order, then the money that was recorded after
/// the final event of each. The parts of a shown answer stay out: there are many
/// and they say nothing that the turn did. Squirrel has no timestamptz, so the
/// time is cast to a timestamp at UTC; the pog decoder reads a timestamp as UTC.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_turns(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(ListTurnsRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use late <- decode.field(1, decode.bool)
    use sequence <- decode.field(2, decode.int)
    use kind <- decode.field(3, decode.string)
    use facts <- decode.field(4, decode.string)
    use created_at <- decode.field(5, pog.timestamp_decoder())
    decode.success(ListTurnsRow(
      turn_id:,
      late:,
      sequence:,
      kind:,
      facts:,
      created_at:,
    ))
  }

  "-- The events of these turns in order, then the money that was recorded after
-- the final event of each. The parts of a shown answer stay out: there are many
-- and they say nothing that the turn did. Squirrel has no timestamptz, so the
-- time is cast to a timestamp at UTC; the pog decoder reads a timestamp as UTC.
select e.turn_id, false as late, e.sequence, e.kind, e.facts,
  e.created_at at time zone 'utc' as created_at
from audit.event e
where e.turn_id = any($1::text[]) and e.kind <> 'reply.text'
union all
select l.turn_id, true, l.sequence, l.kind, l.facts,
  l.created_at at time zone 'utc'
from audit.late_event l
where l.turn_id = any($1::text[])
order by turn_id, late, sequence;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `reserved_by_claim` query
/// defined in `./src/audit/read_turn/sql/reserved_by_claim.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReservedByClaimRow {
  ReservedByClaimRow(reserved: Bool)
}

/// The current claim may have sent a request reserved by its predecessor.
/// Both events belong to the payer's journal. For delegated work only the
/// database clock spans that journal and the sender's claims.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn reserved_by_claim(
  db: pog.Connection,
  turn_id: String,
  turn_id_1: String,
  arg_3: String,
) -> Result(pog.Returned(ReservedByClaimRow), pog.QueryError) {
  let decoder = {
    use reserved <- decode.field(0, decode.bool)
    decode.success(ReservedByClaimRow(reserved:))
  }

  "-- The current claim may have sent a request reserved by its predecessor.
-- Both events belong to the payer's journal. For delegated work only the
-- database clock spans that journal and the sender's claims.
select exists (
  select 1
  from audit.event
  where turn_id = $2
    and (
      kind = 'usage.reserved'
      or (kind = 'usage.sent' and coalesce(facts ->> 'sender_turn', turn_id) = $1)
    )
    and facts ->> 'request_id' = $3::text
    and created_at > coalesce((
      select max(created_at)
      from audit.event
      where turn_id = $1 and kind = 'turn.claimed'
    ), '-infinity')
) as reserved;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.parameter(pog.text(turn_id_1))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
