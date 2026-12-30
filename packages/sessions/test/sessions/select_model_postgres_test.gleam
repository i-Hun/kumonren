import gleam/list
import gleam/option.{type Option, None, Some}
import pog
import sessions
import sessions/support
import storage

fn in_transaction(
  database: pog.Connection,
  run: fn(pog.Connection) -> Result(value, sessions.Refusal),
) -> Result(value, sessions.Refusal) {
  storage.transaction(
    database,
    fn(failure) {
      case failure {
        storage.Unavailable -> sessions.TryAgain
        storage.Constraint(name) -> sessions.StoreDefect(name)
        storage.Defect(detail) -> sessions.StoreDefect(detail)
      }
    },
    run,
  )
}

fn bind(
  database: pog.Connection,
  session_id: String,
  model: String,
) -> Result(String, sessions.Refusal) {
  use transaction <- in_transaction(database)
  sessions.bind_model(transaction, session_id:, model:)
}

pub fn concurrent_choices_return_the_same_stored_model_test() -> Nil {
  use _, messages, database <- support.with_turns
  let session_id = support.fresh("model")
  assert sessions.session_model(database, session_id:) == Ok(None)
  assert bind(database, session_id, "early") == Error(sessions.UnknownSession)
  support.message(messages, session_id, "first")
  assert sessions.session_model(database, session_id:) == Ok(None)

  let models = ["one", "two", "one", "three"]
  let jobs =
    list.map(models, fn(model) { fn() { bind(database, session_id, model) } })
  let results = support.at_once(jobs)
  let assert Ok(Some(chosen)) = sessions.session_model(database, session_id:)
  assert list.contains(models, chosen)
  assert list.all(results, fn(result) { result == Ok(chosen) })
  support.message(messages, session_id, "next")
  assert bind(database, session_id, "other") == Ok(chosen)
  assert sessions.session_model(database, session_id:) == Ok(Some(chosen))
}

pub fn only_the_first_message_can_choose_a_model_test() -> Nil {
  use _, messages, database <- support.with_turns
  let session_id = support.fresh("first")
  support.message(messages, session_id, "first")
  let choose = fn(
    first: Bool,
    requested: Option(String),
    available: List(String),
  ) {
    use transaction <- in_transaction(database)
    sessions.select_model(
      transaction,
      session_id:,
      first:,
      requested:,
      read: fn() { sessions.session_model(transaction, session_id:) },
      available:,
    )
  }
  let both = ["a", "b"]
  assert choose(True, None, both) == Error(sessions.ModelNotSelected)
  assert choose(True, Some("bad"), both) == Error(sessions.ModelUnavailable)
  assert sessions.session_model(database, session_id:) == Ok(None)
  assert choose(True, Some("b"), both) == Ok(Nil)
  assert choose(False, Some("b"), both) == Ok(Nil)
  assert choose(False, None, both) == Ok(Nil)
  assert choose(False, Some("a"), ["a"]) == Error(sessions.OtherModel)
  assert choose(False, None, ["a"]) == Error(sessions.ModelUnavailable)
  assert sessions.session_model(database, session_id:) == Ok(Some("b"))
}

pub fn the_first_choice_preserves_a_bind_error_without_trying_the_old_model_test() -> Nil {
  use database <- support.with_unavailable
  let never = fn() { panic as "the first message does not read the old model" }
  assert sessions.select_model(database, "s", True, None, never, ["a"])
    == Error(sessions.ModelNotSelected)
  assert sessions.select_model(database, "s", True, Some("bad"), never, ["a"])
    == Error(sessions.ModelUnavailable)
  assert sessions.select_model(database, "s", True, Some("a"), never, ["a"])
    == Error(sessions.TryAgain)
}

pub fn an_unbound_older_session_cannot_be_assigned_a_model_test() -> Nil {
  use _, messages, database <- support.with_turns
  let session_id = support.fresh("legacy")
  support.message(messages, session_id, "old")
  let choose = fn(requested) {
    use transaction <- in_transaction(database)
    sessions.select_model(
      transaction,
      session_id,
      False,
      requested,
      fn() { sessions.session_model(transaction, session_id:) },
      ["old", "new"],
    )
  }
  assert choose(None) == Error(sessions.ModelUnavailable)
  assert choose(Some("old")) == Error(sessions.ModelUnavailable)
  assert choose(Some("new")) == Error(sessions.ModelUnavailable)
  assert sessions.session_model(database, session_id:) == Ok(None)
}
