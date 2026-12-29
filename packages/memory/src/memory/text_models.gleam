//// The two models of the engine `postgres`, served over HTTP by Text
//// Embeddings Inference 1.8. A record of functions, so that tests need no
//// server.

import ffi
import gleam/bit_array
import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json.{type Json}
import gleam/result

/// `index` is the place of the text in the request.
pub type Score {
  Score(index: Int, score: Float)
}

/// Nothing of what was sent or answered, so that it can be logged.
pub type Failure {
  NoAnswer(reason: String)
  /// A status other than 200.
  Status(code: Int)
  /// Status 200 with a body of another form.
  Unreadable
}

/// What the engine asks of its models.
pub type Models {
  Models(
    /// The texts and the timeout in ms. One vector for each text.
    embed: fn(List(String), Int) -> Result(List(List(Float)), Failure),
    /// The question, the texts and the timeout in ms.
    rerank: fn(String, List(String), Int) -> Result(List(Score), Failure),
  )
}

/// The addresses have no slash at their end.
pub fn http(embeddings_url: String, reranker_url: String) -> Models {
  Models(
    embed: fn(texts, timeout_ms) {
      post(
        embeddings_url <> "/embed",
        json.object([
          #("inputs", json.array(texts, json.string)),
          #("normalize", json.bool(True)),
          #("truncate", json.bool(True)),
        ]),
        decode.list(decode.list(number())),
        timeout_ms,
      )
    },
    rerank: fn(query, texts, timeout_ms) {
      let score = {
        use index <- decode.field("index", decode.int)
        use score <- decode.field("score", number())
        decode.success(Score(index:, score:))
      }
      post(
        reranker_url <> "/rerank",
        json.object([
          #("query", json.string(query)),
          #("texts", json.array(texts, json.string)),
          #("raw_scores", json.bool(True)),
          #("truncate", json.bool(True)),
        ]),
        decode.list(score),
        timeout_ms,
      )
    },
  )
}

/// JSON has one kind of number: a server may leave the fraction out.
fn number() -> Decoder(Float) {
  decode.one_of(decode.float, [decode.map(decode.int, int.to_float)])
}

fn post(
  url: String,
  body: Json,
  answer: Decoder(a),
  timeout_ms: Int,
) -> Result(a, Failure) {
  use #(status, _, bytes) <- result.try(
    ffi.http_post(
      url:,
      // A reused connection lets the client send a request a second time.
      headers: [#("connection", "close")],
      content_type: "application/json",
      body: bit_array.from_string(json.to_string(body)),
      timeout_ms:,
    )
    |> result.map_error(fn(failure) {
      NoAnswer(case failure {
        ffi.HttpTimeout -> "timeout"
        ffi.HttpTls -> "tls"
        ffi.HttpUnreachable -> "no connection"
        ffi.HttpBroken -> "connection lost"
      })
    }),
  )
  case status {
    200 -> json.parse_bits(bytes, answer) |> result.replace_error(Unreadable)
    _ -> Error(Status(status))
  }
}
