import audit
import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/process.{type Subject}
import gleam/http
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/json
import gleam/option.{None, Some}
import gleam/string
import hub/autonomy
import hub/browser_setup.{Browser}
import hub/context.{type Context, Context}
import hub/support
import mcp_hub
import mist
import models

pub type World {
  World(
    context: Context,
    asked: Subject(String),
    recorded: Subject(audit.Action),
  )
}

fn printed(script: String, origin: String, password: String) -> String {
  let has = string.contains(script, _)
  let there = [
    #("url", json.string(origin <> "/login")),
    #("origin", json.string(origin)),
  ]
  case has("# screenshot"), has("# sign_in"), has("# describe") {
    True, _, _ -> bit_array.base64_encode(<<255, 216, 255, 224, 0, 16>>, True)
    _, True, _ ->
      json.to_string(
        json.object([
          #("url", json.string("https://site.test/?p=" <> password)),
          #("title", json.string("Hello " <> password)),
          #("filled", json.array(["password"], json.string)),
        ]),
      )
    _, _, True ->
      json.to_string(json.object([#("label", json.string("Buy now")), ..there]))
    _, _, _ ->
      json.to_string(json.object([#("title", json.string("Sign in")), ..there]))
  }
}

fn launcher(
  received: request.Request(mist.Connection),
  asked: Subject(String),
  password: String,
) -> response.Response(mist.ResponseData) {
  let assert Ok(read) = mist.read_body(received, 200_000)
  let assert Ok(body) = bit_array.to_string(read.body)
  let #(status, reply) = case received.method {
    http.Put -> {
      process.send(asked, "start " <> received.path)
      #(204, "")
    }
    _ -> {
      let command = support.text_of(body, "command")
      // The first line of a script names it.
      let name = case string.split_once(command, "\n") {
        Ok(#(line, _)) -> line
        Error(Nil) -> command
      }
      process.send(asked, "look " <> received.path <> " " <> name)
      // A browser of this token has gone on to another site.
      let origin = case request.get_header(received, "authorization") {
        Ok("Bearer moved") -> "https://other.test"
        _ -> "https://site.test"
      }
      #(
        200,
        json.to_string(
          json.object([
            #("exit_code", json.int(0)),
            #("timed_out", json.bool(False)),
            #("cut", json.bool(False)),
            #("output", json.string(printed(command, origin, password))),
          ]),
        ),
      )
    }
  }
  response.new(status)
  |> response.set_body(mist.Bytes(bytes_tree.from_string(reply)))
}

pub fn with_browser(password: String, run: fn(World) -> Nil) -> Nil {
  use database <- support.with_database
  let asked = process.new_subject()
  let recorded = process.new_subject()
  let ports = process.new_subject()
  let assert Ok(server) =
    mist.new(launcher(_, asked, password))
    |> mist.bind("127.0.0.1")
    |> mist.port(0)
    |> mist.after_start(fn(port, _, _) { process.send(ports, port) })
    |> mist.start
  let assert Ok(port) = process.receive(ports, 2000)
  let assert Ok(vault) = mcp_hub.vault(string.repeat("v", 32))
  let context = support.hub(database, None)
  let assert Ok(route) = models.seeing(context.route, 1000)
  let url = "http://127.0.0.1:" <> int.to_string(port)
  let context =
    Context(
      ..context,
      route:,
      // The installation's default: what a person's own mode says shows.
      autonomy: autonomy.Full,
      browser: Some(Browser(url, "secret", vault)),
      record: fn(action) {
        process.send(recorded, action)
        Ok(Nil)
      },
    )
  support.drain(context)
  run(World(context, asked, recorded))
  process.unlink(server.pid)
  process.send_exit(server.pid)
}
