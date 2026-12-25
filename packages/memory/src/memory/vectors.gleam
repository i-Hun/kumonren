//// Embeddings as they are stored: big-endian float32, one after the other.
//// PostgreSQL without pgvector compares them more slowly than the hub does.

import gleam/float
import gleam/list
import gleam/order
import gleam/result
import gleam/string

pub type Row {
  Row(record_id: String, scope: String, embedding: BitArray)
}

pub fn encode(values: List(Float)) -> BitArray {
  list.fold(values, <<>>, fn(bytes, value) {
    <<bytes:bits, value:float-size(32)-big>>
  })
}

/// Of two unit vectors this is their cosine. `Error`: they differ in length or
/// are no vectors.
pub fn dot(one: BitArray, other: BitArray) -> Result(Float, Nil) {
  add(one, other, 0.0)
}

fn add(one: BitArray, other: BitArray, sum: Float) -> Result(Float, Nil) {
  case one, other {
    <<x:float-size(32)-big, one:bytes>>, <<y:float-size(32)-big, other:bytes>>
    -> add(one, other, sum +. x *. y)
    <<>>, <<>> -> Ok(sum)
    _, _ -> Error(Nil)
  }
}

/// The `most` rows that are nearest to the query, the nearest first and equal
/// ones by their id. Every row is compared.
pub fn nearest(
  query: BitArray,
  rows: List(Row),
  most: Int,
) -> Result(List(Row), Nil) {
  use scored <- result.map(
    list.try_map(rows, fn(row) {
      use score <- result.map(dot(query, row.embedding))
      #(score, row)
    }),
  )
  list.sort(scored, fn(one, other) {
    float.compare(other.0, one.0)
    |> order.break_tie(string.compare(
      { one.1 }.record_id,
      { other.1 }.record_id,
    ))
  })
  |> list.take(most)
  |> list.map(fn(scored) { scored.1 })
}
