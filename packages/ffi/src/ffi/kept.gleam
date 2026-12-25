//// The part of the bridge that keeps a text in memory for all processes,
//// through `persistent_term` of Erlang. A write is costly, so it is for what
//// changes rarely and is read often.

import gleam/erlang/atom.{type Atom}

/// There is no text of this name, or its time is over.
pub type NotKept {
  NotKept
}

type Kept {
  Nothing
  Held(value: String, until_ms: Int)
}

/// Keeps the text under this name until the given time.
pub fn keep(name: String, value: String, until_ms until_ms: Int) -> Nil {
  let _ = put(#(atom.create("kumonren_kept"), name), Held(value:, until_ms:))
  Nil
}

/// The text of this name and until when it is kept, unless it is over at
/// `now_ms`.
pub fn kept(
  name: String,
  now_ms now_ms: Int,
) -> Result(#(String, Int), NotKept) {
  case get(#(atom.create("kumonren_kept"), name), Nothing) {
    Held(value:, until_ms:) if until_ms > now_ms -> Ok(#(value, until_ms))
    Held(..) | Nothing -> Error(NotKept)
  }
}

@external(erlang, "persistent_term", "put")
fn put(key: #(Atom, String), value: Kept) -> Atom

@external(erlang, "persistent_term", "get")
fn get(key: #(Atom, String), otherwise: Kept) -> Kept
