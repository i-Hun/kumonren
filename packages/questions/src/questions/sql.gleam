//// This module contains the code to run the sql queries defined in
//// `./src/questions/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// Stores a question once. The same call at the same moment waits here and then
/// inserts nothing; the caller compares it with the stored row.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_question(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: List(String),
  arg_5: String,
  arg_6: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Stores a question once. The same call at the same moment waits here and then
-- inserts nothing; the caller compares it with the stored row.
insert into questions.question (
  question_id,
  turn_id,
  text,
  options,
  fallback,
  expires_at
)
values (
  $1, $2, $3, $4, $5,
  clock_timestamp() + $6::int * interval '1 second'
)
on conflict (question_id) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.int(arg_6))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The questions of these turns and their answers.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn erase_questions(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The questions of these turns and their answers.
delete from questions.question where turn_id = any($1::text[]);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lapsed_questions` query
/// defined in `./src/questions/sql/lapsed_questions.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LapsedQuestionsRow {
  LapsedQuestionsRow(turn_id: String, text: String, fallback: String)
}

/// The questions for which these turns heard that nobody answered, oldest first.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lapsed_questions(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(LapsedQuestionsRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use text <- decode.field(1, decode.string)
    use fallback <- decode.field(2, decode.string)
    decode.success(LapsedQuestionsRow(turn_id:, text:, fallback:))
  }

  "-- The questions for which these turns heard that nobody answered, oldest first.
select turn_id, text, fallback
from questions.question
where turn_id = any($1::text[]) and lapsed_at is not null
order by created_at, question_id;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_question` query
/// defined in `./src/questions/sql/lock_question.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockQuestionRow {
  LockQuestionRow(question_id: String)
}

/// The row lock orders an answer and the end of the wait. Nothing else is read
/// here: this statement may read the clock before it waits for the lock.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_question(
  db: pog.Connection,
  question_id: String,
) -> Result(pog.Returned(LockQuestionRow), pog.QueryError) {
  let decoder = {
    use question_id <- decode.field(0, decode.string)
    decode.success(LockQuestionRow(question_id:))
  }

  "-- The row lock orders an answer and the end of the wait. Nothing else is read
-- here: this statement may read the clock before it waits for the lock.
select question_id
from questions.question
where question_id = $1
for update;
"
  |> pog.query
  |> pog.parameter(pog.text(question_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Changes a row only the first time.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn mark_lapsed(
  db: pog.Connection,
  question_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Changes a row only the first time.
update questions.question
set lapsed_at = clock_timestamp()
where question_id = $1 and lapsed_at is null;
"
  |> pog.query
  |> pog.parameter(pog.text(question_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `open_question` query
/// defined in `./src/questions/sql/open_question.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type OpenQuestionRow {
  OpenQuestionRow(question_id: String)
}

/// The newest question of the turn that still takes an answer.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn open_question(
  db: pog.Connection,
  turn_id: String,
) -> Result(pog.Returned(OpenQuestionRow), pog.QueryError) {
  let decoder = {
    use question_id <- decode.field(0, decode.string)
    decode.success(OpenQuestionRow(question_id:))
  }

  "-- The newest question of the turn that still takes an answer.
select question_id
from questions.question
where turn_id = $1 and answer is null and expires_at > clock_timestamp()
order by created_at desc
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(turn_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `open_questions` query
/// defined in `./src/questions/sql/open_questions.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type OpenQuestionsRow {
  OpenQuestionsRow(turn_id: String, question_id: String, text: String)
}

/// The newest question of each of these turns that still takes an answer.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn open_questions(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(OpenQuestionsRow), pog.QueryError) {
  let decoder = {
    use turn_id <- decode.field(0, decode.string)
    use question_id <- decode.field(1, decode.string)
    use text <- decode.field(2, decode.string)
    decode.success(OpenQuestionsRow(turn_id:, question_id:, text:))
  }

  "-- The newest question of each of these turns that still takes an answer.
select distinct on (turn_id) turn_id, question_id, text
from questions.question
where turn_id = any($1::text[])
  and answer is null
  and expires_at > clock_timestamp()
order by turn_id, created_at desc;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_question` query
/// defined in `./src/questions/sql/read_question.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadQuestionRow {
  ReadQuestionRow(
    question_id: String,
    turn_id: String,
    text: String,
    options: List(String),
    fallback: String,
    answer: Option(String),
    expires_at: String,
    expired: Bool,
  )
}

/// After a lock this is its own statement, so that the answer and the clock are
/// read when the wait is over.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_question(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(ReadQuestionRow), pog.QueryError) {
  let decoder = {
    use question_id <- decode.field(0, decode.string)
    use turn_id <- decode.field(1, decode.string)
    use text <- decode.field(2, decode.string)
    use options <- decode.field(3, decode.list(decode.string))
    use fallback <- decode.field(4, decode.string)
    use answer <- decode.field(5, decode.optional(decode.string))
    use expires_at <- decode.field(6, decode.string)
    use expired <- decode.field(7, decode.bool)
    decode.success(ReadQuestionRow(
      question_id:,
      turn_id:,
      text:,
      options:,
      fallback:,
      answer:,
      expires_at:,
      expired:,
    ))
  }

  "-- After a lock this is its own statement, so that the answer and the clock are
-- read when the wait is over.
select
  question_id,
  turn_id,
  text,
  options,
  fallback,
  answer,
  to_char(expires_at at time zone 'utc', 'YYYY-MM-DD\"T\"HH24:MI:SS.US\"Z\"')
    as expires_at,
  expires_at <= clock_timestamp() as expired
from questions.question
where question_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `store_answer` query
/// defined in `./src/questions/sql/store_answer.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn store_answer(
  db: pog.Connection,
  question_id: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update questions.question
set answer = $2, answered_at = clock_timestamp()
where question_id = $1 and answer is null;
"
  |> pog.query
  |> pog.parameter(pog.text(question_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
