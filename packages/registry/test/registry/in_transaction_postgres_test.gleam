//// Writes inside the transaction of a caller, on a real PostgreSQL.
//// `DATABASE_URL` must point at a disposable database with every migration
//// applied.

import gleam/list
import pog
import registry
import registry/database

type Decision {
  ChangedMind
}

pub fn the_caller_decides_whether_it_counts_test() -> Nil {
  use database <- database.with_db
  let store = registry.postgres(database)
  let record = database.fresh()
  let work = fn(end: Result(Nil, Decision)) {
    pog.transaction(database, fn(transaction) {
      let inside = registry.in_transaction(transaction)
      database.publish(inside, record, 1, "a")
      let assert Ok(_) = database.move(inside, record, 1, 0, "ann")
      let assert Ok(_) = database.start(inside, record, 2, "b")
      assert database.states(inside, record)
        == [#(1, registry.Published), #(2, registry.Draft)]
      assert database.moves(inside, record) == [#(1, "ann")]
      assert database.text(inside, record, registry.Labelled("production"))
        == Ok("a")
      let assert Ok([#(labelled_record, labelled)]) =
        registry.list_labelled(
          inside,
          scopes: [record.scope],
          kind: registry.Skill,
          singles: [],
          label: "production",
        )
      assert #(labelled_record, labelled.number) == #(record, 1)
      let assert Ok([#(newest_record, newest)]) =
        registry.list_newest(
          inside,
          scopes: [record.scope],
          kind: registry.Skill,
        )
      assert #(newest_record, newest.number) == #(record, 2)
      assert registry.read_history(store, scopes: [record.scope], record:)
        == Error(registry.NotFound)
      end
    })
  }
  assert work(Error(ChangedMind))
    == Error(pog.TransactionRolledBack(ChangedMind))
  assert registry.read_history(store, scopes: [record.scope], record:)
    == Error(registry.NotFound)
  assert work(Ok(Nil)) == Ok(Nil)
  assert database.states(store, record)
    == [#(1, registry.Published), #(2, registry.Draft)]
  assert database.moves(store, record) == [#(1, "ann")]
}

pub fn an_unavailable_connection_is_retryable_test() -> Nil {
  use database <- database.with_read_only_pool
  let store = registry.postgres(database)
  let record = database.fresh()
  let assert Ok(Nil) =
    pog.transaction(database, fn(_) {
      assert database.start(store, record, 1, "a") == Error(registry.TryAgain)
      assert registry.read_history(store, scopes: [record.scope], record:)
        == Error(registry.TryAgain)
      assert_storage_refusal(store, record, registry.TryAgain)
      Ok(Nil)
    })
  Nil
}

pub fn a_database_defect_is_not_retryable_test() -> Nil {
  use database <- database.with_read_only_pool
  let store = registry.postgres(database)
  let record = database.fresh()
  assert database.start(store, record, 1, "a")
    == Error(registry.Failed("25006 read_only_sql_transaction"))
}

pub fn an_aborted_transaction_is_not_retryable_test() -> Nil {
  use database <- database.with_db
  let record = database.fresh()
  let result =
    pog.transaction(database, fn(transaction) {
      // Fail this transaction without changing any data or shared schema.
      let assert Error(pog.PostgresqlError(code: "22012", ..)) =
        pog.query("select 1 / 0")
        |> pog.execute(transaction)
      assert_storage_refusal(
        registry.in_transaction(transaction),
        record,
        registry.Failed("25P02 in_failed_sql_transaction"),
      )
      Error(ChangedMind)
    })
  assert result == Error(pog.TransactionRolledBack(ChangedMind))
}

fn assert_storage_refusal(
  store: registry.Store,
  record: registry.Record,
  refusal: registry.Refusal,
) -> Nil {
  let scopes = [record.scope]
  assert database.step(store, record, 1, "a", registry.Submit) == Error(refusal)
  assert database.move(store, record, 1, 0, "ann") == Error(refusal)
  let selectors = [registry.Numbered(1), registry.Labelled("production")]
  list.each(selectors, fn(selector) {
    assert registry.read_version(store, scopes:, record:, selector:)
      == Error(refusal)
  })
  assert registry.list_labelled(
      store,
      scopes:,
      kind: registry.Skill,
      singles: [],
      label: "production",
    )
    == Error(refusal)
  assert registry.list_newest(store, scopes:, kind: registry.Skill)
    == Error(refusal)
}

pub fn the_resource_identity_belongs_to_one_lifetime_test() -> Nil {
  use database <- database.with_db
  let record = database.fresh()
  let scopes = [record.scope]
  let assert Ok(original) =
    pog.transaction(database, fn(transaction) {
      let store = registry.in_transaction(transaction)
      database.publish(store, record, 1, "a")
      registry.resource_id(transaction, scopes:, record:)
    })
  assert registry.resource_id(database, scopes: [], record:)
    == Error(registry.NotFound)
  let store = registry.postgres(database)
  let assert Ok(registry.Done) = database.move(store, record, 1, 0, "ann")
  let assert Ok(registry.Done) = database.start(store, record, 2, "b")
  assert registry.resource_id(database, scopes:, record:) == Ok(original)
  let assert Ok(_) =
    pog.transaction(database, registry.erase_scope(_, scope: record.scope))
  assert registry.resource_id(database, scopes:, record:)
    == Error(registry.NotFound)
  database.publish(store, record, 1, "a")
  let assert Ok(recreated) = registry.resource_id(database, scopes:, record:)
  assert recreated != original
}
