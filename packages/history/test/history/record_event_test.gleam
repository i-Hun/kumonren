//// Behaviour of the slice with a fake store. No database needed.

import history/domain.{Compacted, Said, Summarized, User}
import history/ports
import history/record_event/handler.{Command}
import history/support

const hello =
  Command(turn_id: "turn", request_key: "key", event: Said(User("Hello")))

fn answering(receipt: ports.Receipt) -> ports.HistoryStore {
  ports.HistoryStore(..support.holding([]), record: fn(entry) {
    assert domain.turn_id(entry) == "turn"
    assert domain.request_key(entry) == "key"
    assert domain.event(entry) == Said(User("Hello"))
    Ok(receipt)
  })
}

pub fn an_event_is_added_or_was_there_test() {
  assert handler.handle(answering(ports.Added(1)), hello) == Ok(ports.Added(1))
  assert handler.handle(answering(ports.AlreadyThere(1)), hello)
    == Ok(ports.AlreadyThere(1))
}

pub fn an_invalid_event_never_reaches_the_store_test() {
  let store = support.holding([])
  assert handler.handle(store, Command(..hello, turn_id: ""))
    == Error(handler.Rejected(domain.InvalidTurnId))
  assert handler.handle(
      store,
      Command(..hello, event: Compacted(Summarized(1, ""))),
    )
    == Error(handler.Rejected(domain.EmptySummary))
}

pub fn store_errors_stay_typed_test() {
  let handle = fn(error) { handler.handle(support.failing(error), hello) }
  assert handle(ports.StoreUnavailable) == Error(handler.TryAgain)
  assert handle(ports.StoreDefect("x")) == Error(handler.Failed("x"))
  assert handle(ports.StoreRefused(domain.CallsOpen))
    == Error(handler.Refused(domain.CallsOpen))
}
