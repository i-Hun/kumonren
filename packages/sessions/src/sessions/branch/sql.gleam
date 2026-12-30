//// This module contains the code to run the sql queries defined in
//// `./src/sessions/branch/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `find_replay` query
/// defined in `./src/sessions/branch/sql/find_replay.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindReplayRow {
  FindReplayRow(sequence: Int, assistant: Bool, name: String)
}

/// Runs the `find_replay` query
/// defined in `./src/sessions/branch/sql/find_replay.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_replay(
  db: pog.Connection,
  source_id: String,
  arg_2: String,
) -> Result(pog.Returned(FindReplayRow), pog.QueryError) {
  let decoder = {
    use sequence <- decode.field(0, decode.int)
    use assistant <- decode.field(1, decode.bool)
    use name <- decode.field(2, decode.string)
    decode.success(FindReplayRow(sequence:, assistant:, name:))
  }

  "select sequence, assistant, name from sessions.branch_request
where source_id = $1 and request_key = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(source_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_source` query
/// defined in `./src/sessions/branch/sql/lock_source.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockSourceRow {
  LockSourceRow(session_id: String)
}

/// Serialize copying with accepts, corrections, completion, undo and settings.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_source(
  db: pog.Connection,
  session_id: String,
) -> Result(pog.Returned(LockSourceRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    decode.success(LockSourceRow(session_id:))
  }

  "-- Serialize copying with accepts, corrections, completion, undo and settings.
select session_id from sessions.session where session_id = $1 for update;
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `public_prefix` query
/// defined in `./src/sessions/branch/sql/public_prefix.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type PublicPrefixRow {
  PublicPrefixRow(
    body: String,
    copied_attachment: Bool,
    copied: Bool,
    answer: String,
    answer_turn: String,
  )
}

/// One snapshot of the ordered visible transcript. The assistant's address
/// is its opening message; its position is after the last recorded correction.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn public_prefix(
  db: pog.Connection,
  m_session_id: String,
  m_sequence: Int,
  arg_3: Bool,
) -> Result(pog.Returned(PublicPrefixRow), pog.QueryError) {
  let decoder = {
    use body <- decode.field(0, decode.string)
    use copied_attachment <- decode.field(1, decode.bool)
    use copied <- decode.field(2, decode.bool)
    use answer <- decode.field(3, decode.string)
    use answer_turn <- decode.field(4, decode.string)
    decode.success(PublicPrefixRow(
      body:,
      copied_attachment:,
      copied:,
      answer:,
      answer_turn:,
    ))
  }

  "-- One snapshot of the ordered visible transcript. The assistant's address
-- is its opening message; its position is after the last recorded correction.
with visible as (
  select m.sequence, coalesce(m.position, m.sequence) as slot, m.body,
         m.copied_answer, m.copied_attachment, m.delivery = 'copied' as copied
  from sessions.message m
  left join sessions.turn opening
    on opening.session_id = m.session_id and opening.message_sequence = m.sequence
  left join sessions.turn target on target.turn_id = m.target_turn_id
  where m.session_id = $1 and not m.turn_only
    and opening.undone_by is null and target.undone_by is null
), edge as (
  select case when not $3::boolean or m.copied_answer is not null then m.sequence
              else reply.after_sequence end as sequence
  from visible m
  left join sessions.delivered_reply reply
    on reply.session_id = $1 and reply.message_sequence = m.sequence
  where m.sequence = $2
)
select m.body, m.copied_attachment, m.copied,
       coalesce(case when m.slot < cutoff.slot or $3 then coalesce(m.copied_answer, reply.body) end, '') as answer,
       coalesce(case when m.slot < cutoff.slot or $3 then reply.turn_id end, '') as answer_turn
from visible m
join edge on true
join visible cutoff on cutoff.sequence = edge.sequence
left join sessions.delivered_reply reply
  on reply.session_id = $1 and reply.after_sequence = m.sequence
where m.slot <= cutoff.slot
order by m.slot;
"
  |> pog.query
  |> pog.parameter(pog.text(m_session_id))
  |> pog.parameter(pog.int(m_sequence))
  |> pog.parameter(pog.bool(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `source_properties` query
/// defined in `./src/sessions/branch/sql/source_properties.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SourcePropertiesRow {
  SourcePropertiesRow(
    sandbox_name: String,
    model_name: Option(String),
    browser_origin: Bool,
    restricted: Bool,
  )
}

/// The source is already locked. A first-party opening or an immutable copy
/// gives evidence for a local address that has no explicit ownership row.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn source_properties(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
) -> Result(pog.Returned(SourcePropertiesRow), pog.QueryError) {
  let decoder = {
    use sandbox_name <- decode.field(0, decode.string)
    use model_name <- decode.field(1, decode.optional(decode.string))
    use browser_origin <- decode.field(2, decode.bool)
    use restricted <- decode.field(3, decode.bool)
    decode.success(SourcePropertiesRow(
      sandbox_name:,
      model_name:,
      browser_origin:,
      restricted:,
    ))
  }

  "-- The source is already locked. A first-party opening or an immutable copy
-- gives evidence for a local address that has no explicit ownership row.
select s.sandbox_name, s.model_name,
       (m.personal_author is not null or m.delivery = 'copied') as browser_origin,
       (exists (select 1 from sessions.message other where other.session_id = s.session_id and other.automated)
        or exists (select 1 from sessions.turn t where t.session_id = s.session_id and starts_with(t.turn_id, $2))
        or exists (select 1 from sessions.machine_choice c where c.session_id = s.session_id)
        -- Comparisons require top-level deltas, while personal answers have
        -- only text. This still identifies a comparison after reports are off.
        -- In an answer with hub notes, the first array item is the answer.
        or exists (
          select 1
          from sessions.turn t
          join sessions.answer a on a.turn_id = t.turn_id
          cross join lateral (
            select case when pg_input_is_valid(a.body, 'jsonb') then a.body::json end as value
          ) stored
          cross join lateral (
            select case when json_typeof(stored.value) = 'array'
                        and json_typeof(stored.value -> 0) = 'string'
                        and pg_input_is_valid(stored.value ->> 0, 'jsonb')
                        then (stored.value ->> 0)::json
                        else stored.value end as value
          ) answer
          where t.session_id = s.session_id
            and json_typeof(answer.value -> 'deltas') = 'array'
        )) as restricted
from sessions.session s
join sessions.message m on m.session_id = s.session_id and m.sequence = 1
where s.session_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `write_branch` query
/// defined in `./src/sessions/branch/sql/write_branch.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn write_branch(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: List(String),
  arg_6: List(String),
  arg_7: List(Bool),
  arg_8: String,
  arg_9: String,
  arg_10: Int,
  arg_11: Bool,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "with destination as (
  insert into sessions.session (session_id, last_sequence, sandbox_name, model_name)
  values ($1, cardinality($5::text[]), $2, $3)
  returning session_id
), prefix as (
  insert into sessions.message
    (session_id, sequence, request_key, body, delivery, automated, copied_answer, copied_attachment)
  select destination.session_id, words.sequence, 'copied/' || words.sequence,
         words.body, 'copied', false, nullif(words.answer, ''), words.attachment
  from destination
  cross join unnest($5::text[], $6::text[], $7::boolean[]) with ordinality as words(body, answer, attachment, sequence)
)
insert into sessions.branch_request
  (source_id, request_key, sequence, assistant, destination_id, name)
select $8, $9, $10, $11, destination.session_id, $4 from destination;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_5))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_6))
  |> pog.parameter(pog.array(fn(value) { pog.bool(value) }, arg_7))
  |> pog.parameter(pog.text(arg_8))
  |> pog.parameter(pog.text(arg_9))
  |> pog.parameter(pog.int(arg_10))
  |> pog.parameter(pog.bool(arg_11))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
