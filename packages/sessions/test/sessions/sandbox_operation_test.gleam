import gleam/list
import sessions/sandbox_operation/handler

pub fn an_operation_id_is_a_single_128_bit_identity_test() -> Nil {
  let id = "00aabbccddeeff112233445566778899"
  let reserved = fn(key) {
    case key == id {
      True -> Ok(handler.Changed)
      False -> Ok(handler.Unchanged)
    }
  }
  assert handler.handle("00AABBCCDDEEFF112233445566778899", reserved)
    == Ok(handler.Changed)
  use invalid <- list.each([
    "",
    "00",
    id <> "00",
    "xxaabbccddeeff112233445566778899",
  ])
  assert handler.handle(invalid, fn(_) { Error(Nil) }) == Ok(handler.Unchanged)
}
