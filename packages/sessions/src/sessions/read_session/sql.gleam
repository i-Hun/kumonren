//// This module contains the code to run the sql queries defined in
//// `./src/sessions/read_session/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `executor_timing` query
/// defined in `./src/sessions/read_session/sql/executor_timing.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ExecutorTimingRow {
  ExecutorTimingRow(claimed: Bool, late: Bool)
}

/// Count even a released claim. An executor that has not ended is not late.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn executor_timing(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
) -> Result(pog.Returned(ExecutorTimingRow), pog.QueryError) {
  let decoder = {
    use claimed <- decode.field(0, decode.bool)
    use late <- decode.field(1, decode.bool)
    decode.success(ExecutorTimingRow(claimed:, late:))
  }

  "-- Count even a released claim. An executor that has not ended is not late.
select claim_number > 0 as claimed,
       (finished_at >= $2::text::timestamptz) is true as late
from sessions.turn
where turn_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_entries` query
/// defined in `./src/sessions/read_session/sql/list_entries.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListEntriesRow {
  ListEntriesRow(
    sequence: Int,
    text: String,
    delivery: String,
    offered: Bool,
    recorded: Bool,
    turn_id: Option(String),
    state: Option(String),
    stop_requested: Bool,
    claim_key: Option(String),
    waiting: Bool,
    failure_code: Option(String),
    undone: Bool,
    answer: Option(String),
    private_draft: Option(String),
    copied_answer: Option(String),
    copied_attachment: Bool,
    answer_at: Int,
  )
}

/// The messages of a session with their turns and answers, in message order: all
/// of them, or with $2 above zero the one with this sequence. `$2` relies on the
/// unnamed statements of pgo, which are planned with its value.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_entries(
  db: pog.Connection,
  m_session_id: String,
  arg_2: Int,
) -> Result(pog.Returned(ListEntriesRow), pog.QueryError) {
  let decoder = {
    use sequence <- decode.field(0, decode.int)
    use text <- decode.field(1, decode.string)
    use delivery <- decode.field(2, decode.string)
    use offered <- decode.field(3, decode.bool)
    use recorded <- decode.field(4, decode.bool)
    use turn_id <- decode.field(5, decode.optional(decode.string))
    use state <- decode.field(6, decode.optional(decode.string))
    use stop_requested <- decode.field(7, decode.bool)
    use claim_key <- decode.field(8, decode.optional(decode.string))
    use waiting <- decode.field(9, decode.bool)
    use failure_code <- decode.field(10, decode.optional(decode.string))
    use undone <- decode.field(11, decode.bool)
    use answer <- decode.field(12, decode.optional(decode.string))
    use private_draft <- decode.field(13, decode.optional(decode.string))
    use copied_answer <- decode.field(14, decode.optional(decode.string))
    use copied_attachment <- decode.field(15, decode.bool)
    use answer_at <- decode.field(16, decode.int)
    decode.success(ListEntriesRow(
      sequence:,
      text:,
      delivery:,
      offered:,
      recorded:,
      turn_id:,
      state:,
      stop_requested:,
      claim_key:,
      waiting:,
      failure_code:,
      undone:,
      answer:,
      private_draft:,
      copied_answer:,
      copied_attachment:,
      answer_at:,
    ))
  }

  "-- The messages of a session with their turns and answers, in message order: all
-- of them, or with $2 above zero the one with this sequence. `$2` relies on the
-- unnamed statements of pgo, which are planned with its value.
select
  m.sequence,
  m.body as text,
  m.delivery,
  m.offered or m.request_key like 'task-comment/%' as offered,
  m.journal_key is not null as recorded,
  t.turn_id,
  t.state,
  t.stop_requested_at is not null as stop_requested,
  t.claim_key,
  coalesce(t.waiting_until > clock_timestamp(), false) as waiting,
  t.failure_code,
  coalesce(t.undone_by, target.undone_by) is not null as undone,
  a.body as answer,
  a.private_draft,
  m.copied_answer,
  m.copied_attachment,
  coalesce(nullif(reply.after_sequence, m.sequence), 0) as answer_at
from sessions.message m
left join sessions.turn t
  on t.session_id = m.session_id and t.message_sequence = m.sequence
left join sessions.turn target on target.turn_id = m.target_turn_id
left join sessions.answer a on a.turn_id = t.turn_id
left join sessions.delivered_reply reply
  on reply.session_id = m.session_id and reply.message_sequence = m.sequence
where m.session_id = $1 and not m.turn_only
  and ($2::bigint = 0 or m.sequence = $2)
order by coalesce(m.position, m.sequence);
"
  |> pog.query
  |> pog.parameter(pog.text(m_session_id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `opening_states` query
/// defined in `./src/sessions/read_session/sql/opening_states.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type OpeningStatesRow {
  OpeningStatesRow(
    session_id: String,
    sequence: Int,
    turn_id: Option(String),
    state: String,
  )
}

/// Only the specified inbox openings, without their messages or answers.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn opening_states(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: List(Int),
) -> Result(pog.Returned(OpeningStatesRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    use sequence <- decode.field(1, decode.int)
    use turn_id <- decode.field(2, decode.optional(decode.string))
    use state <- decode.field(3, decode.string)
    decode.success(OpeningStatesRow(session_id:, sequence:, turn_id:, state:))
  }

  "-- Only the specified inbox openings, without their messages or answers.
select m.session_id, m.sequence, t.turn_id,
  case
    when t.state is null and m.delivery = 'cancelled' then 'stopped'
    when t.state is null then 'queued'
    when t.state = 'running' and t.stop_requested_at is not null then 'stopping'
    when t.state = 'running' and t.waiting_until > clock_timestamp() then 'waiting'
    else coalesce(t.state, 'queued')
  end as state
from unnest($1::text[], $2::bigint[]) as receipt(session_id, sequence)
join sessions.message m on m.session_id = receipt.session_id and m.sequence = receipt.sequence
left join sessions.turn t
  on t.session_id = m.session_id and t.message_sequence = m.sequence
where m.automated;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.array(fn(value) { pog.int(value) }, arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
