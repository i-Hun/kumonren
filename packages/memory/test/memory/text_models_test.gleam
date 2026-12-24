//// The HTTP client of the two models against a stand-in on this computer.

import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/process.{type Subject}
import gleam/http/request.{type Request}
import gleam/http/response
import gleam/int
import memory/text_models.{NoAnswer, Score, Status, Unreadable}
import mist

type Seen {
  Seen(path: String, body: String)
}

fn stub(status: Int, body: String) -> #(text_models.Models, Subject(Seen)) {
  let seen = process.new_subject()
  let port = process.new_subject()
  let assert Ok(_) =
    mist.new(fn(received: Request(mist.Connection)) {
      let assert Ok(read) = mist.read_body(received, 1_000_000)
      let assert Ok(text) = bit_array.to_string(read.body)
      process.send(seen, Seen(read.path, text))
      response.new(status)
      |> response.set_body(mist.Bytes(bytes_tree.from_string(body)))
    })
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let assert Ok(number) = process.receive(port, within: 5000)
  let url = "http://127.0.0.1:" <> int.to_string(number)
  #(text_models.http(url <> "/e", url <> "/r"), seen)
}

pub fn texts_are_embedded_with_one_request_test() -> Nil {
  let #(models, seen) = stub(200, "[[0.5,-0.5],[1.0,0.0]]")
  assert models.embed(["passage: a", "passage: \"b\""], 2000)
    == Ok([[0.5, -0.5], [1.0, 0.0]])
  assert process.receive(seen, 0)
    == Ok(Seen(
      "/e/embed",
      "{\"inputs\":[\"passage: a\",\"passage: \\\"b\\\"\"],\"normalize\":true,\"truncate\":true}",
    ))
}

pub fn a_reranker_scores_every_text_by_its_index_test() -> Nil {
  let #(models, seen) =
    stub(200, "[{\"index\":1,\"score\":2.5},{\"index\":0,\"score\":-8.0}]")
  assert models.rerank("tea?", ["a", "b"], 2000)
    == Ok([Score(1, 2.5), Score(0, -8.0)])
  assert process.receive(seen, 0)
    == Ok(Seen(
      "/r/rerank",
      "{\"query\":\"tea?\",\"texts\":[\"a\",\"b\"],\"raw_scores\":true,\"truncate\":true}",
    ))
}

pub fn a_refusal_keeps_only_its_status_test() -> Nil {
  let #(models, _) = stub(422, "{\"error\":\"passage: secret\"}")
  assert models.embed(["passage: secret"], 2000) == Error(Status(422))
  assert models.rerank("secret", ["secret"], 2000) == Error(Status(422))
}

pub fn an_answer_that_is_no_json_is_unreadable_test() -> Nil {
  let #(models, _) = stub(200, "<html>")
  assert models.embed(["a"], 2000) == Error(Unreadable)
  assert models.rerank("a", ["b"], 2000) == Error(Unreadable)
}

pub fn a_server_that_is_not_there_is_no_answer_test() -> Nil {
  let models = text_models.http("http://127.0.0.1:1", "http://127.0.0.1:1")
  assert models.embed(["a"], 2000) == Error(NoAnswer("no connection"))
}
