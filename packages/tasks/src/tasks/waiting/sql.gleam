//// This module contains the code to run the sql queries defined in
//// `./src/tasks/waiting/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `current_wait_title` query
/// defined in `./src/tasks/waiting/sql/current_wait_title.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CurrentWaitTitleRow {
  CurrentWaitTitleRow(title: String)
}

/// Recheck the selected attempt, entry and starter after the poller's lease renewal.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn current_wait_title(
  db: pog.Connection,
  t_ask_id: String,
  t_board_id: String,
  t_claim_no: Int,
  arg_4: Int,
  r_starter: String,
) -> Result(pog.Returned(CurrentWaitTitleRow), pog.QueryError) {
  let decoder = {
    use title <- decode.field(0, decode.string)
    decode.success(CurrentWaitTitleRow(title:))
  }

  "-- Recheck the selected attempt, entry and starter after the poller's lease renewal.
select t.title
from tasks.task t
join tasks.thread_run r on r.task_id = t.task_id and r.claim_no = t.claim_no
where t.task_id = $1 and t.board_id = $2 and t.claim_no = $3
  and (extract(epoch from t.waiting_since) * 1000000)::bigint = $4
  and r.starter = $5
  and t.board_id like 'team/%' and t.waiting_notified_at is null
  and tasks.person_wait(t) is not null;
"
  |> pog.query
  |> pog.parameter(pog.text(t_ask_id))
  |> pog.parameter(pog.text(t_board_id))
  |> pog.parameter(pog.int(t_claim_no))
  |> pog.parameter(pog.int(arg_4))
  |> pog.parameter(pog.text(r_starter))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A receipt for the old wait must not mark a new wait on the same task.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn mark_wait_handled(
  db: pog.Connection,
  t_ask_id: String,
  t_board_id: String,
  t_claim_no: Int,
  arg_4: Int,
  arg_5: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- A receipt for the old wait must not mark a new wait on the same task.
update tasks.task t
set waiting_notified_at = clock_timestamp()
where t.task_id = $1 and t.board_id = $2 and t.claim_no = $3
  and (extract(epoch from t.waiting_since) * 1000000)::bigint = $4
  and t.board_id like 'team/%' and t.waiting_notified_at is null
  and tasks.person_wait(t) is not null
  and exists (select 1 from tasks.thread_run r
    where r.task_id = t.task_id and r.claim_no = t.claim_no and r.starter = $5);
"
  |> pog.query
  |> pog.parameter(pog.text(t_ask_id))
  |> pog.parameter(pog.text(t_board_id))
  |> pog.parameter(pog.int(t_claim_no))
  |> pog.parameter(pog.int(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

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
    status: String,
    starter: String,
    claim_no: Int,
    since: Int,
  )
}

/// Unhandled waits and the starter of each current attempt, oldest first.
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
    use status <- decode.field(2, decode.string)
    use starter <- decode.field(3, decode.string)
    use claim_no <- decode.field(4, decode.int)
    use since <- decode.field(5, decode.int)
    decode.success(WaitingTeamCardsRow(
      task_id:,
      board_id:,
      status:,
      starter:,
      claim_no:,
      since:,
    ))
  }

  "-- Unhandled waits and the starter of each current attempt, oldest first.
select t.task_id, t.board_id, t.status, r.starter, t.claim_no,
  (extract(epoch from t.waiting_since) * 1000000)::bigint as since
from tasks.task t
join tasks.thread_run r on r.task_id = t.task_id and r.claim_no = t.claim_no
where t.board_id like 'team/%' and t.assignee = 'agent'
  and t.status in ('blocked', 'review')
  and t.waiting_since is not null and t.waiting_notified_at is null
  and tasks.person_wait(t) is not null
order by t.waiting_since, t.task_id;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
