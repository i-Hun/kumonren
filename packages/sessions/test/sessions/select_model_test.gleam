import gleam/option.{None, Some}
import sessions
import sessions/support

pub fn a_bound_session_can_outlive_the_legacy_model_test() -> Nil {
  let database = support.offline()
  let read = fn() { Ok(Some("kept")) }
  assert sessions.select_model(database, "s", False, None, read, ["kept"])
    == Ok(Nil)
  assert sessions.select_model(database, "s", False, Some("gone"), read, [
      "kept",
    ])
    == Error(sessions.OtherModel)
  assert sessions.select_model(database, "s", False, None, read, ["another"])
    == Error(sessions.ModelUnavailable)
  assert sessions.select_model(
      database,
      "s",
      False,
      None,
      fn() { Error(sessions.TryAgain) },
      ["kept"],
    )
    == Error(sessions.TryAgain)
}
