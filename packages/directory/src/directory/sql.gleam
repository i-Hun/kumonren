//// This module contains the code to run the sql queries defined in
//// `./src/directory/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// The ids come in one text with a space between two.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_members(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The ids come in one text with a space between two.
insert into directory.membership (group_id, entry_id)
select $1, member from unnest(string_to_array($2, ' ')) as member
on conflict do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `empty_group` query
/// defined in `./src/directory/sql/empty_group.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn empty_group(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from directory.membership where group_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_by_lookup` query
/// defined in `./src/directory/sql/find_by_lookup.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindByLookupRow {
  FindByLookupRow(
    id: String,
    user_name: String,
    external_id: String,
    subject: String,
    name: String,
    active: Bool,
    shut: Bool,
    removed: Bool,
  )
}

/// Also one that was removed.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_by_lookup(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(FindByLookupRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use user_name <- decode.field(1, decode.string)
    use external_id <- decode.field(2, decode.string)
    use subject <- decode.field(3, decode.string)
    use name <- decode.field(4, decode.string)
    use active <- decode.field(5, decode.bool)
    use shut <- decode.field(6, decode.bool)
    use removed <- decode.field(7, decode.bool)
    decode.success(FindByLookupRow(
      id:,
      user_name:,
      external_id:,
      subject:,
      name:,
      active:,
      shut:,
      removed:,
    ))
  }

  "-- Also one that was removed.
select
  id,
  user_name,
  coalesce(external_id, '') as external_id,
  coalesce(subject, '') as subject,
  name,
  active,
  shut,
  removed
from directory.entry
where lookup = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_by_subject` query
/// defined in `./src/directory/sql/find_by_subject.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindBySubjectRow {
  FindBySubjectRow(
    id: String,
    user_name: String,
    external_id: String,
    subject: String,
    name: String,
    active: Bool,
    shut: Bool,
  )
}

/// Who of those that the directory has now signs in as this subject.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_by_subject(
  db: pog.Connection,
  subject: String,
) -> Result(pog.Returned(FindBySubjectRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use user_name <- decode.field(1, decode.string)
    use external_id <- decode.field(2, decode.string)
    use subject <- decode.field(3, decode.string)
    use name <- decode.field(4, decode.string)
    use active <- decode.field(5, decode.bool)
    use shut <- decode.field(6, decode.bool)
    decode.success(FindBySubjectRow(
      id:,
      user_name:,
      external_id:,
      subject:,
      name:,
      active:,
      shut:,
    ))
  }

  "-- Who of those that the directory has now signs in as this subject.
select
  id,
  user_name,
  coalesce(external_id, '') as external_id,
  coalesce(subject, '') as subject,
  name,
  active,
  shut
from directory.entry
where subject = $1 and not removed;
"
  |> pog.query
  |> pog.parameter(pog.text(subject))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_groups` query
/// defined in `./src/directory/sql/find_groups.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindGroupsRow {
  FindGroupsRow(id: String, name: String, external_id: String, members: String)
}

/// An empty value asks for nothing.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_groups(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(FindGroupsRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use name <- decode.field(1, decode.string)
    use external_id <- decode.field(2, decode.string)
    use members <- decode.field(3, decode.string)
    decode.success(FindGroupsRow(id:, name:, external_id:, members:))
  }

  "-- An empty value asks for nothing.
select
  g.id,
  g.name,
  coalesce(g.external_id, '') as external_id,
  coalesce(string_agg(m.entry_id, ' ' order by m.entry_id), '') as members
from directory.team_group g
left join directory.membership m on m.group_id = g.id
where ($1 = '' or g.id = $1)
  and ($2 = '' or lower(g.name) = lower($2))
  and ($3 = '' or g.external_id = $3)
group by g.id
order by g.created_at, g.id;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `find_users` query
/// defined in `./src/directory/sql/find_users.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type FindUsersRow {
  FindUsersRow(
    id: String,
    user_name: String,
    external_id: String,
    subject: String,
    name: String,
    active: Bool,
    shut: Bool,
  )
}

/// Those that the directory has now. An empty value or list asks for nothing.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn find_users(
  db: pog.Connection,
  arg_1: List(String),
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(FindUsersRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use user_name <- decode.field(1, decode.string)
    use external_id <- decode.field(2, decode.string)
    use subject <- decode.field(3, decode.string)
    use name <- decode.field(4, decode.string)
    use active <- decode.field(5, decode.bool)
    use shut <- decode.field(6, decode.bool)
    decode.success(FindUsersRow(
      id:,
      user_name:,
      external_id:,
      subject:,
      name:,
      active:,
      shut:,
    ))
  }

  "-- Those that the directory has now. An empty value or list asks for nothing.
