import gleam/option.{None, Some}
import sessions/refusal
import sessions/select_model/handler

pub fn invalid_first_choice_is_refused_before_binding_test() -> Nil {
  let unavailable = fn(_) { Error(refusal.TryAgain) }
  assert handler.handle(unavailable, True, None, "a", ["a"])
    == Error(handler.ModelNotSelected)
  assert handler.handle(unavailable, True, Some("bad"), "a", ["a"])
    == Error(handler.ModelUnavailable)
  assert handler.handle(unavailable, True, Some("a"), "a", ["a"])
    == Error(handler.BindingFailed(refusal.TryAgain))
}

pub fn a_bound_session_can_outlive_the_legacy_model_test() -> Nil {
  let bound = fn(_) { Ok("kept") }
  assert handler.handle(bound, False, None, "gone", ["kept"]) == Ok(Nil)
  assert handler.handle(bound, False, Some("gone"), "gone", ["kept"])
    == Error(handler.OtherModel)
  assert handler.handle(bound, False, None, "gone", ["another"])
    == Error(handler.ModelUnavailable)
}
