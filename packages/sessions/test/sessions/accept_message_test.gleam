//// Behaviour of the slice with a fake store. No database needed.

import gleam/list
import gleam/string
import sessions/accept_message/handler.{Command}
import sessions/domain
import sessions/ports.{type MessageStore, MessageStore}
import sessions/refusal

fn answers(stored: domain.Stored) -> MessageStore {
  MessageStore(append: fn(_) { Ok(stored) })
}

fn fails(error: ports.StoreError) -> MessageStore {
  MessageStore(append: fn(_) { Error(error) })
}

/// Reaching this store fails the test with a refusal nobody expects.
fn unreachable() -> MessageStore {
  fails(ports.StoreDefect("the store must not be called"))
}

const hello =
  Command(
    session_id: "s-1",
    request_key: "r-1",
    text: "Hello",
    sandbox_name: "local",
  )

pub fn new_message_is_accepted_test() -> Nil {
  assert handler.handle(answers(domain.Added(1)), hello)
    == Ok(domain.Accepted(1))
}

pub fn same_request_is_replayed_test() -> Nil {
  let store = answers(domain.AlreadyThere(sequence: 7, text: "Hello"))
  assert handler.handle(store, hello) == Ok(domain.Replayed(7))
}

pub fn request_key_with_another_text_is_refused_test() -> Nil {
  let store = answers(domain.AlreadyThere(sequence: 7, text: "Bye"))
  assert handler.handle(store, hello) == Error(refusal.RequestKeyReused)
}

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  let refused = fn(command) {
    let assert Error(refusal.Rejected(invalid)) =
      handler.handle(unreachable(), command)
    invalid
  }
  assert refused(Command(..hello, session_id: "")) == domain.InvalidSessionId
  assert refused(Command(..hello, session_id: "a b")) == domain.InvalidSessionId
  assert refused(Command(..hello, request_key: "é")) == domain.InvalidRequestKey
  list.each(
    ["", "A", "a b", "a_b", "-a", "a-", string.repeat("a", 41)],
    fn(name) {
      assert refused(Command(..hello, sandbox_name: name))
        == domain.InvalidSandboxName
    },
  )
  assert refused(Command(..hello, text: " \n")) == domain.EmptyText
  assert refused(Command(..hello, text: "a\u{0000}b")) == domain.NullCharacter
  let long = string.repeat("a", domain.text_limit + 1)
  assert refused(Command(..hello, text: long))
    == domain.TextTooLong(domain.text_limit)
}

pub fn store_errors_stay_typed_test() -> Nil {
  assert handler.handle(fails(ports.StoreUnavailable), hello)
    == Error(refusal.TryAgain)
  assert handler.handle(fails(ports.StoreDefect("x")), hello)
    == Error(refusal.StoreDefect("x"))
}
