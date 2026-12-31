//// Validation and storage refusal mapping. No database needed.

import gleam/list
import gleam/string
import sessions
import sessions/accept_message/handler.{Command}
import sessions/domain
import sessions/ports
import sessions/refusal
import sessions/support

const hello =
  Command(
    session_id: "s-1",
    request_key: "r-1",
    text: "Hello",
    sandbox_name: "local",
  )

pub fn invalid_input_never_reaches_the_store_test() -> Nil {
  let store = sessions.postgres(support.offline())
  let refused = fn(command) {
    let assert Error(refusal.Rejected(invalid)) = handler.handle(store, command)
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
  assert refusal.message_store(ports.StoreUnavailable) == refusal.TryAgain
  assert refusal.message_store(ports.StoreDefect("x"))
    == refusal.StoreDefect("x")
}
