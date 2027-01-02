//// Helpers of the mcp_hub tests: the frozen reports, an independent JSON walk
//// and a scanner for the tokens of fields outside the white list.

import envoy
import gleam/dict
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import mcp_hub
import mcp_hub/sql
import pog
import simplifile
import storage

/// Relative to the package directory, where `gleam test` runs.
const frozen_dir = "../../test/fixtures/compare_reports/"

/// Names that may leave the module.
const allowed_names = [
  "report_id",
  "period",
  "from",
  "to",
  "unit",
  "rows",
  "store",
  "sessions",
  "revenue_rub",
  "promo_redemptions",
  "returns",
]

const integer_names = ["sessions", "revenue_rub", "promo_redemptions", "returns"]

pub fn frozen(name: String) -> String {
  let assert Ok(body) = simplifile.read(frozen_dir <> name)
  body
}

/// A JSON value read without the report decoder, so a test walks the source.
pub type Value {
  Text(String)
  Number(Int)
  Decimal(Float)
  Truth(Bool)
  Items(List(Value))
  Fields(List(#(String, Value)))
  Other
}

pub fn decode_value(source: String) -> Value {
  let assert Ok(value) = json.parse(from: source, using: value_decoder())
  value
}

fn value_decoder() -> decode.Decoder(Value) {
  decode.recursive(fn() {
    decode.one_of(decode.map(decode.string, Text), or: [
      decode.map(decode.int, Number),
      decode.map(decode.float, Decimal),
      decode.map(decode.bool, Truth),
      decode.map(decode.list(value_decoder()), Items),
      decode.map(decode.dict(decode.string, value_decoder()), fn(fields) {
        Fields(dict.to_list(fields))
      }),
      decode.map(decode.dynamic, fn(_) { Other }),
    ])
  })
}

fn field(fields: List(#(String, Value)), name: String) -> Option(Value) {
  case list.find(fields, fn(entry) { entry.0 == name }) {
    Ok(entry) -> Some(entry.1)
    Error(Nil) -> None
  }
}

/// Every pointer of an integer that the white list allows, found by walking the
/// source. It does not use the report decoder.
pub fn source_pointers(source: String) -> List(#(String, Int)) {
  rows_of(source)
  |> list.index_map(fn(row, index) { row_pointers(row, index) })
  |> list.flatten
}

fn row_pointers(row: Value, index: Int) -> List(#(String, Int)) {
  list.filter_map(integer_names, fn(name) {
    case field(fields_of(row), name) {
      Some(Number(value)) ->
        Ok(#("/rows/" <> int.to_string(index) <> "/" <> name, value))
      None
      | Some(Text(_))
      | Some(Decimal(_))
      | Some(Truth(_))
      | Some(Items(_))
      | Some(Fields(_))
      | Some(Other) -> Error(Nil)
    }
  })
}

/// The rows of a report, none when the source has no list of them.
fn rows_of(source: String) -> List(Value) {
  case field(fields_of(decode_value(source)), "rows") {
    Some(Items(rows)) -> rows
    None
    | Some(Text(_))
    | Some(Number(_))
    | Some(Decimal(_))
    | Some(Truth(_))
    | Some(Fields(_))
    | Some(Other) -> []
  }
}

/// The fields of an object, none for any other value.
fn fields_of(value: Value) -> List(#(String, Value)) {
  case value {
    Fields(fields) -> fields
    Text(_) | Number(_) | Decimal(_) | Truth(_) | Items(_) | Other -> []
  }
}

/// Whether a value stands under a field that is not on the white list.
type Part {
  Permitted
  Forbidden
}

type Collected {
  Collected(names: List(String), allowed: List(String), hidden: List(String))
}

/// Field names outside the white list and the strings and integers found only
/// under them. A number that also stands under a white-listed field is not a
/// leak token. Floats are not used by the fixtures and not collected.
pub fn forbidden_tokens(source: String) -> List(String) {
  let collected =
    collect(decode_value(source), Permitted, Collected([], [], []))
  let values =
    collected.hidden
    |> list.filter(fn(value) { !list.contains(collected.allowed, value) })
  list.unique(list.append(collected.names, values))
}

fn collect(value: Value, part: Part, acc: Collected) -> Collected {
  case value {
    Fields(fields) ->
      list.fold(fields, acc, fn(acc, entry) {
        let #(name, child) = entry
        case list.contains(allowed_names, name) {
          True -> collect(child, part, acc)
          False ->
            Collected(..acc, names: list.prepend(acc.names, name))
            |> collect(child, Forbidden, _)
        }
      })
    Items(items) ->
      list.fold(items, acc, fn(acc, item) { collect(item, part, acc) })
    Text(text) -> collect_token(text, part, acc)
    Number(value) -> collect_token(int.to_string(value), part, acc)
    Decimal(_) | Truth(_) | Other -> acc
  }
}

fn collect_token(token: String, part: Part, acc: Collected) -> Collected {
  case part {
    Forbidden -> Collected(..acc, hidden: list.prepend(acc.hidden, token))
    Permitted -> Collected(..acc, allowed: list.prepend(acc.allowed, token))
  }
}

/// The store names of the rows in a text, in their order.
pub fn row_stores(source: String) -> List(String) {
  list.filter_map(rows_of(source), store_name)
}

type NoStoreName {
  NoStoreName
}

fn store_name(row: Value) -> Result(String, NoStoreName) {
  case field(fields_of(row), "store") {
    Some(Text(name)) -> Ok(name)
    None
    | Some(Number(_))
    | Some(Decimal(_))
    | Some(Truth(_))
    | Some(Items(_))
    | Some(Fields(_))
    | Some(Other) -> Error(NoStoreName)
  }
}

/// The tokens that a text holds. An integer token must stand alone, so `12`
/// is not found inside `1200`; other tokens are found as substrings.
pub fn scan(text: String, tokens: List(String)) -> List(String) {
  list.filter(tokens, fn(token) { is_there(text, token) })
  |> list.unique
}

fn is_there(text: String, token: String) -> Bool {
  case is_integer_token(token) {
    True -> integer_there(text, token)
    False -> string.contains(text, token)
  }
}

fn is_integer_token(token: String) -> Bool {
  let characters = string.to_graphemes(token)
  !list.is_empty(characters)
  && list.all(characters, fn(character) {
    string.contains("0123456789-", character)
  })
}

fn integer_there(text: String, token: String) -> Bool {
  let characters = string.to_graphemes(text)
  let token = string.to_graphemes(token)
  integer_from(characters, token, 0)
}

fn integer_from(
  characters: List(String),
  token: List(String),
  index: Int,
) -> Bool {
  let length = list.length(token)
  let window = characters |> list.drop(index) |> list.take(length)
  case window == token {
    False ->
      index + 1 < list.length(characters)
      && integer_from(characters, token, index + 1)
    True ->
      boundary(characters, index - 1)
      && boundary(characters, index + length)
      || integer_from(characters, token, index + 1)
  }
}

fn boundary(characters: List(String), index: Int) -> Bool {
  case list.drop(characters, index) |> list.first {
    Ok(character) -> !string.contains("0123456789.-+", character)
    Error(Nil) -> True
  }
}

pub fn with_store(
  run: fn(mcp_hub.DocumentStore, pog.Connection) -> Nil,
) -> Nil {
  use database <- with_database
  run(mcp_hub.postgres(database), database)
}

pub fn with_database(run: fn(pog.Connection) -> Nil) -> Nil {
  with_pool(10, run)
}

pub fn with_pool(size: Int, run: fn(pog.Connection) -> Nil) -> Nil {
  let assert Ok(url) = envoy.get("DATABASE_URL")
  let assert Ok(config) = storage.pool(process.new_name("test_pool"), url, size)
  let assert Ok(started) = pog.start(config)
  run(started.data)
  // Pools that stay open would use up the connections of the server.
  process.send_exit(started.pid)
}

/// No database call should be made with this handle.
pub fn no_database() -> pog.Connection {
  pog.named_connection(process.new_name("no_document_pool"))
}

/// An active pool with no connections returns a typed failure on checkout.
pub fn with_unavailable_database(run: fn(pog.Connection) -> Nil) -> Nil {
  let config =
    pog.default_config(process.new_name("unavailable_pool"))
    |> pog.port(0)
    |> pog.pool_size(0)
    |> pog.queue_target(10)
    |> pog.queue_interval(20)
  let assert Ok(started) = pog.start(config)
  run(started.data)
  process.send_exit(started.pid)
}

pub fn backend_pid(database: pog.Connection) -> Int {
  let assert Ok(pog.Returned(rows: [row], ..)) = sql.current_backend(database)
  row.pid
}

/// Returns an early reply, or `None` if PostgreSQL confirms the waiter is blocked.
pub fn await_lock(
  database: pog.Connection,
  blocker: Int,
  waiter: Int,
  completion: Subject(value),
  attempts: Int,
) -> Option(value) {
  let assert True = attempts > 0
  let assert Ok(pog.Returned(rows: [row], ..)) =
    sql.blocked_by(database, blocker, waiter)
  case row.blocked {
    True -> None
    False ->
      case process.receive(completion, within: 10) {
        Ok(reply) -> Some(reply)
        Error(Nil) ->
          await_lock(database, blocker, waiter, completion, attempts - 1)
      }
  }
}

/// Runs every job at the same time and returns all results.
pub fn at_once(jobs: List(fn() -> result)) -> List(result) {
  let inbox: Subject(result) = process.new_subject()
  list.each(jobs, fn(job) { process.spawn(fn() { process.send(inbox, job()) }) })
  list.map(jobs, fn(_) {
    let assert Ok(result) = process.receive(inbox, within: 10_000)
    result
  })
}

pub fn fresh_turn() -> String {
  "turn-" <> int.to_string(int.random(1_000_000_000))
}

pub fn fresh_name() -> String {
  "doc-" <> int.to_string(int.random(1_000_000_000))
}

/// The value of a white-listed pointer of a report body, found independently.
pub fn value_at(source: String, pointer: String) -> Int {
  let assert Ok(#(_, value)) =
    source_pointers(source)
    |> list.find(fn(entry) { entry.0 == pointer })
  value
}

/// Runs a change and returns the typed failure that must refuse it.
pub fn refused_change(
  database: pog.Connection,
  change: fn(pog.Connection) -> Result(pog.Returned(a), pog.QueryError),
) -> storage.Failure {
  let assert Error(failure) =
    storage.transaction(
      database,
      on_failure: fn(failure) { failure },
      run: fn(transaction) {
        change(transaction)
        |> result.map(fn(_) { Nil })
        |> result.map_error(storage.failure)
      },
    )
  failure
}
