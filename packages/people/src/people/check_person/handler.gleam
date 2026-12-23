//// Slice: may work without a browser go on for this person. Anything but a clear
//// yes is a no.

import gleam/option.{None, Some}
import people/domain
import people/ports

pub fn handle(store: ports.Store, person_id: String) -> Bool {
  case store.read_person(person_id) {
    Ok(Some(ports.Known(person:, disabled:, vouched:))) ->
      domain.is_active(person, disabled:, vouched:)
    Ok(None) | Error(_) -> False
  }
}
