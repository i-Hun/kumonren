//// This module contains the code to run the sql queries defined in
//// `./src/tasks/waiting/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `waiting_team_cards` query
/// defined in `./src/tasks/waiting/sql/waiting_team_cards.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type WaitingTeamCardsRow {
  WaitingTeamCardsRow(
    task_id: String,
    board_id: String,
    title: String,
    status: String,
    starter: String,
    since: Int,
  )
}

/// Recent waits and the starter of each current attempt, oldest first.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn waiting_team_cards(
  db: pog.Connection,
) -> Result(pog.Returned(WaitingTeamCardsRow), pog.QueryError) {
  let decoder = {
    use task_id <- decode.field(0, decode.string)
    use board_id <- decode.field(1, decode.string)
    use title <- decode.field(2, decode.string)
    use status <- decode.field(3, decode.string)
    use starter <- decode.field(4, decode.string)
    use since <- decode.field(5, decode.int)
    decode.success(WaitingTeamCardsRow(
      task_id:,
      board_id:,
      title:,
      status:,
      starter:,
      since:,
    ))
  }

  "-- Recent waits and the starter of each current attempt, oldest first.
select t.task_id, t.board_id, t.title, t.status, r.starter,
  (extract(epoch from t.waiting_since) * 1000000)::bigint as since
from tasks.task t
join tasks.thread_run r on r.task_id = t.task_id and r.claim_no = t.claim_no
where t.board_id like 'team/%'
  and t.waiting_since > statement_timestamp() - interval '1 day'
  and tasks.person_wait(t) is not null
order by t.waiting_since, t.task_id;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
