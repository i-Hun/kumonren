//// Catalogue scope names shared by intake and agent resolution.

import gleam/string

pub fn catalogue(scope: String) -> String {
  case scope {
    "person/" <> owner -> "personal/" <> owner
    _ -> scope
  }
}

pub fn is_personal(scope: String) -> Bool {
  string.starts_with(catalogue(scope), "personal/")
}
