//// Slice: may work without a browser go on for this person. Nobody and a disabled
//// person are a no. A store without an answer is neither: the caller asks again
//// and does nothing for the person meanwhile.

import gleam/option.{None, Some}
import gleam/result
import people/domain
import people/ports

/// A failure of the store is no answer: neither go on nor end the work.
pub fn handle(
  store: ports.Store,
  person_id: String,
) -> Result(Bool, ports.StoreError) {
  use known <- result.map(store.read_person(person_id))
  case known {
    Some(ports.Known(person:, disabled:, vouched:)) ->
      domain.is_active(person, disabled:, vouched:)
    None -> False
  }
}
