//// Hindsight as a search engine: a bank of its own holds one document for each
//// record, tagged with the scope of the record. Checked with version 1.4.0.

import ffi
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dynamic/decode
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/result
import memory/domain
import memory/ports

/// Each mode owns its bank. A build deletes and makes only that bank anew.
const bank_prefix = "/v1/default/banks/kumonren"

/// The longest that a call takes which changes the index, half of the lease.
const change_timeout_ms = 60_000

/// `url` has no slash at its end.
pub fn engine(
  url url: String,
  key key: String,
  audience audience: ports.Audience,
  timeout_ms timeout_ms: Int,
) -> ports.Engine {
  let bank = case audience {
    ports.AllRecords -> bank_prefix
    ports.PersonalRecords -> bank_prefix <> "-personal"
  }
  let endpoint = url <> bank
  let name = case audience {
    ports.AllRecords -> "hindsight"
    ports.PersonalRecords -> {
      let digest = crypto.hash(crypto.Sha256, <<endpoint:utf8>>)
      "hindsight-personal:" <> bit_array.base16_encode(digest)
    }
  }
  let server =
    Server(url: endpoint, audience:, headers: [
      #("authorization", "Bearer " <> key),
      // A reused connection lets the client send a request a second time.
      #("connection", "close"),
    ])
  ports.Engine(
    name:,
    audience:,
    put: put(server, _),
    remove: fn(ids) {
      remove(server, ids, ffi.monotonic_ms() + change_timeout_ms)
    },
    search: search(server, _, timeout_ms),
    clear: fn() { clear(server, ffi.monotonic_ms() + change_timeout_ms) },
  )
}

type Server {
  Server(
    url: String,
    audience: ports.Audience,
    headers: List(#(String, String)),
  )
}

fn put(
  server: Server,
  documents: List(ports.Document),
) -> Result(Nil, ports.EngineError) {
  use <- bool.guard(when: documents == [], return: Ok(Nil))
  use <- bool.guard(
    when: server.audience == ports.PersonalRecords
      && !list.all(documents, fn(document) {
      domain.is_person_scope(document.scope)
    }),
    return: Error(ports.EngineDefect("put: expected only personal scopes")),
  )
  let item = fn(document: ports.Document) {
    json.object([
      #("content", json.string(document.text)),
      #("document_id", json.string(document.record_id)),
      #("tags", json.array([document.scope], json.string)),
    ])
  }
  use #(status, body) <- result.try(post(
    server,
    "put",
    "/memories",
    json.object([
      #("items", json.array(documents, item)),
      // The answer comes when the documents can be found.
      #("async", json.bool(False)),
    ]),
    change_timeout_ms,
  ))
  case status {
    200 ->
      case json.parse_bits(body, decode.at(["success"], decode.bool)) {
        Ok(True) -> Ok(Nil)
        Ok(False) | Error(_) ->
          Error(ports.EngineDefect("put: unexpected answer"))
      }
    // It speaks about the documents, every other refusal about the setup.
    400 | 413 | 422 ->
      Error(ports.DocumentRefused("put: status " <> int.to_string(status)))
    _ -> refused("put", status)
  }
}

/// All of them together have until `deadline`: the ones that are gone by then
/// are quick the next time.
fn remove(
  server: Server,
  ids: List(String),
  deadline: Int,
) -> Result(Nil, ports.EngineError) {
  use id <- list.try_each(ids)
  let left = deadline - ffi.monotonic_ms()
  use <- bool.guard(
    when: left <= 0,
    return: Error(ports.EngineUnavailable("remove: timeout")),
  )
  delete(server, "remove", "/documents/" <> id, left)
}

/// Leaves an empty bank, so that a search can tell it from one that is gone.
fn clear(server: Server, deadline: Int) -> Result(Nil, ports.EngineError) {
  use _ <- result.try(delete(server, "clear", "", change_timeout_ms))
  use #(status, _, _) <- result.try(
    ffi.http_request(
      method: ffi.HttpPut("application/json", <<"{}":utf8>>),
      url: server.url,
      headers: server.headers,
      timeout_ms: int.max(1, deadline - ffi.monotonic_ms()),
    )
    |> result.map_error(not_answered("clear", _)),
  )
  case status {
    200 | 201 -> Ok(Nil)
    _ -> refused("clear", status)
  }
}

/// What is not there needs no removal.
fn delete(
  server: Server,
  call: String,
  path: String,
  timeout_ms: Int,
) -> Result(Nil, ports.EngineError) {
  use #(status, _, _) <- result.try(
    ffi.http_request(
      method: ffi.HttpDelete,
      url: server.url <> path,
      headers: server.headers,
      timeout_ms:,
    )
    |> result.map_error(not_answered(call, _)),
  )
  case status {
    200 | 404 -> Ok(Nil)
    _ -> refused(call, status)
  }
}

fn search(
  server: Server,
  query: ports.Query,
  timeout_ms: Int,
) -> Result(List(String), ports.EngineError) {
  use <- bool.guard(
    when: server.audience == ports.PersonalRecords
      && !single_person(query.scopes),
    return: Error(ports.EngineDefect("search: expected one personal scope")),
  )
  // An empty list of tags would mean the records of everybody.
  use <- bool.guard(when: query.scopes == [], return: Ok([]))
  use #(status, body) <- result.try(post(
    server,
    "search",
    "/memories/recall",
    json.object([
      #("query", json.string(query.text)),
      #("budget", json.string("mid")),
      #("max_tokens", json.int(8192)),
      #("tags", json.array(query.scopes, json.string)),
      #("tags_match", json.string("any_strict")),
      #("include", json.object([#("entities", json.null())])),
    ]),
    timeout_ms,
  ))
  case status {
    200 -> {
      let ids = decode.list(decode.at(["document_id"], decode.string))
      json.parse_bits(body, decode.at(["results"], ids))
      |> result.replace_error(ports.EngineDefect("search: unexpected answer"))
      // A long document is found once for each of its parts.
      |> result.map(list.unique)
      |> result.map(list.take(_, query.limit))
    }
    404 ->
      Error(ports.EngineDefect(
        "search: the index is gone, run rebuild-memory-index",
      ))
    _ -> refused("search", status)
  }
}

fn single_person(scopes: List(String)) -> Bool {
  case scopes {
    [scope] -> domain.is_person_scope(scope)
    _ -> False
  }
}

fn post(
  server: Server,
  call: String,
  path: String,
  body: Json,
  timeout_ms: Int,
) -> Result(#(Int, BitArray), ports.EngineError) {
  ffi.http_post(
    url: server.url <> path,
    headers: server.headers,
    content_type: "application/json",
    body: bit_array.from_string(json.to_string(body)),
    timeout_ms:,
  )
  |> result.map(fn(reply) { #(reply.0, reply.2) })
  |> result.map_error(not_answered(call, _))
}

/// The body of a refusal may repeat what was sent, so it stays here.
fn refused(call: String, status: Int) -> Result(a, ports.EngineError) {
  let detail = call <> ": status " <> int.to_string(status)
  Error(case status == 429 || status >= 500 {
    True -> ports.EngineUnavailable(detail)
    False -> ports.EngineDefect(detail)
  })
}

fn not_answered(call: String, failure: ffi.HttpFailure) -> ports.EngineError {
  ports.EngineUnavailable(
    call
    <> case failure {
      ffi.HttpTimeout -> ": timeout"
      ffi.HttpTls -> ": tls"
      ffi.HttpUnreachable -> ": no connection"
      ffi.HttpBroken -> ": connection lost"
    },
  )
}
