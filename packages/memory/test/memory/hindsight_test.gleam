//// The Hindsight adapter against a stand-in that speaks real HTTP on this
//// computer. `engine_check` runs the same contract against a real one.

import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/process.{type Subject}
import gleam/http
import gleam/http/request.{type Request}
import gleam/http/response
import gleam/int
import gleam/list
import gleam/string
import memory
import memory/ports.{
  Document, DocumentRefused, EngineDefect, EngineUnavailable, Query,
}
import mist

const key = "a-test-word-a-test-word-a-test-word"

const bank = "/v1/default/banks/kumonren"

type Seen {
  Seen(method: http.Method, path: String, authorization: String, body: String)
}

type Stub {
  Stub(url: String, engine: ports.Engine, seen: Subject(Seen))
}

/// Answers every request with this status and body.
fn stub(status: Int, body: String) -> Stub {
  answering(fn(_) { #(status, body) })
}

fn answering(answer: fn(String) -> #(Int, String)) -> Stub {
  let seen = process.new_subject()
  let port = process.new_subject()
  let assert Ok(_) =
    mist.new(fn(received: Request(mist.Connection)) {
      let assert Ok(read) = mist.read_body(received, 1_000_000)
      let assert Ok(text) = bit_array.to_string(read.body)
      let assert Ok(authorization) = request.get_header(read, "authorization")
      process.send(seen, Seen(read.method, read.path, authorization, text))
      let #(status, body) = answer(read.path)
      response.new(status)
      |> response.set_body(mist.Bytes(bytes_tree.from_string(body)))
    })
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let assert Ok(number) = process.receive(port, within: 5000)
  Stub(url: url(number), engine: at(number), seen:)
}

fn url(port: Int) -> String {
  "http://127.0.0.1:" <> int.to_string(port)
}

fn at(port: Int) -> ports.Engine {
  memory.hindsight(url: url(port), key:, timeout_ms: 2000)
}

fn requests(stub: Stub) -> List(Seen) {
  case process.receive(stub.seen, within: 0) {
    Ok(seen) -> [seen, ..requests(stub)]
    Error(Nil) -> []
  }
}

const tea = Document("m-1", "person/ann", "Green \"tea\"")

const question = Query("what tea?", ["person/ann", "team/kitchen"], 50)

pub fn a_batch_of_documents_is_one_request_test() -> Nil {
  let stub = stub(200, "{\"success\":true,\"items_count\":2}")
  assert stub.engine.name == "hindsight"
  assert stub.engine.put([tea, Document("m-2", "team/kitchen", "Coffee")])
    == Ok(Nil)
  assert requests(stub)
    == [
      Seen(
        http.Post,
        bank <> "/memories",
        "Bearer " <> key,
        "{\"items\":[{\"content\":\"Green \\\"tea\\\"\",\"document_id\":\"m-1\",\"tags\":[\"person/ann\"]},{\"content\":\"Coffee\",\"document_id\":\"m-2\",\"tags\":[\"team/kitchen\"]}],\"async\":false}",
      ),
    ]
  assert stub.engine.put([]) == Ok(Nil)
  assert requests(stub) == []
}

/// A 200 alone does not say that the documents are in the index.
pub fn a_put_without_success_is_a_defect_test() -> Nil {
  use body <- list.each(["{\"success\":false}", "{}", "not json", ""])
  let assert Error(EngineDefect(_)) = stub(200, body).engine.put([tea])
}

pub fn each_document_is_removed_and_may_be_absent_test() -> Nil {
  let stub =
    answering(fn(path) {
      case string.ends_with(path, "/m-1") {
        True -> #(200, "{}")
        False -> #(404, "{\"detail\":\"not found\"}")
      }
    })
  assert stub.engine.remove(["m-1", "m-2"]) == Ok(Nil)
  let bearer = "Bearer " <> key
  assert requests(stub)
    == [
      Seen(http.Delete, bank <> "/documents/m-1", bearer, ""),
      Seen(http.Delete, bank <> "/documents/m-2", bearer, ""),
    ]
}

/// The bank is there afterwards, or a search could not tell that it is gone.
pub fn clearing_leaves_an_empty_bank_test() -> Nil {
  let stub = stub(200, "{}")
  assert stub.engine.clear() == Ok(Nil)
  let bearer = "Bearer " <> key
  assert requests(stub)
    == [
      Seen(http.Delete, bank, bearer, ""),
      Seen(http.Put, bank, bearer, "{}"),
    ]
  // There was none, and none can be made.
  let assert Error(EngineDefect("clear: status 404")) =
    stub_of_nothing().engine.clear()
  Nil
}

fn stub_of_nothing() -> Stub {
  stub(404, "{\"detail\":\"not found\"}")
}

pub fn a_search_asks_for_its_scopes_and_no_others_test() -> Nil {
  let stub =
    stub(
      200,
      "{\"results\":[{\"id\":\"c1\",\"document_id\":\"m-2\"},{\"document_id\":\"m-1\"},{\"document_id\":\"m-2\"},{\"document_id\":\"m-3\"}]}",
    )
  // Several chunks of one document are one answer, at its best place.
  assert stub.engine.search(question) == Ok(["m-2", "m-1", "m-3"])
  assert requests(stub)
    == [
      Seen(
        http.Post,
        bank <> "/memories/recall",
        "Bearer " <> key,
        "{\"query\":\"what tea?\",\"budget\":\"mid\",\"max_tokens\":8192,\"tags\":[\"person/ann\",\"team/kitchen\"],\"tags_match\":\"any_strict\",\"include\":{\"entities\":null}}",
      ),
    ]
  assert stub.engine.search(Query(..question, limit: 2)) == Ok(["m-2", "m-1"])
}

/// An empty list of tags would mean every record of everybody.
pub fn a_search_without_scopes_sends_nothing_test() -> Nil {
  let stub = stub(200, "{\"results\":[{\"document_id\":\"m-1\"}]}")
  assert stub.engine.search(Query(..question, scopes: [])) == Ok([])
  assert requests(stub) == []
}

pub fn a_bank_that_is_gone_is_a_defect_test() -> Nil {
  assert stub_of_nothing().engine.search(question)
    == Error(EngineDefect("search: the index is gone, run rebuild-memory-index"))
}

/// These three speak about what was sent, and only a `put` sends documents.
pub fn a_document_may_be_refused_test() -> Nil {
  use status <- list.each([400, 413, 422])
  let told = ": status " <> int.to_string(status)
  assert failures(stub(status, "Green tea").engine)
    == [
      Error(DocumentRefused("put" <> told)),
      Error(EngineDefect("remove" <> told)),
      Error(EngineDefect("clear" <> told)),
      Error(EngineDefect("search" <> told)),
    ]
}

pub fn an_answer_that_is_no_result_is_a_defect_test() -> Nil {
  use body <- list.each(["", "{}", "{\"results\":[{\"document_id\":null}]}"])
  assert stub(200, body).engine.search(question)
    == Error(EngineDefect("search: unexpected answer"))
}

/// Every call, with the error it gave.
fn failures(engine: ports.Engine) -> List(Result(Nil, ports.EngineError)) {
  [
    engine.put([tea]),
    engine.remove(["m-1"]),
    engine.clear(),
    case engine.search(question) {
      Ok(_) -> Ok(Nil)
      Error(error) -> Error(error)
    },
  ]
}

const calls = ["put", "remove", "clear", "search"]

/// What the engine says stays out of the detail: it may repeat the text.
pub fn a_refusal_of_ours_is_a_defect_test() -> Nil {
  use status <- list.each([302, 401, 403, 405])
  assert failures(stub(status, "Green tea " <> key).engine)
    == list.map(calls, fn(call) {
      Error(EngineDefect(call <> ": status " <> int.to_string(status)))
    })
}

pub fn a_failure_of_the_server_may_pass_test() -> Nil {
  use status <- list.each([429, 500, 503])
  assert failures(stub(status, "Green tea").engine)
    == list.map(calls, fn(call) {
      Error(EngineUnavailable(call <> ": status " <> int.to_string(status)))
    })
}

pub fn no_server_may_pass_too_test() -> Nil {
  assert failures(at(1))
    == list.map(calls, fn(call) {
      Error(EngineUnavailable(call <> ": no connection"))
    })
}

pub fn a_search_ends_in_time_test() -> Nil {
  let slow =
    answering(fn(_) {
      process.sleep(1000)
      #(200, "{\"results\":[]}")
    })
  assert slow.engine.search(question) == Ok([])
  let hasty = memory.hindsight(url: slow.url, key:, timeout_ms: 100)
  assert hasty.search(question) == Error(EngineUnavailable("search: timeout"))
}
