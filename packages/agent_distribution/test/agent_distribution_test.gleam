//// The public receipt API against a migrated, disposable PostgreSQL database.

import agent_distribution as ledger
import envoy
import gleam/erlang/process
import gleam/int
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleeunit
import pog
import storage

pub fn main() -> Nil {
  gleeunit.main()
}

pub fn receipts_belong_to_their_owner_until_erased_test() -> Nil {
  use database <- with_database
  let prefix =
    "distribution-ledger-" <> int.to_string(int.random(1_000_000_000))
  let owner = prefix <> "-owner"
  let another = prefix <> "-another"
  let receipt =
    ledger.State(
      name: "notes",
      source: "https://git.example.test/demo/notes",
      commit: string.repeat("a", 40),
      reviewed: string.repeat("b", 64),
      approval: string.repeat("c", 64),
      revision: 1,
      entries: [
        ledger.Entry("instructions", "personal", string.repeat("d", 64), "1"),
        ledger.Entry("skill", "notes", string.repeat("e", 64), "notes/1"),
      ],
    )
  let other_receipt = ledger.State(..receipt, name: "another", entries: [])

  assert ledger.find(database, owner) == Ok(None)
  assert for_owner(database, owner, ledger.save(_, owner, receipt)) == Ok(Nil)
  assert ledger.find(database, owner) == Ok(Some(receipt))
  assert ledger.find(database, another) == Ok(None)

  assert for_owner(database, another, ledger.save(_, another, other_receipt))
    == Ok(Nil)
  assert ledger.find(database, owner) == Ok(Some(receipt))
  assert ledger.find(database, another) == Ok(Some(other_receipt))

  assert for_owner(database, owner, ledger.erase(_, owner)) == Ok(Nil)
  assert ledger.find(database, owner) == Ok(None)
  assert ledger.find(database, another) == Ok(Some(other_receipt))
  assert for_owner(database, another, ledger.erase(_, another)) == Ok(Nil)
}

fn with_database(run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let name = process.new_name("distribution_ledger_test")
  let assert Ok(config) = storage.pool(name, url, 2)
  let assert Ok(started) = pog.start(config)
  run(started.data)
  process.send_exit(started.pid)
}

fn for_owner(
  database: pog.Connection,
  owner: String,
  write: fn(pog.Connection) -> Result(Nil, storage.Failure),
) -> Result(Nil, storage.Failure) {
  use transaction <- storage.transaction(database, fn(failure) { failure })
  use Nil <- result.try(ledger.hold(transaction, owner))
  write(transaction)
}
