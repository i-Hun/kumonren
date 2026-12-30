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
import cli/sign_in
import cli/submit
import cli/view
import ffi
import gleam/bit_array
import gleam/crypto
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
  let setting = fn(name) {
    case name {
      "KUMONREN_CA_FILE" -> config.team_ca_file()
      _ -> config.variable(name)
    }
  }
  let inputs = team_input.Inputs(setting, terminal(), wizard.interactive)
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
  case team_trust() {
    Error(problem) -> Ok(bad_team_input(problem))
    Ok(trust) -> {
      use status <- result.map(team_status.live(hub, trust, []))
      team_status.show(terminal(), status)
      exit.Success
    }
  }
}

pub fn verify(url: String) -> exit.Code {
  let url = config.without_slash(url)
  let input = {
    let name = "team HTTPS origin"
    use address <- result.try(team_input.address(url, name, True))
    case address.path {
      "" -> team_trust()
      _ -> Error(team_input.Invalid(name))
    }
  }
  case input {
    Error(problem) -> bad_team_input(problem)
    Ok(trust) ->
      case verified(url, trust) {
        Ok(path) -> {
          io.println(
            "Verified: OpenID Connect sign-in with this deployment's client and redirect.",
          )
          io.println("Administrator sign-in kept in " <> path)
          exit.Success
        }
        Error(failure) -> {
          io.println_error(case failure {
            sign_in.FromHub(hub.Denied(403, "forbidden")) ->
              "Sign in as an administrator of the team deployment."
            sign_in.FromHub(hub.Denied(404, _)) ->
              "This hub has no team setup status."
            sign_in.FromHub(hub.Unanswered(_)) ->
              "Could not reach the hub. Check its HTTPS address and CA trust."
            sign_in.FromHub(hub.Denied(..))
            | sign_in.FromHub(hub.SignedOut)
            | sign_in.FromHub(hub.Unreadable(_)) ->
              "The hub did not confirm the fresh sign-in. Start verification again and paste its browser code."
            sign_in.NotAnAddress(..)
            | sign_in.NotEncrypted(..)
            | sign_in.NothingEntered
            | sign_in.CompanyRequired
            | sign_in.InvalidBrowserCode
            | sign_in.Kept(_) -> sign_in.describe(failure)
          })
          sign_in.exit_code(failure)
        }
      }
  }
}

fn verified(
  url: String,
  trust: ffi.Authorities,
) -> Result(String, sign_in.Failure) {
  let challenge = crypto.strong_random_bytes(16) |> bit_array.base16_encode
  use #(signed, proof) <- result.try(sign_in.verification(url, challenge, trust))
  use status <- result.try(
    team_status.live(signed, trust, [
      #("x-kumonren-setup-verification", challenge <> "." <> proof),
    ])
    |> result.map_error(sign_in.FromHub),
  )
  case status.not_checked {
    [] -> config.save(signed) |> result.map_error(sign_in.Kept)
    [_, ..] -> Error(sign_in.FromHub(hub.Unreadable("fresh team sign-in")))
  }
}

fn team_trust() -> Result(ffi.Authorities, team_input.Problem) {
  use #(trust, _) <- result.map(
    config.team_ca_file() |> option.unwrap("") |> team_input.authorities,
  )
  trust
}

fn bad_team_input(problem: team_input.Problem) -> exit.Code {
  io.println_error(team_input.describe(problem))
  exit.Usage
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
          "This terminal cannot hide what you type. Use a terminal with hidden input, or see `kumonren help` for supported environment settings.",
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
