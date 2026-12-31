//// A local HTTPS API of Kubernetes. Each request waits for the test to inspect
//// it before the server can send the next answer.

import exception
import gleam/bytes_tree
import gleam/erlang/process.{type Pid, type Subject}
import gleam/http/request.{type Request}
import gleam/http/response
import gleam/string
import mist
import sandbox/kubernetes/api
import shellout
import simplifile

pub type Exchange {
  Exchange(request: Request(BitArray), reply: Subject(api.Answer))
}

pub type Server(a) {
  Server(pid: Pid, seen: Subject(Exchange), result: Subject(a))
}

pub fn answer(exchange: Exchange, status: Int, body: String) -> Nil {
  process.send(exchange.reply, api.Answer(status, body))
}

pub fn finish(server: Server(a)) -> a {
  let assert Ok(result) = process.receive(server.result, within: 4000)
  assert process.receive(server.seen, within: 0) == Error(Nil)
  result
}

/// Gives `run` the API in a process of its own.
pub fn exercise(run: fn(api.Api) -> a, check: fn(Server(a)) -> Nil) -> Nil {
  let assert Ok(path) =
    shellout.command(
      run: "mktemp",
      with: ["-d", "build/kube.XXXXXXXX"],
      in: ".",
      opt: [],
    )
  let directory = string.trim(path)
  use <- exception.defer(fn() {
    let assert Ok(Nil) = simplifile.delete(directory)
    Nil
  })
  credentials(directory)
  let seen = process.new_subject()
  let port = process.new_subject()
  let assert Ok(server) =
    mist.new(fn(received) {
      let assert Ok(read) = mist.read_body(received, 100_000)
      let reply = process.call(seen, 12_000, Exchange(read, _))
      response.new(reply.status)
      |> response.set_header("content-type", "application/json")
      |> response.set_body(mist.Bytes(bytes_tree.from_string(reply.body)))
    })
    |> mist.bind("127.0.0.1")
    |> mist.port(0)
    |> mist.with_tls(directory <> "/server.crt", directory <> "/server.key")
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let stopped =
    process.new_selector()
    |> process.select_specific_monitor(process.monitor(server.pid), fn(_) {
      Nil
    })
  use <- exception.defer(fn() {
    process.send_exit(server.pid)
    let assert Ok(Nil) = process.selector_receive(stopped, within: 5000)
    Nil
  })
  let assert Ok(number) = process.receive(port, within: 5000)
  let api = api.Api("127.0.0.1", number, directory, "workloads")
  let result = process.new_subject()
  process.spawn(fn() { process.send(result, run(api)) })
  check(Server(server.pid, seen, result))
}

fn credentials(directory: String) -> Nil {
  let certificate = fn(options) {
    let assert Ok(_) =
      shellout.command(
        run: "openssl",
        with: [
          "req",
          "-x509",
          "-newkey",
          "ec",
          "-pkeyopt",
          "ec_paramgen_curve:prime256v1",
          "-nodes",
          "-days",
          "1",
          ..options
        ],
        in: directory,
        opt: [],
      )
    Nil
  }
  certificate([
    "-subj", "/CN=Test CA", "-addext", "basicConstraints=critical,CA:TRUE",
    "-keyout", "ca.key", "-out", "ca.crt",
  ])
  certificate([
    "-CA", "ca.crt", "-CAkey", "ca.key", "-subj", "/CN=localhost", "-addext",
    "subjectAltName=IP:127.0.0.1,DNS:localhost", "-addext",
    "basicConstraints=critical,CA:FALSE", "-keyout", "server.key", "-out",
    "server.crt",
  ])
  let assert Ok(Nil) = simplifile.write(directory <> "/token", "test-token\n")
  Nil
}
