//// This module contains the code to run the sql queries defined in
//// `./src/tasks/waiting_for/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `waiting_for` query
/// defined in `./src/tasks/waiting_for/sql/waiting_for.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type WaitingForRow {
  WaitingForRow(task_id: String)
}

/// The tasks of the board that wait for this one. A task that has started does
/// not wait any more. No limit: a caller unlinks every one of them.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn waiting_for(
  db: pog.Connection,
  link_board_id: String,
  link_parent_id: String,
) -> Result(pog.Returned(WaitingForRow), pog.QueryError) {
  let decoder = {
    use task_id <- decode.field(0, decode.string)
    decode.success(WaitingForRow(task_id:))
  }

  "-- The tasks of the board that wait for this one. A task that has started does
-- not wait any more. No limit: a caller unlinks every one of them.
select child.task_id
from tasks.link as link
join tasks.task as child on child.task_id = link.child_id
where link.board_id = $1
  and link.parent_id = $2
  and child.status in ('todo', 'ready')
order by child.task_id;
"
  |> pog.query
  |> pog.parameter(pog.text(link_board_id))
  |> pog.parameter(pog.text(link_parent_id))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
