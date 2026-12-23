import gleam/list
import sandbox/domain
import sandbox/openshell/driver
import sandbox/openshell/wire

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
  let assert Ok(failed) = domain.name("failed")
  let sandboxes = [
    #("ready", 2),
    #("stopped", 7),
    #("failed", 3),
    #("Not_Ours", 2),
  ]
  assert driver.read_awake(listed(sandboxes)) == Ok([ready, failed])
  assert driver.read_awake(listed([])) == Ok([])
}

pub fn unreadable_sandbox_is_not_skipped_test() {
  assert driver.read_awake([#(1, wire.Bytes(<<0x12, 0x07>>))]) == Error(Nil)
}
