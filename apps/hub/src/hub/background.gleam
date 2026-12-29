//// Background work with processes of its own, beside the maintenance tasks.

import gleam/otp/static_supervisor as supervisor
import hub/context.{type Context}
import hub/setup/updates
import hub/skill_curator
import hub/wiki_sync

pub fn add(tree: supervisor.Builder, context: Context) -> supervisor.Builder {
  tree
  |> wiki_sync.add(context)
  |> skill_curator.add(context)
  |> updates.add(context.database)
}