select
  id,
  user_name,
  coalesce(external_id, '') as external_id,
  coalesce(subject, '') as subject,
  name,
  active,
  shut
from directory.entry
where not removed
  and ($1::text[] = '{}' or id = any($1))
  and ($2 = '' or lower(user_name) = lower($2))
  and ($3 = '' or external_id = $3)
order by created_at, id;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A subject names one person, and the latest sign-in says which.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn forget_subject(
  db: pog.Connection,
  arg_1: String,
  subject: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A subject names one person, and the latest sign-in says which.
update directory.entry set subject = null
where subject = $2 and lookup <> $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(subject))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `group_names` query
/// defined in `./src/directory/sql/group_names.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type GroupNamesRow {
  GroupNamesRow(entry_id: String, name: String)
}

/// The groups of these people, one row for each membership.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn group_names(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(GroupNamesRow), pog.QueryError) {
  let decoder = {
    use entry_id <- decode.field(0, decode.string)
    use name <- decode.field(1, decode.string)
    decode.success(GroupNamesRow(entry_id:, name:))
  }

  "-- The groups of these people, one row for each membership.
select m.entry_id, g.name
from directory.membership m
join directory.team_group g on g.id = m.group_id
where m.entry_id = any($1::text[])
order by m.entry_id, g.name;
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `learn_subject` query
/// defined in `./src/directory/sql/learn_subject.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LearnSubjectRow {
  LearnSubjectRow(before: String)
}

/// Also one that was removed before anybody signed in. No row when it was known
/// already, or the directory does not know the person. `before` is who it meant
/// until now: what the directory decided about them does not pass on.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn learn_subject(
  db: pog.Connection,
  lookup: String,
  arg_2: String,
) -> Result(pog.Returned(LearnSubjectRow), pog.QueryError) {
  let decoder = {
    use before <- decode.field(0, decode.string)
    decode.success(LearnSubjectRow(before:))
  }

  "-- Also one that was removed before anybody signed in. No row when it was known
-- already, or the directory does not know the person. `before` is who it meant
-- until now: what the directory decided about them does not pass on.
update directory.entry as entry
set subject = $2, shut = entry.shut and previous.subject is null
from (
  select id, subject from directory.entry where lookup = $1 for update
) as previous
where entry.id = previous.id and entry.subject is distinct from $2
returning coalesce(previous.subject, '') as before;
"
  |> pog.query
  |> pog.parameter(pog.text(lookup))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `leave_groups` query
/// defined in `./src/directory/sql/leave_groups.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn leave_groups(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from directory.membership where entry_id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_directory` query
/// defined in `./src/directory/sql/lock_directory.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockDirectoryRow {
  LockDirectoryRow(held: Int)
}

/// One change of the copy at a time: a change reads before it writes, and what it
/// reads decides the roles of people.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_directory(
  db: pog.Connection,
) -> Result(pog.Returned(LockDirectoryRow), pog.QueryError) {
  let decoder = {
    use held <- decode.field(0, decode.int)
    decode.success(LockDirectoryRow(held:))
  }

  "-- One change of the copy at a time: a change reads before it writes, and what it
-- reads decides the roles of people.
select 1 as held
from pg_advisory_xact_lock(hashtextextended('directory.write', 0));
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `remove_group` query
/// defined in `./src/directory/sql/remove_group.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn remove_group(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from directory.team_group where id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `remove_user` query
/// defined in `./src/directory/sql/remove_user.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn remove_user(
  db: pog.Connection,
  id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update directory.entry
set removed = true, active = false
where id = $1 and not removed;
"
  |> pog.query
  |> pog.parameter(pog.text(id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `save_group` query
/// defined in `./src/directory/sql/save_group.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn save_group(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into directory.team_group (id, name, external_id)
values ($1, $2, nullif($3, ''))
on conflict (id) do update
set name = excluded.name, external_id = excluded.external_id;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `save_user` query
/// defined in `./src/directory/sql/save_user.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn save_user(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: String,
  arg_6: String,
  arg_7: Bool,
  arg_8: Bool,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into directory.entry
  (id, user_name, external_id, lookup, subject, name, active, shut)
values ($1, $2, nullif($3, ''), $4, nullif($5, ''), $6, $7, $8)
on conflict (id) do update
set
  user_name = excluded.user_name,
  external_id = excluded.external_id,
  lookup = excluded.lookup,
  subject = excluded.subject,
  name = excluded.name,
  active = excluded.active,
  shut = excluded.shut,
  removed = false;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.parameter(pog.bool(arg_7))
  |> pog.parameter(pog.bool(arg_8))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `set_shut` query
/// defined in `./src/directory/sql/set_shut.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn set_shut(
  db: pog.Connection,
  arg_1: String,
  shut: Bool,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update directory.entry set shut = $2 where id = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.bool(shut))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
