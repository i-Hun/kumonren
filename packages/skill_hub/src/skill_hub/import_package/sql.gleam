//// This module contains the code to run the sql queries defined in
//// `./src/skill_hub/import_package/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/time/timestamp.{type Timestamp}
import pog

/// Runs the `add_package` query
/// defined in `./src/skill_hub/import_package/sql/add_package.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_package(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: String,
  arg_6: String,
  arg_7: String,
  arg_8: String,
  arg_9: String,
  arg_10: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into skill_hub.package
  (id, scope, kind, url, commit_id, path, sha256, left_out, servers, imported_by)
values ($1, $2, $3, $4, $5, $6, $7, $8::text::jsonb, $9::text::jsonb, $10)
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.parameter(pog.text(arg_7))
  |> pog.parameter(pog.text(arg_8))
  |> pog.parameter(pog.text(arg_9))
  |> pog.parameter(pog.text(arg_10))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `add_skill` query
/// defined in `./src/skill_hub/import_package/sql/add_skill.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_skill(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: Int,
  arg_4: String,
  arg_5: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into skill_hub.package_skill (scope, name, version, sha256, package_id)
values ($1, $2, $3, $4, $5)
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_packages` query
/// defined in `./src/skill_hub/import_package/sql/list_packages.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListPackagesRow {
  ListPackagesRow(
    id: String,
    scope: String,
    kind: String,
    url: String,
    commit_id: String,
    path: String,
    sha256: String,
    left_out: String,
    servers: String,
    imported_by: String,
    imported_at: Timestamp,
  )
}

/// The newest imports of these scopes.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_packages(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(ListPackagesRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use scope <- decode.field(1, decode.string)
    use kind <- decode.field(2, decode.string)
    use url <- decode.field(3, decode.string)
    use commit_id <- decode.field(4, decode.string)
    use path <- decode.field(5, decode.string)
    use sha256 <- decode.field(6, decode.string)
    use left_out <- decode.field(7, decode.string)
    use servers <- decode.field(8, decode.string)
    use imported_by <- decode.field(9, decode.string)
    use imported_at <- decode.field(10, pog.timestamp_decoder())
    decode.success(ListPackagesRow(
      id:,
      scope:,
      kind:,
      url:,
      commit_id:,
      path:,
      sha256:,
      left_out:,
      servers:,
      imported_by:,
      imported_at:,
    ))
  }

  "-- The newest imports of these scopes.
select id, scope, kind, url, commit_id, path, sha256, left_out::text as left_out,
  servers::text as servers, imported_by,
  imported_at at time zone 'utc' as imported_at
from skill_hub.package
where scope = any($1::text[])
order by imported_at desc, id
limit 100
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_skills` query
/// defined in `./src/skill_hub/import_package/sql/list_skills.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListSkillsRow {
  ListSkillsRow(package_id: String, name: String, version: Int, sha256: String)
}

/// Runs the `list_skills` query
/// defined in `./src/skill_hub/import_package/sql/list_skills.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_skills(
  db: pog.Connection,
  arg_1: List(String),
) -> Result(pog.Returned(ListSkillsRow), pog.QueryError) {
  let decoder = {
    use package_id <- decode.field(0, decode.string)
    use name <- decode.field(1, decode.string)
    use version <- decode.field(2, decode.int)
    use sha256 <- decode.field(3, decode.string)
    decode.success(ListSkillsRow(package_id:, name:, version:, sha256:))
  }

  "select package_id, name, version, sha256
from skill_hub.package_skill
where package_id = any($1::text[])
order by name
"
  |> pog.query
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `origin` query
/// defined in `./src/skill_hub/import_package/sql/origin.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type OriginRow {
  OriginRow(
    kind: String,
    url: String,
    commit_id: String,
    path: String,
    sha256: String,
    draft_sha256: String,
  )
}

/// Where a version came from, if an import made it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn origin(
  db: pog.Connection,
  s_cope: String,
  s_name: String,
  s_version: Int,
) -> Result(pog.Returned(OriginRow), pog.QueryError) {
  let decoder = {
    use kind <- decode.field(0, decode.string)
    use url <- decode.field(1, decode.string)
    use commit_id <- decode.field(2, decode.string)
    use path <- decode.field(3, decode.string)
    use sha256 <- decode.field(4, decode.string)
    use draft_sha256 <- decode.field(5, decode.string)
    decode.success(OriginRow(
      kind:,
      url:,
      commit_id:,
      path:,
      sha256:,
      draft_sha256:,
    ))
  }

  "-- Where a version came from, if an import made it.
select p.kind, p.url, p.commit_id, p.path, p.sha256, s.sha256 as draft_sha256
from skill_hub.package_skill s
join skill_hub.package p on p.id = s.package_id
where s.scope = $1 and s.name = $2 and s.version = $3
"
  |> pog.query
  |> pog.parameter(pog.text(s_cope))
  |> pog.parameter(pog.text(s_name))
  |> pog.parameter(pog.int(s_version))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
