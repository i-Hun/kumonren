import gleam/list
import gleam/option.{Some}
import session_sandboxes
import sessions
import sessions/sandbox_operation/handler
import sessions/support

pub fn an_operation_id_is_a_single_128_bit_identity_test() -> Nil {
  let id = "00aabbccddeeff112233445566778899"
  assert handler.parse("00AABBCCDDEEFF112233445566778899") == Some(id)
  use invalid <- list.each([
    "",
    "00",
    id <> "00",
    "xxaabbccddeeff112233445566778899",
  ])
  assert session_sandboxes.finish(support.offline(), invalid)
    == Ok(sessions.operation_unchanged)
}
