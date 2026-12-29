//// The listener, HTTP waiters and journal watcher can restart independently.

import gleam/otp/static_supervisor as supervisor
import hub/context.{type Context}
import hub/turn_events/watcher
import hub/turn_listener
import hub/turn_signals

pub fn add(
  tree: supervisor.Builder,
  context: Context,
  database_url: String,
) -> supervisor.Builder {
  let signals = context.signals
  let journal = context.watcher
  let children =
    supervisor.new(supervisor.OneForOne)
    |> supervisor.add(watcher.supervised(context.database, journal))
    |> supervisor.add(turn_signals.supervised(signals))
    |> supervisor.add(
      turn_listener.supervised(
        database_url,
        fn() { turn_signals.changed(signals, turn_signals.Work) },
        fn() { turn_signals.changed(signals, turn_signals.Stop) },
        fn() { watcher.changed(journal) },
      ),
    )
  supervisor.add(tree, supervisor.supervised(children))
}
