//// The change slice on a real PostgreSQL. `DATABASE_URL` must point at a
//// disposable database with every migration applied.

import gleam/list
import gleam/option.{Some}
import pog
import registry
import registry/database
import registry/database/sql

pub fn a_repeated_publish_changes_nothing_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  database.publish(store, record, 1, "a")
  let before = database.history(store, record)
  let answers =
    database.at_once(list.repeat(
      fn() { database.step(store, record, 1, "a", registry.Publish) },
      10,
    ))
  assert list.unique(answers) == [Ok(registry.Repeated)]
  assert database.history(store, record) == before
  let assert [version] = before.versions
  assert #(version.author, version.changed_by) == #("ann", "bob")
}

pub fn publish_and_reject_at_once_give_one_answer_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  let assert Ok(_) = database.start(store, record, 1, "a")
  let assert Ok(_) = database.step(store, record, 1, "a", registry.Submit)
  let answers =
    database.at_once([
      fn() { database.step(store, record, 1, "a", registry.Publish) },
      fn() { database.step(store, record, 1, "a", registry.Reject) },
    ])
  case answers {
    [Ok(registry.Done), refused] -> {
      assert refused == Error(registry.WrongState(registry.Published))
      assert database.states(store, record) == [#(1, registry.Published)]
    }
    _ -> {
      assert answers
        == [
          Error(registry.WrongState(registry.Rejected)),
          Ok(registry.Done),
        ]
      assert database.states(store, record) == [#(1, registry.Rejected)]
    }
  }
}

pub fn a_rejected_version_cannot_be_changed_or_labelled_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  let assert Ok(registry.Done) = database.start(store, record, 1, "a")
  let assert Ok(registry.Done) =
    database.step(store, record, 1, "a", registry.Submit)
  let assert Ok(registry.Done) =
    database.step(store, record, 1, "a", registry.Reject)
  let refusal = Error(registry.WrongState(registry.Rejected))
  assert database.step(store, record, 1, "a", registry.Publish) == refusal
  assert database.move(store, record, 1, 0, "ann") == refusal
  assert registry.save_draft(
      store,
      scopes: [record.scope],
      record:,
      version: 1,
      body: "b",
      seen: Some(database.digest("a")),
      person: "ann",
    )
    == refusal
}

pub fn one_version_is_in_review_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  let assert Ok(_) = database.start(store, record, 1, "a")
  let assert Ok(_) = database.step(store, record, 1, "a", registry.Submit)
  let assert Ok(_) = database.start(store, record, 2, "b")
  assert database.step(store, record, 2, "b", registry.Submit)
    == Error(registry.ReviewBusy(1))
  let assert Error(pog.ConstraintViolated(
    constraint: "version_one_in_review",
    ..,
  )) = sql.force_state(database, record.scope, 2, "in_review")
  // A failed check frees the place and leaves its version rejected.
  let assert Ok(_) = database.step(store, record, 1, "a", registry.Reject)
  assert database.step(store, record, 2, "b", registry.Submit)
    == Ok(registry.Done)
  assert database.states(store, record)
    == [#(1, registry.Rejected), #(2, registry.InReview)]
}

pub fn only_the_text_that_was_seen_is_published_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  let assert Ok(_) = database.start(store, record, 1, "a")
  assert database.step(store, record, 1, "other", registry.Submit)
    == Error(registry.TextChanged)
  assert database.states(store, record) == [#(1, registry.Draft)]
}

pub fn nothing_is_published_past_the_review_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  let assert Ok(_) = database.start(store, record, 1, "a")
  assert database.step(store, record, 1, "a", registry.Publish)
    == Error(registry.WrongState(registry.Draft))
  let assert Error(pog.PostgresqlError(..)) =
    sql.force_state(database, record.scope, 1, "published")
  let assert Error(pog.PostgresqlError(..)) =
    sql.insert_version(database, record.scope, 2, "published")
  assert database.states(store, record) == [#(1, registry.Draft)]
}
