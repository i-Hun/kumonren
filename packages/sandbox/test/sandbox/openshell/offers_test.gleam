import gleam/option.{None, Some}
import protobuf as wire
import sandbox/domain
import sandbox/openshell/offers

pub fn a_sandbox_is_made_with_what_was_asked_for_test() -> Nil {
  let data = Some(domain.AskedImage("data", "tools@sha256:1"))
  let large = Some(domain.AskedSize("large", 4, 8192))
  assert offers.template(domain.Asked(data, large), "sandbox:1", 1, 1024)
    == #("tools@sha256:1", 4, 8192)
  assert offers.template(domain.Asked(None, None), "sandbox:1", 1, 1024)
    == #("sandbox:1", 1, 1024)
  assert offers.labels(domain.Asked(data, None))
    == [#("kumonren.dev/image", "data")]
}

pub fn the_labels_tell_what_a_sandbox_was_made_with_test() -> Nil {
  let metadata =
    wire.bytes(
      1,
      wire.message([wire.entries(4, [#("kumonren.dev/image", "data")])]),
    )
  let assert Ok(sandbox) = wire.read(metadata)
  assert offers.read_made(sandbox) == Ok(Some(domain.Made(Some("data"), None)))
}
