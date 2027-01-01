//// This module contains the code to run the sql queries defined in
//// `./src/memory/delete_record/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// The id is kept: a record that an agent wrote is not written again, and a
/// restore deletes the record again.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn delete_record(
  db: pog.Connection,
  record_id: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- The id is kept: a record that an agent wrote is not written again, and a
-- restore deletes the record again.
with gone as (
  delete from memory.record where record_id = $1 returning record_id
)
insert into memory.deleted_record (record_id)
select record_id from gone
on conflict (record_id) do nothing;
"
  |> pog.query
  |> pog.parameter(pog.text(record_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
