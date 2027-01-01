import gleam/dict
import gleam/list
import gleam/result
import sandbox/domain.{type Decision, type State, Decision}
import sandbox/ports.{type Driver, type DriverError}
import sandbox/read_decisions/handler
import sandbox/support

/// A journal that keeps everything and, like OpenShell, answers with what is as
/// old as asked or newer.
fn journal(
  sandboxes: List(#(String, Result(List(Decision), DriverError))),
) -> Driver {
  let state: State = domain.Running
  ports.Driver(
    ..support.world(state).driver,
    recorded: fn() {
      Ok(list.filter_map(sandboxes, fn(entry) { domain.name(entry.0) }))
    },
    decisions: fn(name, since) {
      let assert Ok(answer) = list.key_find(sandboxes, domain.value(name))
      use denials <- result.map(answer)
      list.filter(denials, fn(denial) { denial.at >= since })
    },
  )
}

pub fn every_denial_is_told_once_test() -> Nil {
  let first = Decision(1, "a", True)
  let second = Decision(2, "b", True)
  let assert Ok(#(told, seen)) =
    handler.handle(journal([#("one", Ok([first]))]), dict.new())
  assert told == [#("one", first)]

  let later = journal([#("one", Ok([first, second])), #("two", Ok([first]))])
  let assert Ok(#(told, seen)) = handler.handle(later, seen)
  assert told == [#("one", second), #("two", first)]

  let assert Ok(#(told, _)) = handler.handle(later, seen)
  assert told == []
}

pub fn a_removed_sandbox_does_not_hide_the_others_test() -> Nil {
  let driver =
    journal([
      #("gone", Error(ports.NotRunning)),
      #("one", Ok([Decision(1, "a", True)])),
    ])
  let assert Ok(#(told, _)) = handler.handle(driver, dict.new())
  assert told == [#("one", Decision(1, "a", True))]
}

pub fn a_silent_gateway_loses_nothing_test() -> Nil {
  let lost = ports.Unavailable("lost")
  let driver =
    journal([#("one", Ok([Decision(1, "a", True)])), #("two", Error(lost))])
  // Nothing was told, so the caller asks again with what it had.
  assert handler.handle(driver, dict.new()) == Error(lost)
  assert handler.handle(support.failing(lost), dict.new()) == Error(lost)
}
