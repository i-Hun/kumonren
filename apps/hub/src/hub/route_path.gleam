//// Matching a request path against the template of a route.

import gleam/list
import gleam/option.{type Option, None, Some}

/// Returns the values of the placeholders in order if the path matches the template.
pub fn values(
  template: List(String),
  path: List(String),
) -> Option(List(String)) {
  case template, path {
    [], [] -> Some([])
    ["{" <> _, ..template], [value, ..path] ->
      values(template, path) |> option.map(list.prepend(_, value))
    [expected, ..template], [given, ..path] if expected == given ->
      values(template, path)
    _, _ -> None
  }
}
