import ffi
import gleam/list
import gleam/string
import protobuf as wire
import sandbox/domain
import sandbox/openshell/driver
import sandbox/openshell/listing
import sandbox/ports

/// A `ListSandboxesResponse` of sandboxes with a name and a phase.
fn listed(sandboxes: List(#(String, Int))) -> wire.Fields {
  let message =
    list.map(sandboxes, fn(sandbox) {
      let metadata = wire.message([wire.text(1, "id"), wire.text(2, sandbox.0)])
      let status = wire.message([wire.number(6, sandbox.1)])
      wire.bytes(
        1,
        wire.message([wire.bytes(1, metadata), wire.bytes(3, status)]),
      )
    })
    |> wire.message
  let assert Ok(fields) = wire.read(message)
  fields
}

pub fn only_stopped_sandboxes_are_not_awake_test() -> Nil {
  let assert Ok(ready) = domain.name("ready")
  let assert Ok(stopped) = domain.name("stopped")
  let assert Ok(failed) = domain.name("failed")
  let sandboxes = [
    #("ready", 2),
    #("stopped", 7),
    #("failed", 3),
    #("Not_Ours", 2),
  ]
  let awake = fn(fields) { listing.read_names(fields, listing.is_awake) }
  assert awake(listed(sandboxes)) == Ok([ready, failed])
  assert awake(listed([])) == Ok([])
  assert listing.read_names(listed(sandboxes), fn(_) { True })
    == Ok([ready, stopped, failed])
}

const long = "0123456789abcdef0123456789abcdef"

/// A `ListSandboxesResponse` of one ready sandbox with a label of its name.
fn labelled(short: String, whole: String) -> wire.Fields {
  let label =
    wire.message([wire.text(1, "kumonren.dev/name"), wire.text(2, whole)])
  let metadata = wire.message([wire.text(2, short), wire.bytes(4, label)])
  let status = wire.message([wire.number(6, 2)])
  let sandbox = wire.message([wire.bytes(1, metadata), wire.bytes(3, status)])
  let assert Ok(fields) = wire.read(wire.bytes(1, sandbox))
  fields
}

fn called(value: String) -> String {
  let assert Ok(name) = domain.name(value)
  listing.called(name)
}

pub fn a_name_that_openshell_takes_is_unchanged_test() -> Nil {
  assert called("local") == "local"
  assert called("t-0123456789abcdefg") == "t-0123456789abcdefg"
}

pub fn a_longer_name_is_shortened_with_its_hash_test() -> Nil {
  // `printf %s NAME | sha256sum`, as the smoke of Compose does it.
  assert called(long) == "h-3eb1bd439947eb762"
  assert called("t-0123456789abcdefgh") != "t-0123456789abcdefgh"
  assert string.length(called(long)) == 19
  assert called(long) != called("0123456789abcdef0123456789abcdee")
}

/// The personal sandbox of somebody who signed in with a company is named after
/// the person, with more characters than OpenShell takes. The gateway keeps the
/// name in a label, and idle stops and denials must hear it back.
pub fn a_long_name_comes_back_from_its_label_test() -> Nil {
  let assert Ok(name) = domain.name(long)
  assert listing.read_names(labelled(called(long), long), listing.is_awake)
    == Ok([name])
}

/// Or a foreign label would make us act on another sandbox.
pub fn a_label_that_does_not_fit_the_name_is_ignored_test() -> Nil {
  let assert Ok(name) = domain.name("other")
  assert listing.read_names(labelled("other", long), listing.is_awake)
    == Ok([name])
}

pub fn unreadable_sandbox_is_not_skipped_test() -> Nil {
  let fields = [#(1, wire.Bytes(<<0x12, 0x07>>))]
  assert listing.read_names(fields, listing.is_awake)
    == Error(wire.FieldCut(field: 2, bytes: 7))
}

/// gRPC status 5 is NOT_FOUND: what is not there is removed.
pub fn removing_an_absent_sandbox_succeeds_test() -> Nil {
  assert driver.removal(Ok(Nil)) == Ok(Nil)
  assert driver.removal(Error(ffi.Refused(status: 5, message: "not found")))
    == Ok(Nil)
  assert driver.removal(Error(ffi.Refused(status: 9, message: "not ready")))
    == Error(ports.NotRunning)
  let assert Error(ports.Unavailable(_)) = driver.removal(Error(ffi.Timeout))
  Nil
}
