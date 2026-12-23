import ffi
import gleam/erlang/process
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

pub fn a_name_becomes_an_address_or_a_typed_failure_test() {
  assert ffi.ipv4("127.0.0.1") == Ok("127.0.0.1")
  assert ffi.ipv4("localhost") == Ok("127.0.0.1")
  let assert Error(_) = ffi.ipv4("nobody.invalid")
}

pub fn a_stream_without_a_server_is_a_typed_failure_test() {
  let answer =
    ffi.http_post_stream(
      url: "http://127.0.0.1:1/",
      headers: [],
      content_type: "application/json",
      body: <<>>,
      timeout_ms: 2000,
      from: Nil,
      with: fn(_, _, _) { Nil },
    )
  assert answer == Error(ffi.HttpUnreachable)
  // The client wrote nothing to the mailbox of the caller.
  let mailbox = process.new_selector() |> process.select_other(fn(_) { Nil })
  assert process.selector_receive(mailbox, 50) == Error(Nil)
}
