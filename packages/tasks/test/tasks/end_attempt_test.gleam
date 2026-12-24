import tasks/domain.{Attempt, BlockedBy, NeedsInput}
import tasks/end_attempt/handler
import tasks/fake
import tasks/ports

pub fn a_block_needs_a_note_test() -> Nil {
  let store = fake.unreachable()
  let attempt = Attempt("b", "t", 1)
  assert handler.handle(store, attempt, BlockedBy(NeedsInput, ""))
    == Error(ports.Refused(domain.Invalid("note")))
  assert handler.handle(store, Attempt("", "t", 1), domain.Finished)
    == Error(ports.Refused(domain.Invalid("board_id")))
  assert handler.handle(store, attempt, domain.Released) == Error(fake.called)
}
