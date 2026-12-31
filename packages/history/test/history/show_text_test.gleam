import gleam/list
import history
import history/support
import storage

pub fn an_invalid_turn_cannot_add_text_test() -> Nil {
  use _, database <- support.with_store
  assert storage.transaction(
      database,
      on_failure: fn(_) { history.TryAgain },
      run: history.add_text_part(_, turn_id: "", text: "text"),
    )
    == Error(history.InvalidTurnId)
}

pub fn an_invalid_range_cannot_read_text_test() -> Nil {
  use store, _ <- support.with_store
  let turn_id = support.fresh_turn()
  assert history.text_parts(store, turn_id: "a b", from: 1, to: 1)
    == Error(history.InvalidTurnId)
  use #(from, to) <- list.each([#(0, 1), #(-1, 1), #(3, 2)])
  assert history.text_parts(store, turn_id:, from:, to:)
    == Error(history.InvalidNumber)
}
