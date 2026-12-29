//// This module contains the code to run the sql queries defined in
//// `./src/autonomy/read/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `conversation` query
/// defined in `./src/autonomy/read/sql/conversation.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ConversationRow {
  ConversationRow(mode: String, quote: String)
}

/// Runs the `conversation` query
/// defined in `./src/autonomy/read/sql/conversation.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn conversation(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(ConversationRow), pog.QueryError) {
  let decoder = {
    use mode <- decode.field(0, decode.string)
    use quote <- decode.field(1, decode.string)
    decode.success(ConversationRow(mode:, quote:))
  }

  "select mode, coalesce(quote, '') as quote
from autonomy.conversation
where session_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `conversations` query
/// defined in `./src/autonomy/read/sql/conversations.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ConversationsRow {
  ConversationsRow(session_id: String, mode: String, quote: String)
}

/// Runs the `conversations` query
/// defined in `./src/autonomy/read/sql/conversations.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn conversations(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(ConversationsRow), pog.QueryError) {
  let decoder = {
    use session_id <- decode.field(0, decode.string)
    use mode <- decode.field(1, decode.string)
    use quote <- decode.field(2, decode.string)
    decode.success(ConversationsRow(session_id:, mode:, quote:))
  }

  "select session_id, mode, coalesce(quote, '') as quote
from autonomy.conversation
where session_id = any($1::text[]);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `settings` query
/// defined in `./src/autonomy/read/sql/settings.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SettingsRow {
  SettingsRow(kind: String, name: String, value: String)
}

/// Everything of one person in one look: the mode, the differences, the tools.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn settings(
  db: pog.Connection,
  person: String,
) -> Result(pog.Returned(SettingsRow), pog.QueryError) {
  let decoder = {
    use kind <- decode.field(0, decode.string)
    use name <- decode.field(1, decode.string)
    use value <- decode.field(2, decode.string)
    decode.success(SettingsRow(kind:, name:, value:))
  }

  "-- Everything of one person in one look: the mode, the differences, the tools.
select 'mode' as kind, '' as name, mode as value
from autonomy.person
where person = $1 and mode is not null
union all
select 'aspect', aspect, value
from autonomy.difference
where person = $1
union all
select 'tool', tool, value
from autonomy.tool_rule
where person = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(person))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `settings_for_people` query
/// defined in `./src/autonomy/read/sql/settings_for_people.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SettingsForPeopleRow {
  SettingsForPeopleRow(
    person: String,
    kind: String,
    name: String,
    value: String,
  )
}

/// One snapshot of the personal settings needed by the operator.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn settings_for_people(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(SettingsForPeopleRow), pog.QueryError) {
  let decoder = {
    use person <- decode.field(0, decode.string)
    use kind <- decode.field(1, decode.string)
    use name <- decode.field(2, decode.string)
    use value <- decode.field(3, decode.string)
    decode.success(SettingsForPeopleRow(person:, kind:, name:, value:))
  }

  "-- One snapshot of the personal settings needed by the operator.
select person, 'mode' as kind, '' as name, mode as value
from autonomy.person where person = any($1::text[]) and mode is not null
union all
select person, 'aspect', aspect, value
from autonomy.difference where person = any($1::text[])
union all
select person, 'tool', tool, value
from autonomy.tool_rule where person = any($1::text[]);
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `words_state` query
/// defined in `./src/autonomy/read/sql/words_state.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type WordsStateRow {
  WordsStateRow(used_sequence: Int, web_at: Int)
}

/// The last message that set a mode here, and the last change in the web UI that
/// counts here, in microseconds since 1970. 0 is none.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn words_state(
  db: pog.Connection,
  person: String,
  arg_2: String,
) -> Result(pog.Returned(WordsStateRow), pog.QueryError) {
  let decoder = {
    use used_sequence <- decode.field(0, decode.int)
    use web_at <- decode.field(1, decode.int)
    decode.success(WordsStateRow(used_sequence:, web_at:))
  }

  "-- The last message that set a mode here, and the last change in the web UI that
-- counts here, in microseconds since 1970. 0 is none.
select
  coalesce(max(used_sequence) filter (where session_id = $2), 0)::bigint as used_sequence,
  coalesce(max((extract(epoch from web_at) * 1000000)::bigint), 0)::bigint as web_at
from autonomy.change
where person = $1 and session_id in ($2, '');
"
  |> pog.query
  |> pog.parameter(pog.text(person))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
