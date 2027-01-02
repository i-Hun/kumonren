//// PostgreSQL faults for the real chat store, confined to one test session.

import exception
import gleam/string
import hub/mattermost_support.{type Hub, Hub}
import hub/support
import mattermost
import pog

pub type MarkFault {
  UnreadableMark
  UnwritableMark
}

pub fn with_limited_chat(hub: Hub, fault: MarkFault, run: fn(Hub) -> a) -> a {
  let role = support.fresh("notice_test") |> string.replace("-", "_")
  let admin = hub.database
  execute(admin, "create role " <> role)
  use <- exception.defer(fn() {
    execute(admin, "drop owned by " <> role)
    execute(admin, "drop role " <> role)
  })
  execute(admin, "grant usage on schema mattermost to " <> role)
  execute(admin, "grant select on all tables in schema mattermost to " <> role)
  execute(admin, "grant insert, update, delete on mattermost.pass to " <> role)
  execute(admin, "grant delete on mattermost.delivered_post to " <> role)
  case fault {
    UnreadableMark -> {
      execute(admin, "revoke select on mattermost.post from " <> role)
      // Chat lookup still works. It does not read the id of the handled post.
      execute(
        admin,
        "grant select (surface, mattermost_user_id, channel_id, created_at)
         on mattermost.post to " <> role,
      )
    }
    UnwritableMark -> Nil
  }
  use database <- support.with_database
  execute(database, "set role " <> role)
  use <- exception.defer(fn() { execute(database, "reset role") })
  let store = mattermost.postgres(database, mattermost.on_mattermost)
  run(Hub(..hub, store:))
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

fn execute(database: pog.Connection, statement: String) -> Nil {
  let assert Ok(_) = pog.query(statement) |> pog.execute(database)
  Nil
}
