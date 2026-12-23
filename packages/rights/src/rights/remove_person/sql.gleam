//// This module contains the code to run the sql queries defined in
//// `./src/rights/remove_person/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// Takes away every role that the person has now.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn end_roles(
  db: pog.Connection,
  r_person: String,
  arg_2: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Takes away every role that the person has now.
insert into rights.role_change (scope, person, change, role, changed_by)
select r.scope, r.person, r.change + 1, null, $2::text
from rights.role_change r
where r.person = $1
  and r.role is not null
  and not exists (
    select 1
    from rights.role_change later
    where later.scope = r.scope and later.person = r.person
      and later.change > r.change
  );
"
  |> pog.query
  |> pog.parameter(pog.text(r_person))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
