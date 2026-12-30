//// `kumonren setup`: model, chat, optional tracing, and a first message.
//// The terminal and the web UI change the same settings of the hub.

import cli/command.{type Wizard}
import cli/exit
import cli/hub
import cli/setup/calls
import cli/setup/chat
import cli/setup/langfuse
import cli/setup/model
import cli/setup/world.{type World}
import gleam/option.{None, Some}
import gleam/result
import gleam/string

pub fn run(world: World, wizard: Wizard) -> exit.Code {
  case steps(world, wizard) {
    Ok(code) -> code
    Error(failure) -> {
      world.terminal.say(case failure == hub.Denied(404, "not_available") {
        True ->
          "This installation is not set up here: its operator sets it, or its company signs people in."
        False -> hub.describe(failure)
      })
      hub.exit_code(failure)
    }
  }
}

fn steps(world: World, wizard: Wizard) -> Result(exit.Code, hub.Failure) {
  use state <- result.try(calls.read(world.hub))
  use outcome <- result.try(model.run(world, wizard, state))
  case outcome {
    world.Ended(code) -> Ok(code)
    world.Settled(plan:) -> {
      // Read anew: the model step may have changed it.
      use state <- result.try(calls.read(world.hub))
      use code <- result.map(case plan {
        True -> Ok(without_chat(world, wizard))
        False -> chat.run(world, wizard, state)
      })
      let tracing = case code == exit.Success && wizard.interactive {
        True -> langfuse.run(world)
        False -> exit.Success
      }
      case tracing == exit.Success {
        True -> {
          finish(world, wizard, state.connected)
          code
        }
        False -> tracing
      }
    }
  }
}

fn without_chat(world: World, wizard: Wizard) -> exit.Code {
  case wizard.chat {
    Some(command.Mattermost) | Some(command.Slack) | Some(command.Telegram) -> {
      world.terminal.say("A ChatGPT plan serves only you: no chat is added.")
      exit.Refused
    }
    Some(command.NoChat) | None -> exit.Success
  }
}

fn finish(world: World, wizard: Wizard, connected: Bool) -> Nil {
  let say = world.terminal.say
  say("Open " <> world.hub.url <> "/app/ and sign in with your token.")
  case connected {
    False -> say("No model is connected yet: run `kumonren setup` again.")
    True ->
      case wizard.interactive {
        False -> Nil
        True ->
          case
            world.terminal.ask("Send a first message now (Enter skips): ")
            |> result.map(string.trim)
          {
            Ok("") | Error(world.Untyped) -> Nil
            Ok(text) -> {
              let _ = world.send(text)
              Nil
            }
          }
      }
  }
}
