//// A server on a Unix socket, in Python.

import ffi
import ffi_local
import gleam/bit_array
import gleam/erlang/process
import gleam/int
import gleam/option.{Some}
import gleam/string

pub fn nobody_listens_on_the_socket_test() -> Nil {
  assert ask("/tmp/no-such-socket", 100) == Error(ffi_local.NotConnected)
}

pub fn a_body_ends_with_the_connection_test() -> Nil {
  let #(socket, seen) =
    serve(["HTTP/1.1 200 OK\r\nContent-Type: x/y\r\n\r\n", "on", "e"])
  assert ask(socket, 100) == Ok(#(200, <<"one">>))
  let assert Ok(request) = process.receive(seen, 1000)
  assert string.starts_with(request, "POST /v1/things?all=true HTTP/1.1\r\n")
  assert string.ends_with(request, "\r\n\r\n{}")
}

pub fn a_refusal_comes_with_its_status_test() -> Nil {
  let #(socket, seen) =
    serve(["HTTP/1.1 404 Not Found\r\nContent-Length: 2\r\n\r\nno"])
  assert ask(socket, 100) == Ok(#(404, <<"no">>))
  let assert Ok(_) = process.receive(seen, 1000)
  Nil
}

pub fn a_body_over_the_limit_is_no_answer_test() -> Nil {
  let #(socket, seen) =
    serve(["HTTP/1.1 200 OK\r\n\r\n", string.repeat("x", 101)])
  assert ask(socket, 100) == Error(ffi_local.TooLong)
  let assert Ok(_) = process.receive(seen, 1000)
  Nil
}

fn ask(
  socket: String,
  limit: Int,
) -> Result(#(Int, BitArray), ffi_local.Failure) {
  ffi_local.request(
    socket:,
    method: "post",
    path: "/v1/things?all=true",
    json: Some("{}"),
    timeout_ms: 2000,
    limit:,
  )
}

/// Takes a request, prints it, and answers with the other arguments.
const server =
  "
import socket, sys, time
listener = socket.socket(socket.AF_UNIX)
listener.bind(sys.argv[1])
listener.listen(1)
print('ready', end=' ', flush=True)
client = listener.accept()[0]
print(client.recv(10000).decode(), end='', flush=True)
for part in sys.argv[2:]:
    client.sendall(part.encode())
    time.sleep(0.02)
client.close()
"

/// The socket, and the request once the server has ended.
fn serve(parts: List(String)) -> #(String, process.Subject(String)) {
  let listens = process.new_subject()
  let request = process.new_subject()
  let path = "build/local-" <> int.to_string(int.random(1_000_000_000))
  process.spawn(fn() {
    let assert Ok(#(0, printed)) =
      ffi.run_executable(
        "/usr/bin/env",
        ["python3", "-c", server, path, ..parts],
        <<>>,
        fn(before, bytes) {
          case before {
            <<>> -> process.send(listens, Nil)
            _ -> Nil
          }
          bit_array.append(before, bytes)
        },
      )
    let assert Ok("ready " <> text) = bit_array.to_string(printed)
    process.send(request, text)
  })
  let assert Ok(Nil) = process.receive(listens, 5000)
  #(path, request)
}
