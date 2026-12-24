import gleam/option
import tasks/domain.{Attempt, BlockedBy, NeedsInput}
import tasks/end_attempt/handler
import tasks/fake
import tasks/ports

pub fn a_block_needs_a_note_test() -> Nil {
  let store = fake.unreachable()
  let attempt = Attempt("b", "t", 1)
  assert handler.handle(store, attempt, BlockedBy(NeedsInput, ""), option.None)
    == Error(ports.Refused(domain.Invalid("note")))
  assert handler.handle(
      store,
      Attempt("", "t", 1),
      domain.Finished,
      option.None,
    )
    == Error(ports.Refused(domain.Invalid("board_id")))
  assert handler.handle(store, attempt, domain.Released, option.None)
    == Error(fake.called)
}

pub fn a_result_with_a_zero_character_is_refused_test() -> Nil {
  assert handler.handle(
      fake.unreachable(),
      Attempt("b", "t", 1),
      domain.Finished,
      option.Some("a\u{0000}"),
    )
    == Error(ports.Refused(domain.Invalid("result")))
}
