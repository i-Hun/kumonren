import gleam/list
import sessions/sandbox_operation/handler

pub fn an_operation_id_is_a_single_128_bit_identity_test() -> Nil {
  let id = "00aabbccddeeff112233445566778899"
  let reserved = fn(key) { Ok(key == id) }
  assert handler.handle("00AABBCCDDEEFF112233445566778899", reserved)
    == Ok(True)
  use invalid <- list.each([
    "",
    "00",
    id <> "00",
    "xxaabbccddeeff112233445566778899",
  ])
  assert handler.handle(invalid, fn(_) { Error(Nil) }) == Ok(False)
}
