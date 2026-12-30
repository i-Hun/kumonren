import gleam/option.{None, Some}
import history
import history/excerpt
import history/read_result/handler
import history/support
import qcheck

pub fn a_result_is_read_in_parts_test() -> Nil {
  use store, _ <- support.with_store
  let turn_id = support.fresh_turn()
  let reply =
    history.Said(
      history.ModelReply("", "", [history.ToolCall("a", "read", "{}")]),
    )
  assert history.record_event(
      store,
      turn_id:,
      request_key: "call",
      event: reply,
    )
    == Ok(history.Added(1))
  let result = history.Said(history.ToolResult("a", "abcdef", None))
  assert history.record_event(
      store,
      turn_id:,
      request_key: "result",
      event: result,
    )
    == Ok(history.Added(2))
  let read = fn(offset) {
    history.read_result(store, turn_id:, result: 2, offset:, bytes: 4)
  }
  assert read(0) == Ok(history.Part("abcd", Some(4), 6))
  assert read(4) == Ok(history.Part("ef", None, 6))
  assert read(6) == Ok(history.Part("", None, 6))
  assert read(7) == Error(history.InvalidNumber)
  assert history.read_result(store, turn_id:, result: 2, offset: 0, bytes: 3)
    == Error(history.InvalidNumber)
  assert history.read_result(store, turn_id:, result: 1, offset: 0, bytes: 4)
    == Error(history.UnknownResult)
  assert history.read_result(store, turn_id:, result: 9, offset: 0, bytes: 4)
    == Error(history.UnknownResult)
  assert history.read_result(store, turn_id: "", result: 2, offset: 0, bytes: 4)
    == Error(history.InvalidTurnId)
}

pub fn an_offset_between_character_boundaries_is_refused_test() -> Nil {
  assert handler.part("Жук", 1, 4) == Error(excerpt.NoBorder(1))
  assert handler.part("Жук", -1, 4) == Error(excerpt.NoBorder(-1))
}

pub fn the_parts_give_the_full_result_test() -> Nil {
  use #(content, bytes) <- qcheck.given(qcheck.tuple2(
    support.text(),
    qcheck.bounded_int(4, 300),
  ))
  assert join(content, 0, bytes, "") == content
}

fn join(content: String, offset: Int, bytes: Int, read: String) -> String {
  let assert Ok(part) = handler.part(content, offset, bytes)
  assert excerpt.size(part.content) <= bytes
  let read = read <> part.content
  case part.next {
    Some(next) -> join(content, next, bytes, read)
    None -> read
  }
}
