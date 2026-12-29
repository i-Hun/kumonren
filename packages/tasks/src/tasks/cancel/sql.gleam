//// This module contains the code to run the sql queries defined in
//// `./src/tasks/cancel/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `open_parts` query
/// defined in `./src/tasks/cancel/sql/open_parts.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type OpenPartsRow {
  OpenPartsRow(task_id: String, claim_no: Int)
}

/// The parts of a project that never started or have failed, held for the
/// change. One that came back after an attempt goes on.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn open_parts(
  db: pog.Connection,
  t_board_id: String,
  p_roject_id: String,
) -> Result(pog.Returned(OpenPartsRow), pog.QueryError) {
  let decoder = {
    use task_id <- decode.field(0, decode.string)
    use claim_no <- decode.field(1, decode.int)
    decode.success(OpenPartsRow(task_id:, claim_no:))
  }

  "-- The parts of a project that never started or have failed, held for the
-- change. One that came back after an attempt goes on.
select t.task_id, t.claim_no
from tasks.plan_card p join tasks.task t on t.task_id = p.task_id
where t.board_id = $1 and p.project_id = $2 and p.task_id <> p.project_id
  and (t.status = 'blocked' or (t.status in ('todo', 'ready') and t.claim_no = 0))
order by t.task_id
for update of t;
"
  |> pog.query
  |> pog.parameter(pog.text(t_board_id))
  |> pog.parameter(pog.text(p_roject_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
