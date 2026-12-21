import gleam/result
import route
import types

@external(erlang, "citations_ffi", "resolve")
fn resolve_ffi(
  citation: String,
  name_a: String,
  text_a: String,
  name_b: String,
  text_b: String,
) -> Result(#(String, Int), types.Failure)

pub fn verify(
  deltas: List(route.Delta),
  name_a: String,
  text_a: String,
  name_b: String,
  text_b: String,
) -> Result(Nil, types.Failure) {
  case deltas {
    [] -> Ok(Nil)
    [delta, ..rest] -> {
      use Nil <- result.try(check_delta(delta, name_a, text_a, name_b, text_b))
      verify(rest, name_a, text_a, name_b, text_b)
    }
  }
}

fn check_one(
  citation: String,
  expected: String,
  file: String,
  value: Int,
  name_a: String,
  text_a: String,
  name_b: String,
  text_b: String,
) -> Result(Nil, types.Failure) {
  case citation == expected {
    False -> Error(types.InvalidCitation)
    True -> {
      use #(got_file, got_value) <- result.try(resolve_ffi(
        citation,
        name_a,
        text_a,
        name_b,
        text_b,
      ))
      case got_file == file && got_value == value {
        True -> Ok(Nil)
        False -> Error(types.InvalidCitation)
      }
    }
  }
}

fn check_delta(
  delta: route.Delta,
  name_a: String,
  text_a: String,
  name_b: String,
  text_b: String,
) -> Result(Nil, types.Failure) {
  case delta {
    route.Changed(
      path_a: path_a,
      path_b: path_b,
      value_a: value_a,
      value_b: value_b,
      citations: citations,
      ..,
    ) -> {
      let expected_a = name_a <> "#" <> path_a
      let expected_b = name_b <> "#" <> path_b
      case citations {
        [cit_a, cit_b] -> {
          use Nil <- result.try(check_one(
            cit_a,
            expected_a,
            name_a,
            value_a,
            name_a,
            text_a,
            name_b,
            text_b,
          ))
          check_one(
            cit_b,
            expected_b,
            name_b,
            value_b,
            name_a,
            text_a,
            name_b,
            text_b,
          )
        }
        _ -> Error(types.InvalidCitation)
      }
    }
    route.Added(path_b: path_b, value_b: value_b, citations: citations, ..) -> {
      let expected_b = name_b <> "#" <> path_b
      case citations {
        [cit_b] ->
          check_one(
            cit_b,
            expected_b,
            name_b,
            value_b,
            name_a,
            text_a,
            name_b,
            text_b,
          )
        _ -> Error(types.InvalidCitation)
      }
    }
    route.Removed(path_a: path_a, value_a: value_a, citations: citations, ..) -> {
      let expected_a = name_a <> "#" <> path_a
      case citations {
        [cit_a] ->
          check_one(
            cit_a,
            expected_a,
            name_a,
            value_a,
            name_a,
            text_a,
            name_b,
            text_b,
          )
        _ -> Error(types.InvalidCitation)
      }
    }
  }
}
