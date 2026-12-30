//// The module through its public file on a real PostgreSQL with every
//// migration applied.

import envoy
import gleam/dict
import gleam/erlang/process
import gleam/list
import installation
import pog
import storage

fn with_db(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, 4)
  let assert Ok(started) = pog.start(config)
  run(started.data)
  process.send_exit(started.pid)
}

fn seals() -> installation.Seals {
  installation.seals(
    seal: fn(_, value) { Ok("sealed " <> value) },
    open: fn(_, value) {
      case value {
        "sealed " <> open -> Ok(open)
        _ -> Error(installation.unsealable)
      }
    },
  )
}

/// One test, because the store is one for the installation.
pub fn save_replace_and_apply_test() -> Nil {
  use database <- with_db
  let save = fn(replaced, values) {
    let assert Ok(revision) =
      installation.save(database, seals(), replaced:, values:)
    revision
  }
  let load = fn() {
    let assert Ok(found) = installation.load(database, seals())
    found
  }
  let first = save([], [#("KUMONREN_MODEL", "a"), #("KUMONREN_MODEL_KEY", "k")])
  let before = load()
  assert before.revision == first
  assert before.values
    == dict.from_list([
      #("KUMONREN_MODEL", "a"),
      #("KUMONREN_MODEL_KEY", "k"),
    ])
  let broken =
    installation.seals(
      seal: fn(_, _) { Error(installation.unsealable) },
      open: fn(_, value) { Ok(value) },
    )
  assert installation.save(
      database,
      broken,
      replaced: ["KUMONREN_MODEL"],
      values: [#("KUMONREN_MODEL_KEY", "new")],
    )
    == Error(installation.NotSealed)
  assert load() == before
  // A replaced name that gets no value is gone; others stay.
  let second = save(["KUMONREN_MODEL_KEY"], [#("KUMONREN_MODEL", "b")])
  assert second == first + 1
  assert load().values == dict.from_list([#("KUMONREN_MODEL", "b")])
  assert load().applied < second
  assert installation.mark_applied(database, second) == Ok(Nil)
  assert load().applied == second
  // Saves at the same time each get their own revision.
  let done = process.new_subject()
  list.each([1, 2, 3, 4], fn(_) {
    process.spawn(fn() {
      process.send(done, save([], [#("KUMONREN_MODEL", "c")]))
    })
  })
  let revisions =
    list.filter_map([1, 2, 3, 4], fn(_) { process.receive(done, 5000) })
  assert list.length(list.unique(revisions)) == 4
  let _ = save(installation.names(), [])
  assert installation.keep_latest(database, "1.2.3") == Ok(Nil)
  assert installation.latest(database) == Ok("1.2.3")
  assert load().values == dict.new()
}
