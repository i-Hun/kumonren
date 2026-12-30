//// Slice: may work without a browser go on for this person. Nobody, a person
//// who waits and a disabled one are a no. A store without an answer is neither:
//// the caller asks again and does nothing for the person meanwhile.

import gleam/option.{None, Some}
import gleam/result
import people/database
import people/domain
import people/ports
import people/session_store

/// A failure of the store is no answer: neither go on nor end the work.
pub fn handle(
  store: database.Scope,
  person_id: String,
) -> Result(Bool, ports.StoreError) {
  use known <- result.map(session_store.read_person(store, person_id))
  case known {
    Some(ports.Known(person:, standing:, vouched:, ..)) ->
      domain.is_active(person, standing:, vouched:)
    None -> False
  }
}
