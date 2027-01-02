import ffi_local
import gleam/option.{None}
import gleeunit/should

pub fn nobody_listens_on_the_socket_test() {
  ffi_local.request(
    socket: "/tmp/no-such-socket",
    method: "get",
    path: "/version",
    json: None,
    timeout_ms: 1000,
    limit: 100,
  )
  |> should.equal(Error(ffi_local.NotConnected))
}
