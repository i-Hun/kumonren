//// This module contains the code to run the sql queries defined in
//// `./src/audit/list_steps/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import gleam/time/timestamp.{type Timestamp}
import pog

/// A row you get from running the `count_events` query
/// defined in `./src/audit/list_steps/sql/count_events.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CountEventsRow {
  CountEventsRow(turn_id: String, events: Int)
}

/// How many events of these kinds each of these turns has.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn count_events(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: List(String),
) -> Result(pog.Returned(CountEventsRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use events <- decode.field(1, decode.int)
    decode.success(CountEventsRow(turn_id:, events:))
  }

  "-- How many events of these kinds each of these turns has.
select turn_id, count(*) as events
from audit.event
where turn_id = any($1::text[]) and kind = any($2::text[])
group by turn_id;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `first_events` query
/// defined in `./src/audit/list_steps/sql/first_events.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FirstEventsRow {
  FirstEventsRow(
    turn_id: String,
    sequence: Int,
    kind: String,
    facts: String,
    created_at: Timestamp,
  )
}

/// The first event of one kind in each of these turns. The time is cast to a
/// timestamp at UTC.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn first_events(
  db: pog.Connection,
  arg_1: List(String),
  kind: String,
) -> Result(pog.Returned(FirstEventsRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use sequence <- decode.field(1, decode.int)
    use kind <- decode.field(2, decode.string)
    use facts <- decode.field(3, decode.string)
    use created_at <- decode.field(4, pog.timestamp_decoder())
    decode.success(FirstEventsRow(
      turn_id:,
      sequence:,
      kind:,
      facts:,
      created_at:,
    ))
  }

  "-- The first event of one kind in each of these turns. The time is cast to a
-- timestamp at UTC.
select distinct on (turn_id) turn_id, sequence, kind, facts,
  created_at at time zone 'utc' as created_at
from audit.event
where turn_id = any($1::text[]) and kind = $2
order by turn_id, sequence;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.text(kind))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_models` query
/// defined in `./src/audit/list_steps/sql/list_models.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListModelsRow {
  ListModelsRow(turn_id: String, model: String, fits: Bool)
}

/// The models that answered in each of these turns, in the order of their first
/// answer, and whether one of the requests they answered fits the pattern.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_models(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: String,
) -> Result(pog.Returned(ListModelsRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use model <- decode.field(1, decode.string)
    use fits <- decode.field(2, decode.bool)
    decode.success(ListModelsRow(turn_id:, model:, fits:))
  }

  "-- The models that answered in each of these turns, in the order of their first
-- answer, and whether one of the requests they answered fits the pattern.
select turn_id, facts ->> 'model_actual' as model,
  bool_or(facts ->> 'request_id' ~ $2) as fits
from (
  select turn_id, false as late, sequence, facts
  from audit.event
  where turn_id = any($1::text[]) and kind = 'usage.settled'
  union all
  select turn_id, true, sequence, facts
  from audit.late_event
  where turn_id = any($1::text[]) and kind = 'usage.settled'
) settled
where facts ? 'request_id' and facts ? 'model_actual'
group by turn_id, facts ->> 'model_actual'
order by turn_id, bool_and(late), min(sequence) filter (where not late), min(sequence);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_turn` query
/// defined in `./src/audit/list_steps/sql/read_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadTurnRow {
  ReadTurnRow(
    final_sequence: Option(Int),
    sequence: Int,
    kind: String,
    request_id: String,
    model: String,
    subject: String,
    person: String,
  )
}

/// The events of these kinds of one turn in order, then the money that was
/// recorded after its final event, numbered on from it, with the facts that a
/// list of steps shows, empty where there is none. One statement, so the end of
/// the turn and its events are one snapshot. A turn without such an event is one
/// row with the number 0.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_turn(
  db: pog.Connection,
  c_turn_id: String,
  arg_2: List(String),
) -> Result(pog.Returned(ReadTurnRow), pog.QueryError) {
  let decoder = {
    use final_sequence <- decode.field(0, decode.optional(decode.int))
    use sequence <- decode.field(1, decode.int)
    use kind <- decode.field(2, decode.string)
    use request_id <- decode.field(3, decode.string)
    use model <- decode.field(4, decode.string)
    use subject <- decode.field(5, decode.string)
    use person <- decode.field(6, decode.string)
    decode.success(ReadTurnRow(
      final_sequence:,
      sequence:,
      kind:,
      request_id:,
      model:,
      subject:,
      person:,
    ))
  }

  "-- The events of these kinds of one turn in order, then the money that was
-- recorded after its final event, numbered on from it, with the facts that a
-- list of steps shows, empty where there is none. One statement, so the end of
-- the turn and its events are one snapshot. A turn without such an event is one
-- row with the number 0.
select c.final_sequence, coalesce(e.sequence, 0) as sequence,
  coalesce(e.kind, '') as kind,
  coalesce(e.facts ->> 'request_id', '') as request_id,
  coalesce(e.facts ->> 'model_actual', e.facts ->> 'route', '') as model,
  coalesce(e.facts ->> 'document', e.facts ->> 'tool', '') as subject,
  coalesce(e.facts ->> 'person', '') as person
from audit.turn_counter c
left join lateral (
  select sequence, kind, facts
  from audit.event
  where turn_id = c.turn_id and kind = any($2::text[])
  union all
  select c.final_sequence + sequence, kind, facts
  from audit.late_event
  where turn_id = c.turn_id and kind = any($2::text[])
) e on true
where c.turn_id = $1
order by e.sequence;
"
  |> pog.query
  |> pog.parameter(pog.text(c_turn_id))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
