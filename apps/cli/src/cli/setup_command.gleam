//// The setup with the real terminal, computer and hub.

import cli/chatgpt
import cli/command.{type Target, type Wizard}
import cli/config
import cli/exit
import cli/hub.{type Hub}
import cli/setup/flow
import cli/setup/model_catalog
import cli/setup/team
import cli/setup/team_input
import cli/setup/team_status
import cli/setup/world.{
  type Terminal, type Why, type World, Plan, Terminal, Untyped, Why, World,
}
import cli/submit
import cli/view
import ffi
import gleam/erlang/process
import gleam/io
import gleam/option.{None, Some}
import gleam/result
import input
import simplifile

pub fn run(hub: Hub, wizard: Wizard) -> exit.Code {
  flow.run(world(hub), wizard)
}

pub fn run_team(target: Target, output: String, wizard: Wizard) -> exit.Code {
  let inputs =
    team_input.Inputs(config.variable, terminal(), wizard.interactive)
  team.run(inputs, target, output, wizard)
}

pub fn check_local(directory: String) -> exit.Code {
  case team_status.local(directory) {
    Ok(status) -> {
      team_status.show(terminal(), status)
      exit.Success
    }
    Error(problem) -> {
      io.println_error(team_input.describe(problem))
      exit.Usage
    }
  }
}

pub fn check_live(hub: Hub) -> Result(exit.Code, hub.Failure) {
  use status <- result.map(team_status.live(hub))
  team_status.show(terminal(), status)
  exit.Success
}

fn terminal() -> Terminal {
  Terminal(
    say: fn(text) { io.println(view.clean(text)) },
    ask: fn(prompt) {
      input.input(prompt: view.clean(prompt)) |> result.replace_error(Untyped)
    },
    // A terminal that cannot hide the line is not asked for a secret.
    secret: fn(prompt) {
      ffi.read_secret(prompt)
      |> result.map_error(fn(_) {
        io.println(
          "This terminal cannot hide what you type: set the secret in the environment (see `kumonren help`).",
        )
        Untyped
      })
    },
  )
}

fn world(hub: Hub) -> World {
  World(
    hub:,
    terminal: terminal(),
    environment: config.variable,
    models: fn(url, headers) {
      model_catalog.discover(ffi.trust.system, url, headers)
    },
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
