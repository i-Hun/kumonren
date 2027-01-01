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
  // Only one check made against this revision can change it.
  let langfuse = fn(value) {
    [
      #("KUMONREN_LANGFUSE_URL", "https://traces.example.test"),
      #("KUMONREN_LANGFUSE_PUBLIC_KEY", "pk-" <> value),
      #("KUMONREN_LANGFUSE_SECRET_KEY", "sk-" <> value),
    ]
  }
  let compare = fn(value) {
    installation.save_if_current(
      database,
      seals(),
      revision: second,
      replaced: [],
      values: langfuse(value),
    )
  }
  let compared = process.new_subject()
  list.each(["candidate-1", "candidate-2"], fn(value) {
    process.spawn(fn() { process.send(compared, #(value, compare(value))) })
  })
  let outcomes =
    list.map([1, 2], fn(_) {
      let assert Ok(outcome) = process.receive(compared, 5000)
      outcome
    })
  let third = second + 1
  let assert [winner] =
    list.filter_map(outcomes, fn(pair) {
      case pair.1 {
        Ok(revision) if revision == third -> Ok(pair.0)
        _ -> Error(Nil)
      }
    })
  assert list.count(outcomes, fn(pair) { pair.1 == Error(installation.Changed) })
    == 1
  assert load().values
    == dict.from_list([#("KUMONREN_MODEL", "b"), ..langfuse(winner)])
  assert load().revision == third
  let without_key =
    installation.seals(
      seal: fn(_, _) { Error(installation.unsealable) },
      open: fn(_, _) { Error(installation.unsealable) },
    )
  let assert Ok(locked) = installation.load(database, without_key)
  assert locked.values
    == dict.from_list([
      #("KUMONREN_MODEL", "b"),
      #("KUMONREN_LANGFUSE_URL", "https://traces.example.test"),
    ])
  assert locked.closed
    == ["KUMONREN_LANGFUSE_PUBLIC_KEY", "KUMONREN_LANGFUSE_SECRET_KEY"]
  // Sealed again it is the same save, and only what was read is replaced.
  let public = "KUMONREN_LANGFUSE_PUBLIC_KEY"
  let assert Ok([#(name, before), _]) = installation.sealed(database)
  assert name == public
  assert installation.replace_sealed(database, name, "another", "x")
    == Ok(False)
  assert installation.replace_sealed(database, name, before, "sealed again")
    == Ok(True)
  assert load().revision == third
  assert dict.get(load().values, public) == Ok("again")
  assert installation.replace_sealed(database, name, "sealed again", before)
    == Ok(True)
  // Disabling keeps explicit blank rows, not missing rows that would inherit
  // credentials from the environment.
  let disabled = list.map(langfuse(winner), fn(entry) { #(entry.0, "") })
  assert installation.save_if_current(
      database,
      seals(),
      revision: third,
      replaced: [],
      values: disabled,
    )
    == Ok(third + 1)
  assert compare(winner) == Error(installation.Changed)
  let assert Ok(after_disable) = installation.load(database, without_key)
  assert after_disable.values
    == dict.from_list([#("KUMONREN_MODEL", "b"), ..disabled])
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
