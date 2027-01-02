//// PostgreSQL fixtures for the task receipt, without changing the chat store.

import exception
import gleam/list
import hub/context.{Context}
import hub/mattermost_support.{type Hub, Hub}
import hub/support
import pog
import task_waiting.{type Waiting}

pub type ReceiptFault {
  UnreadableWait
  UnwritableReceipt
}

pub fn with_limited_tasks(
  hub: Hub,
  fault: ReceiptFault,
  run: fn(Hub) -> a,
) -> a {
  // These built-in roles change permissions on this connection only; the
  // chat bot still has its own unrestricted store for lookup and lease renewal.
  use database <- support.with_database
  case fault {
    UnreadableWait -> execute(database, "set role pg_write_all_data")
    UnwritableReceipt -> execute(database, "set role pg_read_all_data")
  }
  use <- exception.defer(fn() { execute(database, "reset role") })
  run(Hub(..hub, context: Context(..hub.context, database:)))
}

pub fn current_wait(hub: Hub, id: String) -> Waiting {
  let assert Ok(waiting) = task_waiting.team_cards(hub.database)
  let assert Ok(card) =
    list.find(waiting, fn(candidate) { candidate.task_id == id })
  card
}

pub fn age_wait(database: pog.Connection, board: String, id: String) -> Nil {
  let assert Ok(result) =
    pog.query(
      "update tasks.task
       set waiting_since = clock_timestamp() - interval '2 days'
       where board_id = $1 and task_id = $2 and waiting_since is not null",
    )
    |> pog.parameter(pog.text(board))
    |> pog.parameter(pog.text(id))
    |> pog.execute(database)
  assert result.count == 1
}

pub fn set_entry(database: pog.Connection, id: String, since: Int) -> Nil {
  let assert Ok(result) =
    pog.query(
      "update tasks.task
       set waiting_since = timestamptz 'epoch' + $2::bigint * interval '1 microsecond'
       where task_id = $1 and waiting_since is not null",
    )
    |> pog.parameter(pog.text(id))
    |> pog.parameter(pog.int(since))
    |> pog.execute(database)
  assert result.count == 1
}

fn execute(database: pog.Connection, statement: String) -> Nil {
  let assert Ok(_) = pog.query(statement) |> pog.execute(database)
  Nil
}
