import gleam/float
import gleam/int
import gleam/result
import route
import types

pub type Policy {
  Policy(names: List(String), values: List(String))
}

@external(erlang, "guard_ffi", "find")
fn find_ffi(
  text: String,
  names: List(String),
  values: List(String),
) -> Result(Nil, types.Failure)

pub fn check(text: String, policy: Policy) -> Result(Nil, types.Failure) {
  find_ffi(text, policy.names, policy.values)
}

pub fn new(names: List(String), values: List(String)) -> Policy {
  Policy(names, values)
}

pub fn check_shape(
  deltas: List(route.Delta),
  aggregate: route.Aggregate,
) -> Result(Nil, types.Failure) {
  case
    aggregate.name == "total_sessions_delta" && aggregate.unit == "sessions"
  {
    False -> Error(types.InvalidOutput)
    True -> {
      use Nil <- result.try(aggregate_shape(aggregate))
      check_deltas(deltas)
    }
  }
}

fn aggregate_shape(aggregate: route.Aggregate) -> Result(Nil, types.Failure) {
  case aggregate.value == aggregate.value_b - aggregate.value_a {
    False -> Error(types.InvalidOutput)
    True ->
      case pct_ok(aggregate.value, aggregate.value_a, aggregate.delta_pct) {
        True -> Ok(Nil)
        False -> Error(types.InvalidOutput)
      }
  }
}

fn check_deltas(deltas: List(route.Delta)) -> Result(Nil, types.Failure) {
  case deltas {
    [] -> Ok(Nil)
    [delta, ..rest] -> {
      use Nil <- result.try(check_delta(delta))
      check_deltas(rest)
    }
  }
}

fn check_delta(delta: route.Delta) -> Result(Nil, types.Failure) {
  case delta {
    route.Changed(
      id: id,
      store: store,
      field: field,
      value_a: value_a,
      value_b: value_b,
      delta: delta_value,
      delta_pct: pct,
      citations: citations,
      ..,
    ) ->
      case store == "" || field == "" || id == "" {
        True -> Error(types.InvalidOutput)
        False ->
          case list_len(citations) == 2 && delta_value == value_b - value_a {
            False -> Error(types.InvalidOutput)
            True ->
              case pct_ok(delta_value, value_a, pct) {
                True -> Ok(Nil)
                False -> Error(types.InvalidOutput)
              }
          }
      }
    route.Added(id: id, store: store, field: field, citations: citations, ..) ->
      case store == "" || field == "" || id == "" || list_len(citations) != 1 {
        True -> Error(types.InvalidOutput)
        False -> Ok(Nil)
      }
    route.Removed(id: id, store: store, field: field, citations: citations, ..) ->
      case store == "" || field == "" || id == "" || list_len(citations) != 1 {
        True -> Error(types.InvalidOutput)
        False -> Ok(Nil)
      }
  }
}

fn list_len(items: List(a)) -> Int {
  case items {
    [] -> 0
    [_, ..rest] -> 1 + list_len(rest)
  }
}

fn pct_ok(delta: Int, value_a: Int, reported: Float) -> Bool {
  case value_a {
    0 -> reported == 0.0
    _ -> {
      let expected = int.to_float(delta) /. int.to_float(value_a) *. 100.0
      float.absolute_value(expected -. reported) <=. 0.005
    }
  }
}
