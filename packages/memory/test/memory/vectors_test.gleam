//// The dot product and the choice of the nearest vectors.

import gleam/bit_array
import memory/vectors.{NotAlike, Row}

pub fn a_vector_is_big_endian_float32_test() -> Nil {
  assert vectors.encode([1.0, -2.0])
    == <<1.0:float-size(32), -2.0:float-size(32)>>
  assert bit_array.byte_size(vectors.encode([0.1, 0.2, 0.3])) == 12
}

pub fn the_dot_product_of_known_vectors_test() -> Nil {
  let dot = fn(one, other) {
    vectors.dot(vectors.encode(one), vectors.encode(other))
  }
  assert dot([1.0, 2.0, 3.0], [4.0, -5.0, 6.0]) == Ok(12.0)
  assert dot([0.5, 0.5], [0.5, 0.5]) == Ok(0.5)
  assert dot([1.0, 0.0], [0.0, 1.0]) == Ok(0.0)
  assert dot([], []) == Ok(0.0)
  // Vectors of different length are not compared.
  assert dot([1.0], [1.0, 2.0]) == Error(NotAlike)
  assert vectors.dot(<<0, 0>>, <<0, 0>>) == Error(NotAlike)
}

fn row(id: String, values: List(Float)) -> vectors.Row {
  Row(record_id: id, scope: "person/" <> id, embedding: vectors.encode(values))
}

pub fn the_nearest_come_first_and_ties_by_id_test() -> Nil {
  let rows = [
    row("far", [-1.0, 0.0]),
    row("b", [0.5, 0.5]),
    row("near", [1.0, 0.0]),
    row("a", [0.5, -0.5]),
    row("side", [0.0, 1.0]),
  ]
  let ids = fn(most) {
    let assert Ok(found) =
      vectors.nearest(vectors.encode([1.0, 0.0]), rows, most)
    found
  }
  assert ids(5)
    == [
      row("near", [1.0, 0.0]),
      row("a", [0.5, -0.5]),
      row("b", [0.5, 0.5]),
      row("side", [0.0, 1.0]),
      row("far", [-1.0, 0.0]),
    ]
  assert ids(2) == [row("near", [1.0, 0.0]), row("a", [0.5, -0.5])]
  assert vectors.nearest(vectors.encode([1.0]), rows, 5) == Error(NotAlike)
}
