import ffi
import gleam/list
import sandbox/domain
import sandbox/openshell/driver
import sandbox/openshell/wire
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

pub fn only_stopped_sandboxes_are_not_awake_test() {
  let assert Ok(ready) = domain.name("ready")
  let assert Ok(stopped) = domain.name("stopped")
  let assert Ok(failed) = domain.name("failed")
  let sandboxes = [
    #("ready", 2),
    #("stopped", 7),
    #("failed", 3),
    #("Not_Ours", 2),
  ]
  let awake = fn(fields) { driver.read_names(fields, driver.is_awake) }
  assert awake(listed(sandboxes)) == Ok([ready, failed])
  assert awake(listed([])) == Ok([])
  assert driver.read_names(listed(sandboxes), fn(_) { True })
    == Ok([ready, stopped, failed])
}

pub fn unreadable_sandbox_is_not_skipped_test() {
  let fields = [#(1, wire.Bytes(<<0x12, 0x07>>))]
  assert driver.read_names(fields, driver.is_awake) == Error(Nil)
}

/// gRPC status 5 is NOT_FOUND: what is not there is removed.
pub fn removing_an_absent_sandbox_succeeds_test() {
  assert driver.removal(Ok(Nil)) == Ok(Nil)
  assert driver.removal(Error(ffi.Refused(status: 5, message: "not found")))
    == Ok(Nil)
  assert driver.removal(Error(ffi.Refused(status: 9, message: "not ready")))
    == Error(ports.NotRunning)
  let assert Error(ports.Unavailable(_)) = driver.removal(Error(ffi.Timeout))
}
