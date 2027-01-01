//// This module contains the code to run the sql queries defined in
//// `./src/sessions/activity/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// A row you get from running the `corrections` query
/// defined in `./src/sessions/activity/sql/corrections.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CorrectionsRow {
  CorrectionsRow(session_id: String, sequence: Int)
}

/// Every automated message that has joined this turn, read or not.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn corrections(
  db: pog.Connection,
  target_turn_id: String,
) -> Result(pog.Returned(CorrectionsRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    use sequence <- decode.field(1, decode.int)
    decode.success(CorrectionsRow(session_id:, sequence:))
  }

  "-- Every automated message that has joined this turn, read or not.
select session_id, sequence from sessions.message
where target_turn_id = $1 and automated;
"
  |> pog.query
  |> pog.parameter(pog.text(target_turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `interactive` query
/// defined in `./src/sessions/activity/sql/interactive.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type InteractiveRow {
  InteractiveRow(interactive: Bool)
}

/// Require an opening and check every correction, including unread ones.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn interactive(
  db: pog.Connection,
  t_urn_id: String,
) -> Result(pog.Returned(InteractiveRow), pog.QueryError) {
  let decoder = {
    use interactive <- decode.field(0, decode.bool)
    decode.success(InteractiveRow(interactive:))
  }

  "-- Require an opening and check every correction, including unread ones.
select exists (
  select 1 from sessions.turn t
  join sessions.message m on m.session_id = t.session_id and m.sequence = t.message_sequence
  where t.turn_id = $1 and not m.automated
    and not exists (
      select 1 from sessions.message c where c.target_turn_id = t.turn_id and c.automated
    )
) as interactive;
"
  |> pog.query
  |> pog.parameter(pog.text(t_urn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `latest_input` query
/// defined in `./src/sessions/activity/sql/latest_input.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LatestInputRow {
  LatestInputRow(personal_author: Option(String), body: String, in_turn: Bool)
}

/// Select the newest sequence even if its receipt is untrusted, queued,
/// cancelled or erased. An older authorization must not be revived.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn latest_input(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(LatestInputRow), pog.QueryError) {
  let decoder = {
    use personal_author <- decode.field(0, decode.optional(decode.string))
    use body <- decode.field(1, decode.string)
    use in_turn <- decode.field(2, decode.bool)
    decode.success(LatestInputRow(personal_author:, body:, in_turn:))
  }

  "-- Select the newest sequence even if its receipt is untrusted, queued,
-- cancelled or erased. An older authorization must not be revived.
select m.personal_author,
  coalesce(convert_from(substring(convert_to(m.body, 'UTF8'),
    1, m.personal_input_bytes), 'UTF8'), '') as body,
  -- A receipt without a correction target belongs only to its unique opening
  -- (`turn_once_per_message`). A correction's original target is immutable.
  coalesce((case when m.personal_target_turn is null then m.sequence = t.message_sequence
    else m.personal_target_turn = t.turn_id and m.target_turn_id = t.turn_id end)
    and m.delivery <> 'cancelled' and t.undone_by is null, false) as in_turn
from sessions.turn t
join sessions.session s on s.session_id = t.session_id
join sessions.message m on m.session_id = s.session_id and m.sequence = s.last_sequence
where t.turn_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `latest_person_message` query
/// defined in `./src/sessions/activity/sql/latest_person_message.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LatestPersonMessageRow {
  LatestPersonMessageRow(
    sequence: Int,
    body: String,
    written_at: Int,
    in_turn: Bool,
    automated_input: Bool,
  )
}

/// The latest message that the person of this turn's conversation typed, when it
/// was written in microseconds since 1970, whether this turn has it, and whether
/// the conversation has had a message that no person typed.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn latest_person_message(
  db: pog.Connection,
  t_urn_id: String,
) -> Result(pog.Returned(LatestPersonMessageRow), pog.QueryError) {
  let decoder = {
    use sequence <- decode.field(0, decode.int)
    use body <- decode.field(1, decode.string)
    use written_at <- decode.field(2, decode.int)
    use in_turn <- decode.field(3, decode.bool)
    use automated_input <- decode.field(4, decode.bool)
    decode.success(LatestPersonMessageRow(
      sequence:,
      body:,
      written_at:,
      in_turn:,
      automated_input:,
    ))
  }

  "-- The latest message that the person of this turn's conversation typed, when it
-- was written in microseconds since 1970, whether this turn has it, and whether
-- the conversation has had a message that no person typed.
select m.sequence, m.body,
  (extract(epoch from m.created_at) * 1000000)::bigint as written_at,
  coalesce(m.sequence = t.message_sequence or m.target_turn_id = t.turn_id, false)
    as in_turn,
  exists (
    select 1 from sessions.message a
    where a.session_id = t.session_id and a.automated
  ) as automated_input
from sessions.turn t
join sessions.message m on m.session_id = t.session_id and not m.automated
where t.turn_id = $1
order by m.sequence desc
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(t_urn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `mark_personal_chat` query
/// defined in `./src/sessions/activity/sql/mark_personal_chat.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type MarkPersonalChatRow {
  MarkPersonalChatRow(sequence: Int)
}

/// Called for a newly accepted message only, before its inbox commit.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn mark_personal_chat(
  db: pog.Connection,
  session_id: String,
  sequence: Int,
  arg_3: String,
  arg_4: Int,
) -> Result(pog.Returned(MarkPersonalChatRow), pog.QueryError) {
  let decoder = {
    use sequence <- decode.field(0, decode.int)
    decode.success(MarkPersonalChatRow(sequence:))
  }

  "-- Called for a newly accepted message only, before its inbox commit.
update sessions.message
set personal_author = $3, personal_input_bytes = $4, personal_target_turn = target_turn_id
where session_id = $1 and sequence = $2 and personal_author is null
returning sequence;
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.parameter(pog.int(sequence))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.int(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Writes only when the mark differs.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn mark_seen(
  db: pog.Connection,
  session_id: String,
  seen_mark: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Writes only when the mark differs.
update sessions.session
set seen_mark = $2
where session_id = $1 and seen_mark is distinct from $2;
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.parameter(pog.text(seen_mark))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `person_in_turn` query
/// defined in `./src/sessions/activity/sql/person_in_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type PersonInTurnRow {
  PersonInTurnRow(present: Bool)
}

/// Whether a person wrote the opening or any correction of this turn.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn person_in_turn(
  db: pog.Connection,
  t_urn_id: String,
) -> Result(pog.Returned(PersonInTurnRow), pog.QueryError) {
  let decoder = {
    use present <- decode.field(0, decode.bool)
    decode.success(PersonInTurnRow(present:))
  }

  "-- Whether a person wrote the opening or any correction of this turn.
select exists (
  select 1 from sessions.turn t
  join sessions.message m on m.session_id = t.session_id
    and (m.sequence = t.message_sequence or m.target_turn_id = t.turn_id)
  where t.turn_id = $1 and not m.automated
) as present;
"
  |> pog.query
  |> pog.parameter(pog.text(t_urn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `personal_opening` query
/// defined in `./src/sessions/activity/sql/personal_opening.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type PersonalOpeningRow {
  PersonalOpeningRow(body: String)
}

/// Use the immutable opening, not the latest receipt. A requeued correction
/// retains its original target; attached files make the body longer.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn personal_opening(
  db: pog.Connection,
  t_urn_id: String,
  m_personal_author: String,
) -> Result(pog.Returned(PersonalOpeningRow), pog.QueryError) {
  let decoder = {
    use body <- decode.field(0, decode.string)
    decode.success(PersonalOpeningRow(body:))
  }

  "-- Use the immutable opening, not the latest receipt. A requeued correction
-- retains its original target; attached files make the body longer.
select m.body
from sessions.turn t
join sessions.message m on m.session_id = t.session_id and m.sequence = t.message_sequence
where t.turn_id = $1 and m.personal_author = $2
  and m.personal_target_turn is null
  and m.personal_input_bytes = octet_length(m.body)
  and not m.automated and not m.turn_only
  and m.delivery <> 'cancelled' and t.undone_by is null;
"
  |> pog.query
  |> pog.parameter(pog.text(t_urn_id))
  |> pog.parameter(pog.text(m_personal_author))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_activity` query
/// defined in `./src/sessions/activity/sql/read_activity.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadActivityRow {
  ReadActivityRow(
    session_id: String,
    seen_mark: Option(String),
    turn_id: String,
    state: String,
    stop_requested: Bool,
    waiting: Bool,
  )
}

/// Every turn of these sessions in the order of its message, with the mark of
/// what the person has seen. A session without a turn has no row.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_activity(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(ReadActivityRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    use seen_mark <- decode.field(1, decode.optional(decode.string))
    use turn_id <- decode.field(2, decode.string)
    use state <- decode.field(3, decode.string)
    use stop_requested <- decode.field(4, decode.bool)
    use waiting <- decode.field(5, decode.bool)
    decode.success(ReadActivityRow(
      session_id:,
      seen_mark:,
      turn_id:,
      state:,
      stop_requested:,
      waiting:,
    ))
  }

  "-- Every turn of these sessions in the order of its message, with the mark of
-- what the person has seen. A session without a turn has no row.
select
  s.session_id,
  s.seen_mark,
  t.turn_id,
  t.state,
  t.stop_requested_at is not null as stop_requested,
  coalesce(t.waiting_until > clock_timestamp(), false) as waiting
from sessions.session s
join sessions.turn t on t.session_id = s.session_id
join sessions.message m
  on m.session_id = t.session_id and m.sequence = t.message_sequence
where s.session_id = any($1::text[])
order by s.session_id, coalesce(m.position, m.sequence);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `received` query
/// defined in `./src/sessions/activity/sql/received.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReceivedRow {
  ReceivedRow(sequence: Int)
}

/// The sequence of the message stored under this request key, if any.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn received(
  db: pog.Connection,
  session_id: String,
  arg_2: String,
) -> Result(pog.Returned(ReceivedRow), pog.QueryError) {
  let decoder = {
    use sequence <- decode.field(0, decode.int)
    decode.success(ReceivedRow(sequence:))
  }

  "-- The sequence of the message stored under this request key, if any.
select sequence from sessions.message where session_id = $1 and request_key = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(session_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `turn_messages` query
/// defined in `./src/sessions/activity/sql/turn_messages.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TurnMessagesRow {
  TurnMessagesRow(turn_id: String, sequence: Int, automated: Bool, opens: Bool)
}

/// The turn that this message opened or that took it in: the message that opened
/// it and those it took in, in the order sent.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn turn_messages(
  db: pog.Connection,
  m_session_id: String,
  m_sequence: Int,
) -> Result(pog.Returned(TurnMessagesRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use sequence <- decode.field(1, decode.int)
    use automated <- decode.field(2, decode.bool)
    use opens <- decode.field(3, decode.bool)
    decode.success(TurnMessagesRow(turn_id:, sequence:, automated:, opens:))
  }

  "-- The turn that this message opened or that took it in: the message that opened
-- it and those it took in, in the order sent.
with found as (
  select coalesce(t.turn_id, m.target_turn_id) as turn_id
  from sessions.message m
  left join sessions.turn t
    on t.session_id = m.session_id and t.message_sequence = m.sequence
  where m.session_id = $1 and m.sequence = $2
)
select t.turn_id, m.sequence, m.automated,
       m.sequence = t.message_sequence as opens
from found
join sessions.turn t on t.turn_id = found.turn_id
join sessions.message m on m.session_id = t.session_id
  and (m.sequence = t.message_sequence or m.target_turn_id = t.turn_id)
where not m.turn_only
order by m.sequence;
"
  |> pog.query
  |> pog.parameter(pog.text(m_session_id))
  |> pog.parameter(pog.int(m_sequence))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `turn_phases` query
/// defined in `./src/sessions/activity/sql/turn_phases.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TurnPhasesRow {
  TurnPhasesRow(
    turn_id: String,
    state: String,
    stop_requested: Bool,
    waiting: Bool,
  )
}

/// What each of these turns is now, without a message or an answer.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn turn_phases(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(TurnPhasesRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use state <- decode.field(1, decode.string)
    use stop_requested <- decode.field(2, decode.bool)
    use waiting <- decode.field(3, decode.bool)
    decode.success(TurnPhasesRow(turn_id:, state:, stop_requested:, waiting:))
  }

  "-- What each of these turns is now, without a message or an answer.
select
  turn_id,
  state,
  stop_requested_at is not null as stop_requested,
  coalesce(waiting_until > clock_timestamp(), false) as waiting
from sessions.turn
where turn_id = any($1::text[]);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `turn_seconds` query
/// defined in `./src/sessions/activity/sql/turn_seconds.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TurnSecondsRow {
  TurnSecondsRow(turn_id: String, seconds: Int)
}

/// How long each turn has taken: until its end, or until now while it is open.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn turn_seconds(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(TurnSecondsRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use seconds <- decode.field(1, decode.int)
    decode.success(TurnSecondsRow(turn_id:, seconds:))
  }

  "-- How long each turn has taken: until its end, or until now while it is open.
select
  turn_id,
  greatest(floor(extract(epoch from
    coalesce(finished_at, clock_timestamp()) - created_at)), 0)::bigint as seconds
from sessions.turn
where turn_id = any($1::text[]);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
