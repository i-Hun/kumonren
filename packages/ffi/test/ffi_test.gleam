import ffi
import gleeunit

pub fn main() -> Nil {
  gleeunit.main()
}

pub fn no_server_is_a_typed_failure_test() {
  let certificates = ffi.Certificates("no-ca", "no-certificate", "no-key")
  let assert Ok(channel) =
    ffi.open_grpc("nobody", host: "127.0.0.1", port: 1, certificates:)
  let answer =
    ffi.call_grpc(
      channel,
      path: "/a.B/C",
      message: <<>>,
      timeout_ms: 2000,
      from: Nil,
      with: fn(_, _) { Nil },
    )
  let assert Error(ffi.Unreachable(_)) = answer
}
