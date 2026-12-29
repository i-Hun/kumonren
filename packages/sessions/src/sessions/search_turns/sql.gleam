//// This module contains the code to run the sql queries defined in
//// `./src/sessions/search_turns/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `find_turns` query
/// defined in `./src/sessions/search_turns/sql/find_turns.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindTurnsRow {
  FindTurnsRow(
    session_id: String,
    turn_id: String,
    question: Bool,
    snippet: String,
  )
}

/// One excerpt per finished turn. Prefer the question when both match.
/// Personal answers wrap the visible text in JSON; imports can be plain text.
/// strpos treats even %, _ and backslash literally.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_turns(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: String,
) -> Result(pog.Returned(FindTurnsRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    use turn_id <- decode.field(1, decode.string)
    use question <- decode.field(2, decode.bool)
    use snippet <- decode.field(3, decode.string)
    decode.success(FindTurnsRow(session_id:, turn_id:, question:, snippet:))
  }

  "-- One excerpt per finished turn. Prefer the question when both match.
-- Personal answers wrap the visible text in JSON; imports can be plain text.
-- strpos treats even %, _ and backslash literally.
select t.session_id, t.turn_id, hit.question,
       substr(hit.body, greatest(1, hit.pos - 60), 320) as snippet
from sessions.turn t
join sessions.session s on s.session_id = t.session_id
join sessions.message m on m.session_id = t.session_id and m.sequence = t.message_sequence
left join sessions.answer a on a.turn_id = t.turn_id and t.state = 'done'
-- A spare answer stores the checked original followed by display lines.
cross join lateral (
  select case when pg_input_is_valid(a.body, 'jsonb') then a.body::jsonb end as value
) stored
cross join lateral (
  select case when jsonb_typeof(stored.value) = 'array'
                   and jsonb_typeof(stored.value -> 0) = 'string'
                   and stored.value ->> 1 like '% (spare model).'
                   and pg_input_is_valid(stored.value ->> 0, 'jsonb')
              then stored.value end as envelope
) spare
cross join lateral (
  select coalesce(spare.envelope ->> 0, a.body) as raw,
         coalesce((spare.envelope ->> 0)::jsonb, stored.value) as value,
         coalesce((select string_agg(line, E'\\n' order by n)
                   from jsonb_array_elements_text(spare.envelope) with ordinality notes(line, n)
                   where n > 1) || E'\\n\\n', '') as prefix
) answer
cross join lateral (
  select part.question, part.body, strpos(lower(part.body), lower($2::text)) as pos
  from (values
    (true, m.body),
    (false, answer.prefix || case
      when jsonb_typeof(answer.value -> 'text') is distinct from 'string' then answer.raw
      when answer.value - 'text' = '{}'::jsonb then answer.value ->> 'text'
      else answer.raw end)
  ) part(question, body)
  where strpos(lower(part.body), lower($2::text)) > 0
  order by part.question desc
  limit 1
) hit
where t.session_id = any($1::text[]) and t.finished_at is not null
  and s.last_sequence > s.removed_through
  and not m.automated and t.undone_by is null
-- A move changes when a turn opens, not when its message arrived.
order by t.created_at desc, t.session_id desc, coalesce(m.position, m.sequence) desc
limit 20;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
