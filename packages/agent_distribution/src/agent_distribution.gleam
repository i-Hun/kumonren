//// The reviewed source and the resources it manages for one person. A receipt
//// contains no instructions, prompts, server definitions or credentials.

import agent_distribution/ledger/sql
import gleam/dynamic/decode
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import storage

pub type Entry {
  Entry(kind: String, name: String, digest: String, locator: String)
}

pub type State {
  State(
    name: String,
    source: String,
    commit: String,
    reviewed: String,
    approval: String,
    revision: Int,
    entries: List(Entry),
  )
}

/// Hold through the transaction that saves or erases the person's resources.
pub fn hold(
  transaction: pog.Connection,
  owner: String,
) -> Result(Nil, storage.Failure) {
  sql.hold(transaction, owner) |> done
}

pub fn find(
  database: pog.Connection,
  owner: String,
) -> Result(Option(State), storage.Failure) {
  use found <- result.try(
    sql.find(database, owner) |> result.map_error(storage.failure),
  )
  case found.rows {
    [] -> Ok(None)
    [row] -> {
      use entries <- result.map(
        json.parse(row.entries, decode.list(entry_decoder()))
        |> result.replace_error(bad_receipt),
      )
      Some(State(
        row.name,
        row.source,
        row.commit_id,
        row.reviewed,
        row.approval,
        row.revision,
        entries,
      ))
    }
    [_, _, ..] -> Error(bad_receipt)
  }
}

pub fn save(
  transaction: pog.Connection,
  owner: String,
  state: State,
) -> Result(Nil, storage.Failure) {
  let entries = json.array(state.entries, entry_json) |> json.to_string
  use saved <- result.try(
    sql.save(
      transaction,
      owner,
      state.name,
      state.source,
      state.commit,
      state.reviewed,
      state.approval,
      state.revision,
      entries,
    )
    |> result.map_error(storage.failure),
  )
  case saved.rows {
    [_] -> Ok(Nil)
    _ -> Error(bad_receipt)
  }
}

pub fn erase(
  transaction: pog.Connection,
  owner: String,
) -> Result(Nil, storage.Failure) {
  sql.erase(transaction, owner) |> done
}

const bad_receipt = storage.Defect("invalid distribution receipt")

fn done(written: Result(a, pog.QueryError)) -> Result(Nil, storage.Failure) {
  written |> result.replace(Nil) |> result.map_error(storage.failure)
}

fn entry_decoder() -> decode.Decoder(Entry) {
  use kind <- decode.field("kind", decode.string)
  use name <- decode.field("name", decode.string)
  use digest <- decode.field("digest", decode.string)
  use locator <- decode.field("locator", decode.string)
  decode.success(Entry(kind, name, digest, locator))
}

fn entry_json(entry: Entry) -> json.Json {
  json.object([
    #("kind", json.string(entry.kind)),
    #("name", json.string(entry.name)),
    #("digest", json.string(entry.digest)),
    #("locator", json.string(entry.locator)),
  ])
}
