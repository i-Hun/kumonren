//// The change slice on a real PostgreSQL. `DATABASE_URL` must point at a
//// disposable database with every migration applied.

import gleam/list
import pog
import registry
import registry/db
import registry/db/sql

pub fn a_repeated_publish_changes_nothing_test() -> Nil {
  use db <- db.with_db
  let store = registry.postgres(db)
  let record = db.fresh()
  db.publish(store, record, 1, "a")
  let before = db.history(store, record)
  let answers =
    db.at_once(list.repeat(
      fn() { db.step(store, record, 1, "a", registry.Publish) },
      10,
    ))
  assert list.unique(answers) == [Ok(registry.Repeated)]
  assert db.history(store, record) == before
  let assert [version] = before.versions
  assert #(version.author, version.changed_by) == #("ann", "bob")
}

pub fn publish_and_reject_at_once_give_one_answer_test() -> Nil {
  use db <- db.with_db
  let store = registry.postgres(db)
  let record = db.fresh()
  let assert Ok(_) = db.start(store, record, 1, "a")
  let assert Ok(_) = db.step(store, record, 1, "a", registry.Submit)
  let answers =
    db.at_once([
      fn() { db.step(store, record, 1, "a", registry.Publish) },
      fn() { db.step(store, record, 1, "a", registry.Reject) },
    ])
  case answers {
    [Ok(registry.Done), refused] -> {
      assert refused == Error(registry.WrongState(registry.Published))
      assert db.states(store, record) == [#(1, registry.Published)]
    }
    _ -> {
      assert answers
        == [
          Error(registry.WrongState(registry.Rejected)),
          Ok(registry.Done),
        ]
      assert db.states(store, record) == [#(1, registry.Rejected)]
    }
  }
}

pub fn one_version_is_in_review_test() -> Nil {
  use db <- db.with_db
  let store = registry.postgres(db)
  let record = db.fresh()
  let assert Ok(_) = db.start(store, record, 1, "a")
  let assert Ok(_) = db.step(store, record, 1, "a", registry.Submit)
  let assert Ok(_) = db.start(store, record, 2, "b")
  assert db.step(store, record, 2, "b", registry.Submit)
    == Error(registry.ReviewBusy(1))
  let assert Error(pog.ConstraintViolated(
    constraint: "version_one_in_review",
    ..,
  )) = sql.force_state(db, record.scope, 2, "in_review")
  // A failed check frees the place and leaves its version rejected.
  let assert Ok(_) = db.step(store, record, 1, "a", registry.Reject)
  assert db.step(store, record, 2, "b", registry.Submit) == Ok(registry.Done)
  assert db.states(store, record)
    == [#(1, registry.Rejected), #(2, registry.InReview)]
}

pub fn only_the_text_that_was_seen_is_published_test() -> Nil {
  use db <- db.with_db
  let store = registry.postgres(db)
  let record = db.fresh()
  let assert Ok(_) = db.start(store, record, 1, "a")
  assert db.step(store, record, 1, "other", registry.Submit)
    == Error(registry.TextChanged)
  assert db.states(store, record) == [#(1, registry.Draft)]
}

pub fn nothing_is_published_past_the_review_test() -> Nil {
  use db <- db.with_db
  let store = registry.postgres(db)
  let record = db.fresh()
  let assert Ok(_) = db.start(store, record, 1, "a")
  assert db.step(store, record, 1, "a", registry.Publish)
    == Error(registry.WrongState(registry.Draft))
  let assert Error(pog.PostgresqlError(..)) =
    sql.force_state(db, record.scope, 1, "published")
  let assert Error(pog.PostgresqlError(..)) =
    sql.insert_version(db, record.scope, 2, "published")
  assert db.states(store, record) == [#(1, registry.Draft)]
}
