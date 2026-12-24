//// Which requests a key may send. It only narrows: what the owner may not use,
//// the key may not use either, because each route asks as before.

import api_keys
import gleam/http.{type Method, Get, Head}

/// `path` is what follows `/api/v1`.
pub fn allows(key: api_keys.Key, method: Method, path: List(String)) -> Bool {
  let reads = method == Get || method == Head
  let access = case key.access {
    api_keys.Read -> reads
    api_keys.Write -> True
  }
  access
  && case path {
    // A key makes and ends no keys, so none outlives or outranks its owner.
    ["keys", ..] | ["teams", _, "keys", ..] -> False
    // A card asks a person: a script must not answer for them.
    ["sessions", _, "turns", _, "approvals", ..]
    | ["teams", _, "sessions", _, "turns", _, "approvals", ..] -> False
    _ -> of_owner(key.owner, path)
  }
}

/// A key of a team stays in its team.
fn of_owner(owner: api_keys.Owner, path: List(String)) -> Bool {
  case owner, path {
    api_keys.Person(_), _ -> True
    api_keys.Team(_), ["me"] | api_keys.Team(_), ["turns", ..] -> True
    api_keys.Team(name), ["teams", team, ..] -> name == team
    api_keys.Team(_), _ -> False
  }
}
