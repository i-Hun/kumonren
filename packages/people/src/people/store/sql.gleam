//// This module contains the code to run the sql queries defined in
//// `./src/people/store/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import gleam/time/timestamp.{type Timestamp}
import pog

/// An empty refresh token means that the provider gave none.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_session(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: BitArray,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- An empty refresh token means that the provider gave none.
insert into people.browser_session (id, person_id, refresh_token)
values ($1, $2, nullif($3::bytea, ''::bytea));
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.bytea(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `ask_provider` query
/// defined in `./src/people/store/sql/ask_provider.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AskProviderRow {
  AskProviderRow(mine: Bool)
}

/// One request at a time asks. One that died leaves the turn to the next after
/// $2 seconds, longer than any call to the provider lasts. A session that was
/// confirmed meanwhile needs no question.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn ask_provider(
  db: pog.Connection,
  id: String,
  arg_2: Float,
  arg_3: Float,
) -> Result(pog.Returned(AskProviderRow), pog.QueryError) {
  let decoder = {
    use mine <- decode.field(0, decode.bool)
    decode.success(AskProviderRow(mine:))
  }

  "-- One request at a time asks. One that died leaves the turn to the next after
-- $2 seconds, longer than any call to the provider lasts. A session that was
-- confirmed meanwhile needs no question.
update people.browser_session
set asking_since = clock_timestamp()
where id = $1
  and confirmed_at < clock_timestamp() - make_interval(secs => $3)
  and (
    asking_since is null
    or asking_since < clock_timestamp() - make_interval(secs => $2)
  )
returning true as mine;
"
  |> pog.query
  |> pog.parameter(pog.text(id))
  |> pog.parameter(pog.float(arg_2))
  |> pog.parameter(pog.float(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `bind_recovery` query
/// defined in `./src/people/store/sql/bind_recovery.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type BindRecoveryRow {
  BindRecoveryRow(id: String)
}

/// Runs the `bind_recovery` query
/// defined in `./src/people/store/sql/bind_recovery.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn bind_recovery(
  db: pog.Connection,
  id: String,
  recovery_grant: Int,
) -> Result(pog.Returned(BindRecoveryRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    decode.success(BindRecoveryRow(id:))
  }

  "update people.browser_session set recovery_grant = $2 where id = $1 returning id;
"
  |> pog.query
  |> pog.parameter(pog.text(id))
  |> pog.parameter(pog.int(recovery_grant))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `confirm_session` query
/// defined in `./src/people/store/sql/confirm_session.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ConfirmSessionRow {
  ConfirmSessionRow(kept: Bool)
}

/// The person comes first, as everywhere: two orders of locks could meet.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn confirm_session(
  db: pog.Connection,
  s_id: String,
  arg_2: BitArray,
  arg_3: String,
  arg_4: Bool,
) -> Result(pog.Returned(ConfirmSessionRow), pog.QueryError) {
  let decoder = {
    use kept <- decode.field(0, decode.bool)
    decode.success(ConfirmSessionRow(kept:))
  }

  "-- The person comes first, as everywhere: two orders of locks could meet.
with vouched as (
  update people.person p
  set
    name = $3,
    confirmed_at = clock_timestamp()
  from people.browser_session s
  where s.id = $1 and p.id = s.person_id
  returning p.id
)
update people.browser_session s
set
  refresh_token = $2,
  confirmed_at = clock_timestamp(),
  -- $4: nobody attended the request, so the person was not seen.
  seen_at = case when $4::boolean then s.seen_at else clock_timestamp() end,
  asking_since = null
from vouched
where s.id = $1 and s.person_id = vouched.id
returning true as kept;
"
  |> pog.query
  |> pog.parameter(pog.text(s_id))
  |> pog.parameter(pog.bytea(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.bool(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `end_other_grants` query
/// defined in `./src/people/store/sql/end_other_grants.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn end_other_grants(
  db: pog.Connection,
  person_id: String,
  arg_2: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from people.browser_session
where person_id = $1 and coalesce(recovery_grant, 0) <> $2;
"
  |> pog.query
  |> pog.parameter(pog.text(person_id))
  |> pog.parameter(pog.int(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `end_session` query
/// defined in `./src/people/store/sql/end_session.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type EndSessionRow {
  EndSessionRow(person_id: String)
}

/// Runs the `end_session` query
/// defined in `./src/people/store/sql/end_session.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn end_session(
  db: pog.Connection,
  id: String,
) -> Result(pog.Returned(EndSessionRow), pog.QueryError) {
  let decoder = {
    use person_id <- decode.field(0, decode.string)
    decode.success(EndSessionRow(person_id:))
  }

  "delete from people.browser_session where id = $1 returning person_id;
"
  |> pog.query
  |> pog.parameter(pog.text(id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `end_sessions_of` query
/// defined in `./src/people/store/sql/end_sessions_of.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn end_sessions_of(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from people.browser_session where person_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_person_id` query
/// defined in `./src/people/store/sql/find_person_id.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindPersonIdRow {
  FindPersonIdRow(id: String)
}

/// Runs the `find_person_id` query
/// defined in `./src/people/store/sql/find_person_id.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_person_id(
  db: pog.Connection,
  issuer: String,
  arg_2: String,
) -> Result(pog.Returned(FindPersonIdRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    decode.success(FindPersonIdRow(id:))
  }

  "select id from people.person where issuer = $1 and subject = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(issuer))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The cookie of an attempt is refused long before that.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn forget_attempts(
  db: pog.Connection,
  arg_1: Float,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The cookie of an attempt is refused long before that.
delete from people.used_attempt
where used_at < clock_timestamp() - make_interval(secs => $1);
"
  |> pog.query
  |> pog.parameter(pog.float(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A person who is let in again gives a new one at sign-in. That they withdrew it
/// stays.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn forget_grant_of(
  db: pog.Connection,
  person_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A person who is let in again gives a new one at sign-in. That they withdrew it
-- stays.
delete from people.background_grant
where person_id = $1 and sealed is not null;
"
  |> pog.query
  |> pog.parameter(pog.text(person_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `forget_sessions` query
/// defined in `./src/people/store/sql/forget_sessions.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ForgetSessionsRow {
  ForgetSessionsRow(person_id: String)
}

/// Sessions that are over and that no request will end any more.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn forget_sessions(
  db: pog.Connection,
  arg_1: Float,
  arg_2: Float,
) -> Result(pog.Returned(ForgetSessionsRow), pog.QueryError) {
  let decoder = {
    use person_id <- decode.field(0, decode.string)
    decode.success(ForgetSessionsRow(person_id:))
  }

  "-- Sessions that are over and that no request will end any more.
delete from people.browser_session
where started_at < clock_timestamp() - make_interval(secs => $1)
  or seen_at < clock_timestamp() - make_interval(secs => $2)
returning person_id;
"
  |> pog.query
  |> pog.parameter(pog.float(arg_1))
  |> pog.parameter(pog.float(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_people` query
/// defined in `./src/people/store/sql/list_people.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListPeopleRow {
  ListPeopleRow(
    id: String,
    issuer: String,
    subject: String,
    name: String,
    disabled: Bool,
    admitted: Bool,
    refused: Bool,
    vouched: Int,
    created_at: Timestamp,
  )
}

/// `vouched` counts from the last word of the provider, and means nothing after it
/// refused the person.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_people(
  db: pog.Connection,
) -> Result(pog.Returned(ListPeopleRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use issuer <- decode.field(1, decode.string)
    use subject <- decode.field(2, decode.string)
    use name <- decode.field(3, decode.string)
    use disabled <- decode.field(4, decode.bool)
    use admitted <- decode.field(5, decode.bool)
    use refused <- decode.field(6, decode.bool)
    use vouched <- decode.field(7, decode.int)
    use created_at <- decode.field(8, pog.timestamp_decoder())
    decode.success(ListPeopleRow(
      id:,
      issuer:,
      subject:,
      name:,
      disabled:,
      admitted:,
      refused:,
      vouched:,
      created_at:,
    ))
  }

  "-- `vouched` counts from the last word of the provider, and means nothing after it
-- refused the person.
select
  id,
  issuer,
  subject,
  name,
  disabled_at is not null as disabled,
  admitted_at is not null as admitted,
  confirmed_at is null as refused,
  coalesce(floor(extract(epoch from clock_timestamp() - confirmed_at))::integer, 0)
    as vouched,
  created_at at time zone 'utc' as created_at
from people.person
order by name, id;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_person_of` query
/// defined in `./src/people/store/sql/lock_person_of.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockPersonOfRow {
  LockPersonOfRow(id: String)
}

/// The person of a session. They stay locked, so of two sessions that end at the
/// same moment one is seen as the last.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_person_of(
  db: pog.Connection,
  s_id: String,
) -> Result(pog.Returned(LockPersonOfRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    decode.success(LockPersonOfRow(id:))
  }

  "-- The person of a session. They stay locked, so of two sessions that end at the
-- same moment one is seen as the last.
select p.id
from people.person p
join people.browser_session s on s.person_id = p.id
where s.id = $1
for update of p;
"
  |> pog.query
  |> pog.parameter(pog.text(s_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_person` query
/// defined in `./src/people/store/sql/read_person.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadPersonRow {
  ReadPersonRow(
    id: String,
    issuer: String,
    subject: String,
    name: String,
    disabled: Bool,
    admitted: Bool,
    refused: Bool,
    vouched: Int,
    created_at: Timestamp,
  )
}

/// `vouched` counts from the last word of the provider, and means nothing after it
/// refused the person.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_person(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(ReadPersonRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use issuer <- decode.field(1, decode.string)
    use subject <- decode.field(2, decode.string)
    use name <- decode.field(3, decode.string)
    use disabled <- decode.field(4, decode.bool)
    use admitted <- decode.field(5, decode.bool)
    use refused <- decode.field(6, decode.bool)
    use vouched <- decode.field(7, decode.int)
    use created_at <- decode.field(8, pog.timestamp_decoder())
    decode.success(ReadPersonRow(
      id:,
      issuer:,
      subject:,
      name:,
      disabled:,
      admitted:,
      refused:,
      vouched:,
      created_at:,
    ))
  }

  "-- `vouched` counts from the last word of the provider, and means nothing after it
-- refused the person.
select
  id,
  issuer,
  subject,
  name,
  disabled_at is not null as disabled,
  admitted_at is not null as admitted,
  confirmed_at is null as refused,
  coalesce(floor(extract(epoch from clock_timestamp() - confirmed_at))::integer, 0)
    as vouched,
  created_at at time zone 'utc' as created_at
from people.person
where id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_recovery` query
/// defined in `./src/people/store/sql/read_recovery.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadRecoveryRow {
  ReadRecoveryRow(recovery_grant: Int)
}

/// 0 where the session began under no grant.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_recovery(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(ReadRecoveryRow), pog.QueryError) {
  let decoder = {
    use recovery_grant <- decode.field(0, decode.int)
    decode.success(ReadRecoveryRow(recovery_grant:))
  }

  "-- 0 where the session began under no grant.
select coalesce(recovery_grant, 0)::integer as recovery_grant
from people.browser_session
where id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_session` query
/// defined in `./src/people/store/sql/read_session.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadSessionRow {
  ReadSessionRow(
    person_id: String,
    issuer: String,
    subject: String,
    name: String,
    disabled: Bool,
    admitted: Bool,
    age: Int,
    idle: Int,
    unconfirmed: Int,
    refresh_token: Option(BitArray),
  )
}

/// Runs the `read_session` query
/// defined in `./src/people/store/sql/read_session.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_session(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(ReadSessionRow), pog.QueryError) {
  let decoder = {
    use person_id <- decode.field(0, decode.string)
    use issuer <- decode.field(1, decode.string)
    use subject <- decode.field(2, decode.string)
    use name <- decode.field(3, decode.string)
    use disabled <- decode.field(4, decode.bool)
    use admitted <- decode.field(5, decode.bool)
    use age <- decode.field(6, decode.int)
    use idle <- decode.field(7, decode.int)
    use unconfirmed <- decode.field(8, decode.int)
    use refresh_token <- decode.field(9, decode.optional(decode.bit_array))
    decode.success(ReadSessionRow(
      person_id:,
      issuer:,
      subject:,
      name:,
      disabled:,
      admitted:,
      age:,
      idle:,
      unconfirmed:,
      refresh_token:,
    ))
  }

  "select
  p.id as person_id,
  p.issuer,
  p.subject,
  p.name,
  p.disabled_at is not null as disabled,
  p.admitted_at is not null as admitted,
  floor(extract(epoch from clock_timestamp() - s.started_at))::integer as age,
  floor(extract(epoch from clock_timestamp() - s.seen_at))::integer as idle,
  floor(extract(epoch from clock_timestamp() - s.confirmed_at))::integer as unconfirmed,
  s.refresh_token
from people.browser_session s
join people.person p on p.id = s.person_id
where s.id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `save_person` query
/// defined in `./src/people/store/sql/save_person.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SavePersonRow {
  SavePersonRow(id: String, name: String, admitted: Bool)
}

/// Locks the person until the session is written, so a person who is being
/// disabled gets none. $5 lets the person in; without it a new one waits, and one
/// who was let in earlier stays.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn save_person(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: Bool,
) -> Result(pog.Returned(SavePersonRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use name <- decode.field(1, decode.string)
    use admitted <- decode.field(2, decode.bool)
    decode.success(SavePersonRow(id:, name:, admitted:))
  }

  "-- Locks the person until the session is written, so a person who is being
-- disabled gets none. $5 lets the person in; without it a new one waits, and one
-- who was let in earlier stays.
insert into people.person (id, issuer, subject, name, confirmed_at, admitted_at)
values (
  $1, $2, $3, $4, clock_timestamp(),
  case when $5 then clock_timestamp() end
)
on conflict (issuer, subject) do update
set
  name = excluded.name,
  confirmed_at = clock_timestamp(),
  admitted_at = coalesce(people.person.admitted_at, excluded.admitted_at)
where people.person.disabled_at is null
returning id, name, admitted_at is not null as admitted;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.bool(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `set_aside` query
/// defined in `./src/people/store/sql/set_aside.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SetAsideRow {
  SetAsideRow(id: String)
}

/// Back to waiting: sessions, grants and keys stay, and are refused while they wait.
/// No row when they wait already, are shut out or unknown.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn set_aside(
  db: pog.Connection,
  id: String,
) -> Result(pog.Returned(SetAsideRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    decode.success(SetAsideRow(id:))
  }

  "-- Back to waiting: sessions, grants and keys stay, and are refused while they wait.
-- No row when they wait already, are shut out or unknown.
update people.person set admitted_at = null
where id = $1 and admitted_at is not null and disabled_at is null
returning id;
"
  |> pog.query
  |> pog.parameter(pog.text(id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `set_disabled` query
/// defined in `./src/people/store/sql/set_disabled.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SetDisabledRow {
  SetDisabledRow(id: String)
}

/// Letting a person in brings back nothing: the provider has to vouch anew. No row
/// when it is so already, or when there is no such person.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn set_disabled(
  db: pog.Connection,
  id: String,
  arg_2: Bool,
) -> Result(pog.Returned(SetDisabledRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    decode.success(SetDisabledRow(id:))
  }

  "-- Letting a person in brings back nothing: the provider has to vouch anew. No row
-- when it is so already, or when there is no such person.
update people.person
set
  disabled_at = case when $2 then clock_timestamp() end,
  admitted_at = case
    when $2 then admitted_at
    else coalesce(admitted_at, clock_timestamp())
  end,
  confirmed_at = null
where id = $1
  and case
    when $2 then disabled_at is null
    else disabled_at is not null or admitted_at is null
  end
returning id;
"
  |> pog.query
  |> pog.parameter(pog.text(id))
  |> pog.parameter(pog.bool(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// An empty $2 leaves the refresh token as it is. Nothing when a newer token came
/// while the provider was asked with $3: then the turn is not this request's.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn stop_asking(
  db: pog.Connection,
  id: String,
  arg_2: BitArray,
  arg_3: BitArray,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- An empty $2 leaves the refresh token as it is. Nothing when a newer token came
-- while the provider was asked with $3: then the turn is not this request's.
update people.browser_session
set
  asking_since = null,
  refresh_token = coalesce(nullif($2::bytea, ''::bytea), refresh_token)
where id = $1 and refresh_token = $3;
"
  |> pog.query
  |> pog.parameter(pog.text(id))
  |> pog.parameter(pog.bytea(arg_2))
  |> pog.parameter(pog.bytea(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `touch_session` query
/// defined in `./src/people/store/sql/touch_session.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn touch_session(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update people.browser_session set seen_at = clock_timestamp() where id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `use_attempt` query
/// defined in `./src/people/store/sql/use_attempt.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type UseAttemptRow {
  UseAttemptRow(first: Bool)
}

/// A second return of the same sign-in finds the row and adds nothing.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn use_attempt(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(UseAttemptRow), pog.QueryError) {
  let decoder = {
    use first <- decode.field(0, decode.bool)
    decode.success(UseAttemptRow(first:))
  }

  "-- A second return of the same sign-in finds the row and adds nothing.
insert into people.used_attempt (id) values ($1)
on conflict (id) do nothing
returning true as first;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The provider refused the person. While another session of theirs lives, it asks
/// for itself.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn withdraw_word(
  db: pog.Connection,
  id: String,
  arg_2: Float,
  arg_3: Float,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The provider refused the person. While another session of theirs lives, it asks
-- for itself.
update people.person
set confirmed_at = null
where id = $1
  and not exists (
    select 1 from people.browser_session
    where person_id = $1
      and started_at > clock_timestamp() - make_interval(secs => $2)
      and seen_at > clock_timestamp() - make_interval(secs => $3)
  );
"
  |> pog.query
  |> pog.parameter(pog.text(id))
  |> pog.parameter(pog.float(arg_2))
  |> pog.parameter(pog.float(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
