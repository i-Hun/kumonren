//// This module contains the code to run the sql queries defined in
//// `./src/models/providers/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import gleam/json.{type Json}
import pog

/// A row you get from running the `add` query
/// defined in `./src/models/providers/sql/add.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AddRow {
  AddRow(revision: Int)
}

/// No row when the name is taken.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: String,
  arg_6: String,
  arg_7: String,
  arg_8: BitArray,
  arg_9: Json,
) -> Result(pog.Returned(AddRow), pog.QueryError) {
  let decoder = {
    use revision <- decode.field(0, decode.int)
    decode.success(AddRow(revision:))
  }

  "-- No row when the name is taken.
insert into models.provider
  (name, kind, address, region, project, sign_in, role, sealed_key, models)
values ($1, $2, $3, $4, $5, $6, $7, $8, $9)
on conflict (name) do nothing
returning revision;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.parameter(pog.text(arg_7))
  |> pog.parameter(pog.bytea(arg_8))
  |> pog.parameter(pog.text(json.to_string(arg_9)))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `change` query
/// defined in `./src/models/providers/sql/change.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ChangeRow {
  ChangeRow(revision: Int)
}

/// No row when somebody else changed or removed the provider.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn change(
  db: pog.Connection,
  name: String,
  revision: Int,
  arg_3: String,
  arg_4: String,
  arg_5: String,
  arg_6: String,
  arg_7: String,
  arg_8: String,
  arg_9: BitArray,
  arg_10: Json,
) -> Result(pog.Returned(ChangeRow), pog.QueryError) {
  let decoder = {
    use revision <- decode.field(0, decode.int)
    decode.success(ChangeRow(revision:))
  }

  "-- No row when somebody else changed or removed the provider.
update models.provider set
  kind = $3, address = $4, region = $5, project = $6, sign_in = $7,
  role = $8, sealed_key = $9, models = $10,
  revision = nextval('models.provider_revision'), changed_at = clock_timestamp()
where name = $1 and revision = $2
returning revision;
"
  |> pog.query
  |> pog.parameter(pog.text(name))
  |> pog.parameter(pog.int(revision))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.parameter(pog.text(arg_7))
  |> pog.parameter(pog.text(arg_8))
  |> pog.parameter(pog.bytea(arg_9))
  |> pog.parameter(pog.text(json.to_string(arg_10)))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list` query
/// defined in `./src/models/providers/sql/list.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListRow {
  ListRow(
    name: String,
    kind: String,
    address: String,
    region: String,
    project: String,
    sign_in: String,
    role: String,
    sealed_key: BitArray,
    models: String,
    revision: Int,
  )
}

/// Runs the `list` query
/// defined in `./src/models/providers/sql/list.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list(
  db: pog.Connection,
) -> Result(pog.Returned(ListRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    use kind <- decode.field(1, decode.string)
    use address <- decode.field(2, decode.string)
    use region <- decode.field(3, decode.string)
    use project <- decode.field(4, decode.string)
    use sign_in <- decode.field(5, decode.string)
    use role <- decode.field(6, decode.string)
    use sealed_key <- decode.field(7, decode.bit_array)
    use models <- decode.field(8, decode.string)
    use revision <- decode.field(9, decode.int)
    decode.success(ListRow(
      name:,
      kind:,
      address:,
      region:,
      project:,
      sign_in:,
      role:,
      sealed_key:,
      models:,
      revision:,
    ))
  }

  "select name, kind, address, region, project, sign_in, role, sealed_key, models,
  revision
from models.provider order by addition_order;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `remove` query
/// defined in `./src/models/providers/sql/remove.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type RemoveRow {
  RemoveRow(name: String)
}

/// Runs the `remove` query
/// defined in `./src/models/providers/sql/remove.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn remove(
  db: pog.Connection,
  name: String,
) -> Result(pog.Returned(RemoveRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    decode.success(RemoveRow(name:))
  }

  "delete from models.provider where name = $1 returning name;
"
  |> pog.query
  |> pog.parameter(pog.text(name))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `replace_key` query
/// defined in `./src/models/providers/sql/replace_key.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReplaceKeyRow {
  ReplaceKeyRow(name: String)
}

/// The same key under another secret of the vault. The settings stay as they are.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn replace_key(
  db: pog.Connection,
  name: String,
  sealed_key: BitArray,
  sealed_key_1: BitArray,
) -> Result(pog.Returned(ReplaceKeyRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    decode.success(ReplaceKeyRow(name:))
  }

  "-- The same key under another secret of the vault. The settings stay as they are.
update models.provider set sealed_key = $3
where name = $1 and sealed_key = $2
returning name;
"
  |> pog.query
  |> pog.parameter(pog.text(name))
  |> pog.parameter(pog.bytea(sealed_key))
  |> pog.parameter(pog.bytea(sealed_key_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
