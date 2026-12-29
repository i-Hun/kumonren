//// When the engine may repeat a model request.

import hub/refused_call
import hub/reply
import wisp/simulate

/// The answer is paid and nobody has it: a repeat would buy it again.
pub fn a_paid_answer_that_was_not_saved_is_not_asked_for_again_test() -> Nil {
  let busy = reply.problem("try_again", 503)
  let unsaved = refused_call.after_answer(busy, saved: False)
  assert unsaved.status == 502
  assert simulate.read_body(unsaved) == "{\"error\":\"outcome_unknown\"}"
  // A saved one is read by the repeat.
  assert refused_call.after_answer(busy, saved: True) == busy
  let answered = reply.ok([], 200)
  assert refused_call.after_answer(answered, saved: False) == answered
}
