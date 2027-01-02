//// This module contains the code to run the sql queries defined in
//// `./src/people/grants/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/option.{type Option}
import pog

/// Runs the `allow_grant` query
/// defined in `./src/people/grants/sql/allow_grant.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn allow_grant(
  db: pog.Connection,
  person_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from people.background_grant where person_id = $1 and sealed is null;
"
  |> pog.query
  |> pog.parameter(pog.text(person_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `give_grant` query
/// defined in `./src/people/grants/sql/give_grant.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type GiveGrantRow {
  GiveGrantRow(given: Bool)
}

/// Neither a waiting or disabled person nor one who withdrew it. The second check is for a
/// withdrawal at the same moment.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn give_grant(
  db: pog.Connection,
  id: String,
  arg_2: BitArray,
) -> Result(pog.Returned(GiveGrantRow), pog.QueryError) {
  let decoder = {
    use given <- decode.field(0, decode.bool)
    decode.success(GiveGrantRow(given:))
  }

  "-- Neither a waiting or disabled person nor one who withdrew it. The second check is for a
-- withdrawal at the same moment.
with vouched as (
  update people.person
  set confirmed_at = clock_timestamp()
  where id = $1
    and disabled_at is null
    and admitted_at is not null
    and not exists (
      select 1 from people.background_grant
      where person_id = $1 and sealed is null
    )
  returning id
)
insert into people.background_grant as g (person_id, sealed)
select id, $2::bytea from vouched
on conflict (person_id) do update
set
  sealed = excluded.sealed,
  asking_since = null,
  silent_at = null,
  granted_at = clock_timestamp()
where g.sealed is not null
returning true as given;
"
  |> pog.query
  |> pog.parameter(pog.text(id))
  |> pog.parameter(pog.bytea(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `is_current` query
/// defined in `./src/people/grants/sql/is_current.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type IsCurrentRow {
  IsCurrentRow(current: Bool)
}

/// Runs the `is_current` query
/// defined in `./src/people/grants/sql/is_current.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn is_current(
  db: pog.Connection,
  person_id: String,
  arg_2: BitArray,
) -> Result(pog.Returned(IsCurrentRow), pog.QueryError) {
  let decoder = {
    use current <- decode.field(0, decode.bool)
    decode.success(IsCurrentRow(current:))
  }

  "select true as current
from people.background_grant
where person_id = $1 and sealed = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(person_id))
  |> pog.parameter(pog.bytea(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// `asking_since` stays: nobody asks about this person again for a while.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn keep_silence(
  db: pog.Connection,
  person_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- `asking_since` stays: nobody asks about this person again for a while.
update people.background_grant
set silent_at = clock_timestamp()
where person_id = $1 and sealed is not null and asking_since is not null;
"
  |> pog.query
  |> pog.parameter(pog.text(person_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_person` query
/// defined in `./src/people/grants/sql/lock_person.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockPersonRow {
  LockPersonRow(closed: Bool)
}

/// Everybody who writes a grant and a person locks the person first.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_person(
  db: pog.Connection,
  id: String,
) -> Result(pog.Returned(LockPersonRow), pog.QueryError) {
  let decoder = {
    use closed <- decode.field(0, decode.bool)
    decode.success(LockPersonRow(closed:))
  }

  "-- Everybody who writes a grant and a person locks the person first.
select disabled_at is not null or admitted_at is null as closed
from people.person
where id = $1
for update;
"
  |> pog.query
  |> pog.parameter(pog.text(id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Only the grant that was asked about: not one that the person withdrew or gave
/// anew meanwhile.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lose_grant(
  db: pog.Connection,
  person_id: String,
  arg_2: BitArray,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Only the grant that was asked about: not one that the person withdrew or gave
-- anew meanwhile.
delete from people.background_grant where person_id = $1 and sealed = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(person_id))
  |> pog.parameter(pog.bytea(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The next request of each open browser asks the provider: none may live on a
/// word from before the question that was refused.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn question_sessions(
  db: pog.Connection,
  s_person_id: String,
  arg_2: Float,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The next request of each open browser asks the provider: none may live on a
-- word from before the question that was refused.
update people.browser_session s
set confirmed_at = least(
  s.confirmed_at,
  clock_timestamp() - make_interval(secs => $2)
)
from people.background_grant g
where s.person_id = $1
  and g.person_id = s.person_id
  and s.confirmed_at < g.asking_since;
"
  |> pog.query
  |> pog.parameter(pog.text(s_person_id))
  |> pog.parameter(pog.float(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `read_grant` query
/// defined in `./src/people/grants/sql/read_grant.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReadGrantRow {
  ReadGrantRow(sealed: Option(BitArray))
}

/// Runs the `read_grant` query
/// defined in `./src/people/grants/sql/read_grant.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn read_grant(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(ReadGrantRow), pog.QueryError) {
  let decoder = {
    use sealed <- decode.field(0, decode.optional(decode.bit_array))
    decode.success(ReadGrantRow(sealed:))
  }

  "select sealed
from people.background_grant
where person_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Nothing was asked, so the next caller may try at once.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn release_turn(
  db: pog.Connection,
  person_id: String,
  arg_2: BitArray,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Nothing was asked, so the next caller may try at once.
update people.background_grant
set asking_since = null
where person_id = $1 and sealed = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(person_id))
  |> pog.parameter(pog.bytea(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `renew_grant` query
/// defined in `./src/people/grants/sql/renew_grant.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type RenewGrantRow {
  RenewGrantRow(renewed: Bool)
}

/// Only the grant that was asked about: nothing when the person withdrew it or a
/// newer one came while the provider was asked.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn renew_grant(
  db: pog.Connection,
  person_id: String,
  arg_2: BitArray,
  sealed: BitArray,
) -> Result(pog.Returned(RenewGrantRow), pog.QueryError) {
  let decoder = {
    use renewed <- decode.field(0, decode.bool)
    decode.success(RenewGrantRow(renewed:))
  }

  "-- Only the grant that was asked about: nothing when the person withdrew it or a
-- newer one came while the provider was asked.
update people.background_grant
set sealed = $2, asking_since = null, silent_at = null
where person_id = $1 and sealed = $3
returning true as renewed;
"
  |> pog.query
  |> pog.parameter(pog.text(person_id))
  |> pog.parameter(pog.bytea(arg_2))
  |> pog.parameter(pog.bytea(sealed))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `take_turn` query
/// defined in `./src/people/grants/sql/take_turn.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TakeTurnRow {
  TakeTurnRow(sealed: Option(BitArray))
}

/// One statement takes the turn and gives the token: one that was read before the
/// turn may have been replaced since. The lock of the person makes callers wait
/// for each other, so the next one sees what this one wrote.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn take_turn(
  db: pog.Connection,
  id: String,
  arg_2: Float,
  arg_3: Float,
  arg_4: Float,
) -> Result(pog.Returned(TakeTurnRow), pog.QueryError) {
  let decoder = {
    use sealed <- decode.field(0, decode.optional(decode.bit_array))
    decode.success(TakeTurnRow(sealed:))
  }

  "-- One statement takes the turn and gives the token: one that was read before the
-- turn may have been replaced since. The lock of the person makes callers wait
-- for each other, so the next one sees what this one wrote.
with stale as (
  select id, issuer
  from people.person
  where id = $1
    and disabled_at is null
    and admitted_at is not null
    and (
      confirmed_at is null
      or confirmed_at < clock_timestamp() - make_interval(secs => $2)
    )
  for update
)
update people.background_grant g
set asking_since = clock_timestamp()
from stale
where g.person_id = stale.id
  and g.sealed is not null
  and (
    g.asking_since is null
    or g.asking_since < clock_timestamp() - make_interval(secs => $3)
  )
  -- A provider that is silent says nothing about the others.
  and not exists (
    select 1
    from people.background_grant other
    join people.person p on p.id = other.person_id
    where p.issuer = stale.issuer
      and other.silent_at > clock_timestamp() - make_interval(secs => $4)
  )
returning g.sealed;
"
  |> pog.query
  |> pog.parameter(pog.text(id))
  |> pog.parameter(pog.float(arg_2))
  |> pog.parameter(pog.float(arg_3))
  |> pog.parameter(pog.float(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Not a word that the provider gave after it was asked with the grant.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn take_word(
  db: pog.Connection,
  p_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Not a word that the provider gave after it was asked with the grant.
update people.person p
set confirmed_at = null
from people.background_grant g
where p.id = $1
  and g.person_id = p.id
  and p.confirmed_at < g.asking_since;
"
  |> pog.query
  |> pog.parameter(pog.text(p_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `try_lock_person` query
/// defined in `./src/people/grants/sql/try_lock_person.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TryLockPersonRow {
  TryLockPersonRow(id: String)
}

/// The same person row as lock_person, without waiting behind a writer.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn try_lock_person(
  db: pog.Connection,
  id: String,
) -> Result(pog.Returned(TryLockPersonRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    decode.success(TryLockPersonRow(id:))
  }

  "-- The same person row as lock_person, without waiting behind a writer.
select id from people.person where id = $1 for share nowait;
"
  |> pog.query
  |> pog.parameter(pog.text(id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `vouch` query
/// defined in `./src/people/grants/sql/vouch.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn vouch(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update people.person set confirmed_at = clock_timestamp() where id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `was_silent` query
/// defined in `./src/people/grants/sql/was_silent.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type WasSilentRow {
  WasSilentRow(silent: Bool)
}

/// Why a turn was refused: true when the provider gave no answer to the last
/// question about this person, or the same provider none to one about somebody
/// else a moment ago. The clock is the one that wrote both times.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn was_silent(
  db: pog.Connection,
  asked_id: String,
  arg_2: Float,
) -> Result(pog.Returned(WasSilentRow), pog.QueryError) {
  let decoder = {
    use silent <- decode.field(0, decode.bool)
    decode.success(WasSilentRow(silent:))
  }

  "-- Why a turn was refused: true when the provider gave no answer to the last
-- question about this person, or the same provider none to one about somebody
-- else a moment ago. The clock is the one that wrote both times.
select
  exists (
    select 1
    from people.person asked
    join people.person other on other.issuer = asked.issuer
    join people.background_grant g on g.person_id = other.id
    where asked.id = $1
      and g.silent_at > clock_timestamp() - make_interval(secs => $2)
  )
  or exists (
    select 1 from people.background_grant
    where person_id = $1 and silent_at >= asking_since
  ) as silent;
"
  |> pog.query
  |> pog.parameter(pog.text(asked_id))
  |> pog.parameter(pog.float(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// The row stays without a token, so that no sign-in asks for a new one.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn withdraw_grant(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The row stays without a token, so that no sign-in asks for a new one.
insert into people.background_grant as g (person_id, sealed)
values ($1, null)
on conflict (person_id) do update
set sealed = null, asking_since = null, silent_at = null;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
