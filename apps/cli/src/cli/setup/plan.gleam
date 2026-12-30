//// The ChatGPT plan: the sign-in first, then the host script starts the services
//// of the plan and runs the setup again, which checks and stores it.

import cli/command.{type Wizard}
import cli/exit
import cli/hub
import cli/setup/ask
import cli/setup/calls.{type Candidate, type State, Candidate}
import cli/setup/world.{type World}
import gleam/option.{None, Some}
import gleam/result

/// Where the hub reaches the model gateway of the plan.
pub const gateway = "http://model-gateway:4000/v1"

/// How often a check of a plan that has just started is tried.
const plan_tries = 30

/// The plan is left: its tokens go, and the host script removes its services.
pub fn leave(world: World, directory: String) -> world.Outcome {
  world.plan.sign_out(directory)
  case world.plan.mark("off\n") {
    Ok(Nil) -> {
      world.terminal.say(
        "The ChatGPT plan is removed. Run `kumonren setup` again to add a chat.",
      )
      world.Ended(exit.Success)
    }
    Error(world.Why(why)) -> {
      world.terminal.say(why)
      world.Ended(exit.Refused)
    }
  }
}

/// The sign-in comes first, then the host script starts the services of the
/// plan and runs the setup again.
pub fn connect(
  world: World,
  wizard: Wizard,
  state: State,
) -> Result(world.Outcome, hub.Failure) {
  let say = world.terminal.say
  case world.plan.directory, state.chat, wizard.chat {
    None, _, _ -> {
      say(
        "A ChatGPT plan cannot be added from here. See docs/guide/chatgpt-plan.md.",
      )
      Ok(world.Ended(exit.Refused))
    }
    Some(_), chat, wanted if chat != "none" && wanted != Some(command.NoChat) -> {
      say(
        "A ChatGPT plan serves only you: first run `kumonren setup --chat none`.",
      )
      Ok(world.Ended(exit.Refused))
    }
    Some(directory), chat, _ -> {
      use Nil <- result.try(case chat {
        "none" -> Ok(Nil)
        _ -> {
          use said <- result.try(
            calls.save_chat(world.hub, [#("kind", "none")]),
          )
          case said {
            calls.Done(revision) -> calls.wait(world.hub, revision, world.pause)
            calls.NoAnswer(..) | calls.Wrong(_) ->
              Error(hub.Unreadable("it did not disconnect the chat"))
          }
        }
      })
      let marked = {
        use Nil <- result.try(world.plan.sign_in(directory, wizard.interactive))
        // The names that a plan offers change; the person says which one.
        let name = case wizard.model, wizard.interactive {
          Some(name), _ -> name
          None, True -> ask.pick(world.terminal, [])
          None, False -> ""
        }
        case name {
          "" -> Error(world.Why("Missing: --model"))
          _ -> world.plan.mark("model=" <> name <> "\n")
        }
      }
      case marked {
        Ok(Nil) -> {
          say("Starting the services of the plan...")
          Ok(world.Ended(exit.Success))
        }
        Error(world.Why(why)) -> {
          say(why)
          Ok(world.Ended(exit.Refused))
        }
      }
    }
  }
}

/// The services of the plan have just started: check them and store.
pub fn started(world: World) -> Result(world.Outcome, hub.Failure) {
  case world.environment("KUMONREN_SETUP_KEY") {
    None -> Ok(ask.missing(world, "the key of the model gateway"))
    Some(key) ->
      starting(
        world,
        Candidate(gateway, "chatgpt", Some(key), [
          #("input_price", 1),
          #("output_price", 1),
        ]),
        plan_tries,
      )
  }
}

fn starting(
  world: World,
  candidate: Candidate,
  left: Int,
) -> Result(world.Outcome, hub.Failure) {
  use checked <- result.try(calls.check(world.hub, candidate))
  case checked {
    calls.Done(Nil) -> store(world, candidate)
    calls.NoAnswer(..) if left > 0 -> {
      world.pause()
      starting(world, candidate, left - 1)
    }
    calls.NoAnswer(category, detail) -> {
      world.terminal.say(ask.explain(command.ChatgptPlan, category, detail))
      Ok(world.Ended(exit.Refused))
    }
    calls.Wrong(setting) -> {
      world.terminal.say("The hub does not take this value: " <> setting)
      Ok(world.Ended(exit.Refused))
    }
  }
}

fn store(
  world: World,
  candidate: Candidate,
) -> Result(world.Outcome, hub.Failure) {
  use saved <- result.try(calls.save_model(world.hub, candidate))
  case saved {
    calls.Done(revision) -> {
      use Nil <- result.map(calls.wait(world.hub, revision, world.pause))
      world.terminal.say("The model is connected: your ChatGPT plan.")
      world.Settled(plan: True)
    }
    calls.NoAnswer(category, detail) -> {
      world.terminal.say(ask.explain(command.ChatgptPlan, category, detail))
      Ok(world.Ended(exit.Refused))
    }
    calls.Wrong(setting) -> {
      world.terminal.say("The hub does not take this value: " <> setting)
      Ok(world.Ended(exit.Refused))
    }
  }
}
