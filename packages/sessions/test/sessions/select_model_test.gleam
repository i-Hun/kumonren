import gleam/option.{None, Some}
import sessions/refusal
import sessions/select_model/handler

pub fn invalid_first_choice_is_refused_before_binding_test() -> Nil {
  let unavailable = fn(_) { Error(refusal.TryAgain) }
  let read = fn() { Ok(Some("other")) }
  assert handler.handle(unavailable, True, None, read, ["a"])
    == Error(handler.ModelNotSelected)
  assert handler.handle(unavailable, True, Some("bad"), read, ["a"])
    == Error(handler.ModelUnavailable)
  assert handler.handle(unavailable, True, Some("a"), read, ["a"])
    == Error(handler.StoreFailed(refusal.TryAgain))
}

pub fn a_bound_session_can_outlive_the_legacy_model_test() -> Nil {
  let bind = fn(_) { Error(refusal.TryAgain) }
  let read = fn() { Ok(Some("kept")) }
  assert handler.handle(bind, False, None, read, ["kept"]) == Ok(Nil)
  assert handler.handle(bind, False, Some("gone"), read, ["kept"])
    == Error(handler.OtherModel)
  assert handler.handle(bind, False, None, read, ["another"])
    == Error(handler.ModelUnavailable)
  assert handler.handle(bind, False, None, fn() { Error(refusal.TryAgain) }, [
      "kept",
    ])
    == Error(handler.StoreFailed(refusal.TryAgain))
}
