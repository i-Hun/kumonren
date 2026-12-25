import gleam/list
import gleam/option.{type Option, None, Some}
import pog
import sessions
import sessions/support
import storage

fn in_transaction(
  db: pog.Connection,
  run: fn(pog.Connection) -> Result(value, sessions.Refusal),
) -> Result(value, sessions.Refusal) {
  storage.transaction(
    db,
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
  db: pog.Connection,
  session_id: String,
  model: String,
) -> Result(String, sessions.Refusal) {
  use tx <- in_transaction(db)
  sessions.bind_model(tx, session_id:, model:)
}

pub fn concurrent_choices_return_the_same_stored_model_test() -> Nil {
  use _, messages, db <- support.with_turns
  let session_id = support.fresh("model")
  assert sessions.session_model(db, session_id:) == Ok(None)
  assert bind(db, session_id, "early") == Error(sessions.UnknownSession)
  support.message(messages, session_id, "first")
  assert sessions.session_model(db, session_id:) == Ok(None)

  let models = ["one", "two", "one", "three"]
  let jobs =
    list.map(models, fn(model) { fn() { bind(db, session_id, model) } })
  let results = support.at_once(jobs)
  let assert Ok(Some(chosen)) = sessions.session_model(db, session_id:)
  assert list.contains(models, chosen)
  assert list.all(results, fn(result) { result == Ok(chosen) })
  support.message(messages, session_id, "next")
  assert bind(db, session_id, "other") == Ok(chosen)
  assert sessions.session_model(db, session_id:) == Ok(Some(chosen))
}

pub fn only_the_first_message_can_choose_a_model_test() -> Nil {
  use _, messages, db <- support.with_turns
  let session_id = support.fresh("first")
  support.message(messages, session_id, "first")
  let choose = fn(
    first: Bool,
    requested: Option(String),
    available: List(String),
  ) {
    use tx <- in_transaction(db)
    sessions.select_model(
      tx,
      session_id:,
      first:,
      requested:,
      read: fn() { sessions.session_model(tx, session_id:) },
      available:,
    )
  }
  let both = ["a", "b"]
  assert choose(True, None, both) == Error(sessions.ModelNotSelected)
  assert choose(True, Some("bad"), both) == Error(sessions.ModelUnavailable)
  assert sessions.session_model(db, session_id:) == Ok(None)
  assert choose(True, Some("b"), both) == Ok(Nil)
  assert choose(False, Some("b"), both) == Ok(Nil)
  assert choose(False, None, both) == Ok(Nil)
  assert choose(False, Some("a"), ["a"]) == Error(sessions.OtherModel)
  assert choose(False, None, ["a"]) == Error(sessions.ModelUnavailable)
  assert sessions.session_model(db, session_id:) == Ok(Some("b"))
}

pub fn an_unbound_older_session_cannot_be_assigned_a_model_test() -> Nil {
  use _, messages, db <- support.with_turns
  let session_id = support.fresh("legacy")
  support.message(messages, session_id, "old")
  let choose = fn(requested) {
    use tx <- in_transaction(db)
    sessions.select_model(
      tx,
      session_id,
      False,
      requested,
      fn() { sessions.session_model(tx, session_id:) },
      ["old", "new"],
    )
  }
  assert choose(None) == Error(sessions.ModelUnavailable)
  assert choose(Some("old")) == Error(sessions.ModelUnavailable)
  assert choose(Some("new")) == Error(sessions.ModelUnavailable)
  assert sessions.session_model(db, session_id:) == Ok(None)
}
