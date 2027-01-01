//// Slice: answer one question about one video, paid like a model request at a
//// price per video. Neither the video nor the answer is kept here.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/result
import gleam/string
import models/domain
import models/flat_price.{type Paid, type Refusal, Unsendable}
import models/ports
import models/video

/// Characters of a question.
pub const question_limit = 4000

pub type Question {
  Question(text: String, media_type: String, content: BitArray)
}

/// A server that watches videos, and the price of one.
pub type Watcher {
  Watcher(
    model: String,
    price_version: String,
    /// Microdollars per video.
    price: Int,
    /// Sends one video with its question once and gives the answer.
    send: fn(Question) -> Result(String, ports.Interrupted),
  )
}

pub fn handle(
  meter: ports.Meter,
  watcher: Watcher,
  command: flat_price.Command,
  content content: BitArray,
  question question: String,
) -> Result(Paid(String), Refusal) {
  use <- bool.guard(
    when: string.trim(question) == ""
      || string.length(question) > question_limit
      || bit_array.byte_size(content) > video.byte_limit,
    return: Error(Unsendable),
  )
  use video.Video(media_type:, ..) <- result.try(
    video.read(content) |> result.replace_error(Unsendable),
  )
  use <- flat_price.once(
    meter,
    command,
    model: watcher.model,
    price_version: watcher.price_version,
    price: watcher.price,
    digest: "video/" <> digest(content, question),
  )
  use answer <- result.try(
    watcher.send(Question(text: question, media_type:, content:))
    |> result.map_error(flat_price.failure),
  )
  case string.trim(answer) {
    "" -> Error(domain.Lost("empty_answer"))
    answer -> Ok(answer)
  }
}

fn digest(content: BitArray, question: String) -> String {
  let video = crypto.hash(crypto.Sha256, content)
  crypto.hash(crypto.Sha256, <<video:bits, question:utf8>>)
  |> bit_array.base16_encode
}
