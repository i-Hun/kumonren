//// This module contains the code to run the sql queries defined in
//// `./src/wiki/sources/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `claim` query
/// defined in `./src/wiki/sources/sql/claim.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ClaimRow {
  ClaimRow(
    id: Int,
    scope: String,
    server: String,
    kind: String,
    owner_id: String,
    place: String,
    position_token: String,
    lease: Int,
  )
}

/// Runs the `claim` query
/// defined in `./src/wiki/sources/sql/claim.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn claim(
  db: pog.Connection,
) -> Result(pog.Returned(ClaimRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.int)
    use scope <- decode.field(1, decode.string)
    use server <- decode.field(2, decode.string)
    use kind <- decode.field(3, decode.string)
    use owner_id <- decode.field(4, decode.string)
    use place <- decode.field(5, decode.string)
    use position_token <- decode.field(6, decode.string)
    use lease <- decode.field(7, decode.int)
    decode.success(ClaimRow(
      id:,
      scope:,
      server:,
      kind:,
      owner_id:,
      place:,
      position_token:,
      lease:,
    ))
  }

  "with due as (
  select s.id from wiki.source s
  join wiki.switch t on t.scope = s.scope and t.enabled
  join wiki.switch i on i.scope = 'installation' and i.enabled
  where s.owner_id <> '' and s.available_at <= now()
  order by s.available_at, s.id limit 1 for update of s skip locked
)
update wiki.source s set lease = lease + 1, available_at = clock_timestamp() + interval '2 minutes'
from due where s.id = due.id
returning s.id, s.scope, s.server, s.kind, s.owner_id, s.place, s.position_token, s.lease;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Rebinding to a different destination requires disconnecting first.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn configure(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: String,
  arg_6: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Rebinding to a different destination requires disconnecting first.
insert into wiki.source as s (scope, server, kind, owner_id, place, minutes)
values ($1, $2, $3, $4, $5, $6)
on conflict (scope, server, kind) do update
set owner_id = excluded.owner_id, minutes = excluded.minutes,
    lease = s.lease + ((s.owner_id, s.minutes) <> (excluded.owner_id, excluded.minutes))::int,
    available_at = case when (s.owner_id, s.minutes) <> (excluded.owner_id, excluded.minutes)
                        then clock_timestamp() else s.available_at end
where s.place = excluded.place;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.int(arg_6))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `disconnect` query
/// defined in `./src/wiki/sources/sql/disconnect.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn disconnect(
  db: pog.Connection,
  scope: String,
  server: String,
  arg_3: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from wiki.source where scope = $1 and server = $2 and kind = $3;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.parameter(pog.text(server))
  |> pog.parameter(pog.text(arg_3))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Consume the lease exactly once, including on unchanged or failed passes.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn finish(
  db: pog.Connection,
  id: Int,
  lease: Int,
  arg_3: Bool,
  arg_4: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Consume the lease exactly once, including on unchanged or failed passes.
update wiki.source set lease = lease + 1, failed = $3,
  position_token = case when $3 then position_token else $4 end,
  last_success = case when $3 then last_success else clock_timestamp() end,
  available_at = clock_timestamp() + make_interval(mins => minutes)
where id = $1 and lease = $2 and available_at > clock_timestamp();
"
  |> pog.query
  |> pog.parameter(pog.int(id))
  |> pog.parameter(pog.int(lease))
  |> pog.parameter(pog.bool(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_scope` query
/// defined in `./src/wiki/sources/sql/lock_scope.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockScopeRow {
  LockScopeRow(scope: String)
}

/// Runs the `lock_scope` query
/// defined in `./src/wiki/sources/sql/lock_scope.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_scope(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(LockScopeRow), pog.QueryError) {
  let decoder = {
    use scope <- decode.field(0, decode.string)
    decode.success(LockScopeRow(scope:))
  }

  "select scope from wiki.switch where scope in ('installation', $1) and enabled
order by scope for share;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `pages` query
/// defined in `./src/wiki/sources/sql/pages.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type PagesRow {
  PagesRow(
    id: Int,
    server: String,
    kind: String,
    place: String,
    item: String,
    revision: String,
    title: String,
    body: String,
    url: String,
  )
}

/// Runs the `pages` query
/// defined in `./src/wiki/sources/sql/pages.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn pages(
  db: pog.Connection,
  s_cope: String,
  arg_2: Int,
) -> Result(pog.Returned(PagesRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.int)
    use server <- decode.field(1, decode.string)
    use kind <- decode.field(2, decode.string)
    use place <- decode.field(3, decode.string)
    use item <- decode.field(4, decode.string)
    use revision <- decode.field(5, decode.string)
    use title <- decode.field(6, decode.string)
    use body <- decode.field(7, decode.string)
    use url <- decode.field(8, decode.string)
    decode.success(PagesRow(
      id:,
      server:,
      kind:,
      place:,
      item:,
      revision:,
      title:,
      body:,
      url:,
    ))
  }

  "select p.id, s.server, s.kind, s.place, p.item, p.revision, p.title, p.body, p.url
from wiki.source s join wiki.source_item p on p.source_id = s.id
where s.scope = $1 and p.id > $2
order by p.id limit 11;
"
  |> pog.query
  |> pog.parameter(pog.text(s_cope))
  |> pog.parameter(pog.int(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `put` query
/// defined in `./src/wiki/sources/sql/put.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn put(
  db: pog.Connection,
  arg_1: Int,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: String,
  arg_6: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into wiki.source_item (source_id, item, revision, title, body, url)
values ($1, $2, $3, $4, $5, $6)
on conflict (source_id, item) do update set revision = excluded.revision,
  title = excluded.title, body = excluded.body, url = excluded.url;
"
  |> pog.query
  |> pog.parameter(pog.int(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `remove` query
/// defined in `./src/wiki/sources/sql/remove.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn remove(
  db: pog.Connection,
  source_id: Int,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from wiki.source_item where source_id = $1 and item = $2;
"
  |> pog.query
  |> pog.parameter(pog.int(source_id))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `status` query
/// defined in `./src/wiki/sources/sql/status.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type StatusRow {
  StatusRow(
    server: String,
    kind: String,
    minutes: Int,
    last_success: String,
    failed: Bool,
  )
}

/// Runs the `status` query
/// defined in `./src/wiki/sources/sql/status.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn status(
  db: pog.Connection,
  scope: String,
) -> Result(pog.Returned(StatusRow), pog.QueryError) {
  let decoder = {
    use server <- decode.field(0, decode.string)
    use kind <- decode.field(1, decode.string)
    use minutes <- decode.field(2, decode.int)
    use last_success <- decode.field(3, decode.string)
    use failed <- decode.field(4, decode.bool)
    decode.success(StatusRow(server:, kind:, minutes:, last_success:, failed:))
  }

  "select server, kind, minutes,
  coalesce(to_char(last_success at time zone 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"'), '') as last_success,
  failed from wiki.source where scope = $1 order by server, kind;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
