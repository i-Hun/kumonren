//// A loopback S3 peer that records the client's requests.

import gleam/bytes_tree
import gleam/erlang/process.{type Subject}
import gleam/http
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/option.{None, Some}
import mist

/// Method, path with query, host and body.
pub type Got =
  #(http.Method, String, String, BitArray)

pub fn serving(
  answer: fn(http.Method, String) -> #(Int, String),
  run: fn(String, Subject(Got)) -> Nil,
) -> Nil {
  let got = process.new_subject()
  let opened = process.new_subject()
  let assert Ok(server) =
    fn(request) {
      let assert Ok(whole) = mist.read_body(request, 1000)
      let assert Ok(host) = request.get_header(whole, "host")
      let path = case whole.query {
        Some(query) -> whole.path <> "?" <> query
        None -> whole.path
      }
      process.send(got, #(whole.method, path, host, whole.body))
      let #(status, body) = answer(whole.method, path)
      response.new(status)
      |> response.set_body(mist.Bytes(bytes_tree.from_string(body)))
    }
    |> mist.new
    |> mist.port(0)
    |> mist.after_start(fn(port, _, _) { process.send(opened, port) })
    |> mist.start
  let assert Ok(port) = process.receive(opened, 1000)
  run("http://localhost:" <> int.to_string(port), got)
  process.send_exit(server.pid)
}
