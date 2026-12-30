//// Several values that are used as one, such as the two halves of a key. Each
//// secret is read once, so that its fields are of one revision. Of several
//// secrets each is read again: a change meanwhile could pair an old value with
//// a new one. A name in `apart` goes only with others of its own secret, so the
//// first reading does for it.

import gleam/dict.{type Dict}
import gleam/list
import gleam/result

/// The setting `name` is the field `field` of the secret at `path`.
pub type Wanted {
  Wanted(name: String, path: String, field: String)
}

pub type Refused(error) {
  /// This setting was not read.
  Failed(name: String, error: error)
  Changed
}

/// `places` are `#(name, place)`; `parse` gives the path and the field of one.
pub fn values(
  apart: List(String),
  places: List(#(String, String)),
  parse: fn(String) -> Result(#(String, String), error),
  document: fn(String) -> Result(document, error),
  field: fn(document, Wanted) -> Result(String, error),
) -> Result(Dict(String, String), Refused(error)) {
  use wanted <- result.try(
    list.try_map(places, fn(named) {
      parse(named.1)
      |> result.map(fn(at) { Wanted(named.0, at.0, at.1) })
      |> result.map_error(Failed(named.0, _))
    }),
  )
  let pass = fn(wanted: List(Wanted)) {
    use #(_, values) <- result.map(
      list.try_fold(wanted, #(dict.new(), dict.new()), fn(so_far, one) {
        let #(documents, values) = so_far
        {
          use found <- result.try(case dict.get(documents, one.path) {
            Ok(found) -> Ok(found)
            Error(Nil) -> document(one.path)
          })
          use value <- result.map(field(found, one))
          #(
            dict.insert(documents, one.path, found),
            dict.insert(values, one.name, value),
          )
        }
        |> result.map_error(Failed(one.name, _))
      }),
    )
    values
  }
  use values <- result.try(pass(wanted))
  let joint = list.filter(wanted, fn(one) { !list.contains(apart, one.name) })
  case list.unique(list.map(joint, fn(one) { one.path })) {
    [] | [_] -> Ok(values)
    _ -> {
      use again <- result.try(pass(joint))
      case dict.merge(values, again) == values {
        True -> Ok(values)
        False -> Error(Changed)
      }
    }
  }
}

/// The setting to name and why. A change names the first one.
pub fn told(
  refused: Refused(error),
  first: String,
  why: fn(error) -> String,
) -> #(String, String) {
  case refused {
    Failed(name, error) -> #(name, why(error))
    Changed -> #(first, "a secret changed while the settings were read")
  }
}
