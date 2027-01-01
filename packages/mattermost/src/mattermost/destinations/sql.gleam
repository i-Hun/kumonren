//// This module contains the code to run the sql queries defined in
//// `./src/mattermost/destinations/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `add` query
/// defined in `./src/mattermost/destinations/sql/add.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AddRow {
  AddRow(id: String)
}

/// A repeat of the same place for the same team gives the id that it has.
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
) -> Result(pog.Returned(AddRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    decode.success(AddRow(id:))
  }

  "-- A repeat of the same place for the same team gives the id that it has.
insert into mattermost.destination
  (id, surface, room_id, root_id, team_id, added_by)
values ($1, $2, $3, $4, $5, $6)
on conflict (surface, room_id, root_id, team_id)
do update set surface = excluded.surface
returning id;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list` query
/// defined in `./src/mattermost/destinations/sql/list.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListRow {
  ListRow(
    id: String,
    surface: String,
    room_id: String,
    root_id: String,
    team_id: String,
    room_name: String,
  )
}

/// An empty id or team stands for any.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
) -> Result(pog.Returned(ListRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    use surface <- decode.field(1, decode.string)
    use room_id <- decode.field(2, decode.string)
    use root_id <- decode.field(3, decode.string)
    use team_id <- decode.field(4, decode.string)
    use room_name <- decode.field(5, decode.string)
    decode.success(ListRow(
      id:,
      surface:,
      room_id:,
      root_id:,
      team_id:,
      room_name:,
    ))
  }

  "-- An empty id or team stands for any.
select d.id, d.surface, d.room_id, d.root_id, d.team_id,
  coalesce(r.name, '') as room_name
from mattermost.destination d
left join mattermost.room r on r.room_id = d.room_id and r.surface = d.surface
where ($1 = '' or d.id = $1) and ($2 = '' or d.team_id = $2)
order by d.created_at, d.id;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `remove` query
/// defined in `./src/mattermost/destinations/sql/remove.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type RemoveRow {
  RemoveRow(id: String)
}

/// Runs the `remove` query
/// defined in `./src/mattermost/destinations/sql/remove.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn remove(
  db: pog.Connection,
  id: String,
) -> Result(pog.Returned(RemoveRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    decode.success(RemoveRow(id:))
  }

  "delete from mattermost.destination where id = $1 returning id;
"
  |> pog.query
  |> pog.parameter(pog.text(id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
