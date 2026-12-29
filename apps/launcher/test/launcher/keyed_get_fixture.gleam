import gleam/bytes_tree
import gleam/dict.{type Dict}
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/http.{Post}
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/json
import gleam/list
import gleam/string
import mist
import sandbox
import shellout

pub const token = "launcher-only-0123456789abcdef012345"

pub const proof = "turn-only-0123456789abcdef0123456789"

pub const synthetic = "bearer-secret-test-only-624578991002"

pub type Event {
  Admission
  Producer
  Get(Dict(String, String))
  Finish
}

pub fn hub(
  events: Subject(Event),
  grant: String,
  status: Int,
  answer: String,
) -> String {
  serving(events, grant, status, answer, fn(_) { Nil })
}

pub fn serving(
  events: Subject(Event),
  grant: String,
  status: Int,
  answer: String,
  admitted_id: fn(String) -> Nil,
) -> String {
  let port = process.new_subject()
  let handle = fn(received: request.Request(mist.Connection)) {
    let assert Ok(read) = mist.read_body(received, 32_000)
    assert read.method == Post
    assert request.get_header(read, "authorization") == Ok("Bearer " <> token)
    assert request.get_header(read, "content-type") == Ok("application/json")
    let assert Ok(body) =
      json.parse_bits(read.body, decode.dict(decode.string, decode.string))
    let #(code, text) = case read.path {
      "/internal/v1/sandbox-operations/admit" -> {
        assert dict.get(body, "action") == Ok("command")
        let assert Ok(id) = dict.get(body, "operation_id")
        admitted_id(id)
        process.send(events, Admission)
        case grant {
          "" -> #(409, "")
          _ -> #(200, grant)
        }
      }
      "/internal/v1/sandbox-operations/keyed-get" -> {
        process.send(events, Get(body))
        case status {
          0 -> process.kill(process.self())
          _ -> Nil
        }
        #(status, answer)
      }
      "/internal/v1/sandbox-operations/finish" -> {
        process.send(events, Finish)
        #(204, "")
      }
      _ -> panic as "unexpected callback"
    }
    response.new(code)
    |> response.set_header("x-test-secret", synthetic)
    |> response.set_body(mist.Bytes(bytes_tree.from_string(text)))
  }
  let assert Ok(_) =
    mist.new(handle)
    |> mist.port(0)
    |> mist.bind("127.0.0.1")
    |> mist.after_start(fn(number, _, _) { process.send(port, number) })
    |> mist.start
  let assert Ok(number) = process.receive(port, within: 2000)
  "http://127.0.0.1:" <> int.to_string(number)
}

pub fn shell(command: String, seconds: Int) -> sandbox.Output {
  shell_in(".", command, seconds)
}

pub fn shell_in(
  directory: String,
  command: String,
  seconds: Int,
) -> sandbox.Output {
  let assert Ok(here) = shellout.command(run: "pwd", with: [], in: ".", opt: [])
  let script = string.trim(here) <> "/../../deploy/sandbox/run-command.sh"
  let assert Ok(printed) =
    shellout.command(
      run: "bash",
      with: [script, int.to_string(seconds), "200000", command],
      in: directory,
      opt: [],
    )
  let assert [last, ..lines] = string.split(printed, "\n") |> list.reverse
  let assert Ok([code, timed_out, cut]) =
    string.split(last, " ") |> list.try_map(int.parse)
  sandbox.Output(
    lines |> list.reverse |> string.join("\n"),
    code,
    case timed_out == 1 {
      True -> sandbox.TimedOut
      False -> sandbox.Exited
    },
    case cut == 1 {
      True -> sandbox.Cut
      False -> sandbox.Whole
    },
  )
}
