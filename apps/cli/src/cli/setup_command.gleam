//// The setup with the real terminal, computer and hub.

import cli/chatgpt
import cli/command.{type Wizard}
import cli/config
import cli/exit
import cli/hub.{type Hub}
import cli/setup/flow
import cli/setup/world.{
  type Unlisted, type Why, type World, Plan, Terminal, Unlisted, Untyped, Why,
  World,
}
import cli/submit
import cli/view
import ffi
import gleam/bit_array
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/io
import gleam/json
import gleam/option.{None, Some}
import gleam/result
import input
import simplifile

const list_ms = 5000

pub fn run(hub: Hub, wizard: Wizard) -> exit.Code {
  flow.run(world(hub), wizard)
}

fn world(hub: Hub) -> World {
  World(
    hub:,
    terminal: Terminal(
      say: fn(text) { io.println(view.clean(text)) },
      ask: fn(prompt) {
        input.input(prompt: view.clean(prompt)) |> result.replace_error(Untyped)
      },
      // A terminal that cannot hide the line is not asked for a secret.
      secret: fn(prompt) {
        ffi.read_secret(prompt)
        |> result.map_error(fn(_) {
          io.println(
            "This terminal cannot hide what you type. Use a terminal with hidden input, or see `kumonren help` for supported environment settings.",
          )
          Untyped
        })
      },
    ),
    environment: config.variable,
    models:,
    pause: fn() { process.sleep(1000) },
    plan: Plan(
      directory: config.variable("KUMONREN_CHATGPT_DIR"),
      ready: config.variable("KUMONREN_PLAN_READY") == Some("1"),
      on: config.variable("KUMONREN_PLAN_ON") == Some("1"),
      sign_in: fn(directory, interactive) {
        chatgpt.once(directory, interactive)
        |> result.map_error(fn(failure) { Why(chatgpt.describe(failure)) })
      },
      mark:,
      sign_out: fn(directory) {
        // It says itself how it went, and the plan goes either way.
        let _ = chatgpt.run_sign_out(directory)
        Nil
      },
    ),
    send: fn(text) { send(hub, text) },
  )
}

fn models(
  url: String,
  headers: List(#(String, String)),
) -> Result(List(String), Unlisted) {
  let reply =
    ffi.http_request(
      ffi.HttpGet,
      url: config.without_slash(url) <> "/models",
      headers:,
      timeout_ms: list_ms,
    )
  case reply {
    Ok(#(200, _, bytes)) -> {
      let ids = decode.list(decode.at(["id"], decode.string))
      bit_array.to_string(bytes)
      |> result.replace_error(Unlisted)
      |> result.try(fn(text) {
        json.parse(text, decode.at(["data"], ids))
        |> result.replace_error(Unlisted)
      })
    }
    _ -> Error(Unlisted)
  }
}

/// The host script reads this file when the run has ended.
fn mark(request: String) -> Result(Nil, Why) {
  use directory <- result.try(
    config.client_directory()
    |> result.replace_error(Why(
      "No place for the request: set KUMONREN_CONFIG.",
    )),
  )
  let path = directory <> "/plan-request"
  simplifile.write(path, request)
  |> result.replace_error(Why("Cannot write " <> path))
}

fn send(hub: Hub, text: String) -> exit.Code {
  let sent =
    submit.send(
      hub,
      command.Place(None, "setup"),
      text,
      None,
      None,
      None,
      command.Follow,
      command.Text,
    )
  case sent {
    Ok(code) -> code
    Error(failure) -> {
      io.println_error(hub.describe(failure))
      hub.exit_code(failure)
    }
  }
}
