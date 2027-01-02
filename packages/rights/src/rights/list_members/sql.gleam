//// This module contains the code to run the sql queries defined in
//// `./src/rights/list_members/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `list_members` query
/// defined in `./src/rights/list_members/sql/list_members.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListMembersRow {
  ListMembersRow(person: String, is_member: Bool)
}

/// Everybody who has or had a role in one scope, and whether they have one now.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_members(
  db: pog.Connection,
  scope: String,
) -> Result(pog.Returned(ListMembersRow), pog.QueryError) {
  let decoder = {
    use person <- decode.field(0, decode.string)
    use is_member <- decode.field(1, decode.bool)
    decode.success(ListMembersRow(person:, is_member:))
  }

  "-- Everybody who has or had a role in one scope, and whether they have one now.
select distinct on (person) person, role is not null as is_member
from rights.role_change
where scope = $1
order by person, change desc;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
