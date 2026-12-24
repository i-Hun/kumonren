//// Models without a server: a vector counts the words of a text, and the
//// reranker counts the words that a text shares with the question.

import gleam/bit_array
import gleam/crypto
import gleam/dict
import gleam/float
import gleam/int
import gleam/list
import gleam/result
import gleam/set
import gleam/string
import memory/text_models.{type Models, Models, Score}

pub const dimensions = 384

pub fn models() -> Models {
  Models(
    embed: fn(texts, _) { Ok(list.map(texts, embedding)) },
    rerank: fn(query, texts, _) {
      let wanted = set.from_list(words(query))
      Ok(
        list.index_map(texts, fn(text, index) {
          let common = set.intersection(wanted, set.from_list(words(text)))
          Score(index:, score: int.to_float(set.size(common)))
        }),
      )
    },
  )
}

pub fn embedding(text: String) -> List(Float) {
  let counts =
    list.fold(words(text), dict.new(), fn(counts, word) {
      let assert <<bucket:size(32), _:bytes>> =
        crypto.hash(crypto.Sha256, bit_array.from_string(word))
      let bucket = bucket % dimensions
      dict.insert(
        counts,
        bucket,
        result.unwrap(dict.get(counts, bucket), 0.0) +. 1.0,
      )
    })
  let assert Ok(length) =
    dict.values(counts)
    |> list.fold(0.0, fn(sum, count) { sum +. count *. count })
    |> float.square_root
  int.range(from: dimensions - 1, to: -1, with: [], run: fn(vector, bucket) {
    let count = result.unwrap(dict.get(counts, bucket), 0.0)
    let assert Ok(value) = float.divide(count, length)
    [value, ..vector]
  })
}

fn words(text: String) -> List(String) {
  string.lowercase(text) |> string.split(" ")
}
