//// The model: find access to one, prove it with a real answer, store it.

import cli/command.{type Provider, type Wizard}
import cli/exit
import cli/hub
import cli/setup/ask
import cli/setup/calls.{type Candidate, type State, Candidate}
import cli/setup/plan
import cli/setup/world.{type World}
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri

const ollama_here = "http://127.0.0.1:11434/v1"

/// The hub runs in a container: this name is the computer itself.
const ollama_from_hub = "http://host.docker.internal:11434/v1"

pub fn run(
  world: World,
  wizard: Wizard,
  state: State,
) -> Result(world.Outcome, hub.Failure) {
  let say = world.terminal.say
  let on = world.plan.on && state.url == plan.gateway
  case world.plan.ready, state.connected {
    True, _ -> plan.started(world)
    False, True -> {
      say("Model: " <> state.model <> " at " <> state.url)
      case wizard.provider, wizard.url, wizard.model {
        None, None, None ->
          case wizard.interactive && typed_change(world) {
            True -> choose(world, wizard, state)
            False -> Ok(world.Settled(on))
          }
        _, _, _ -> choose(world, wizard, state)
      }
    }
    False, False -> choose(world, wizard, state)
  }
}

fn typed_change(world: World) -> Bool {
  case world.terminal.ask("Press Enter to keep it, or type change: ") {
    Ok(answer) -> string.trim(answer) != ""
    Error(world.Untyped) -> False
  }
}

fn choose(
  world: World,
  wizard: Wizard,
  state: State,
) -> Result(world.Outcome, hub.Failure) {
  case wizard.provider, wizard.url, wizard.model {
    Some(provider), _, _ -> connect(world, wizard, state, provider)
    None, Some(_), _ -> connect(world, wizard, state, command.Compatible)
    None, None, _ ->
      case wizard.interactive, wizard.model {
        True, _ -> menu(world, wizard, state)
        // Only another model at the address that is connected.
        False, Some(_) if state.connected ->
          connect(
            world,
            command.Wizard(..wizard, url: Some(state.url)),
            state,
            command.Compatible,
          )
        False, _ -> {
          world.terminal.say(
            "No model was named: pass --provider NAME and --model NAME.",
          )
          // A run for the chat alone needs none.
          case state.connected, wizard.chat {
            False, None -> Ok(world.Ended(exit.Usage))
            _, _ -> Ok(world.Settled(False))
          }
        }
      }
  }
}

fn menu(
  world: World,
  wizard: Wizard,
  state: State,
) -> Result(world.Outcome, hub.Failure) {
  let say = world.terminal.say
  say("Where does the model come from?")
  say("  1) OpenAI" <> ask.found(world, command.OpenAi))
  say("  2) OpenRouter" <> ask.found(world, command.OpenRouter))
  say("  3) Anthropic" <> ask.found(world, command.Anthropic))
  say(
    "  4) Ollama on this computer"
    <> case world.models(ollama_here, []) {
      Ok(_) -> " (it answers)"
      Error(world.Unlisted) -> ""
    },
  )
  say("  5) Another OpenAI-compatible address")
  say("  6) Your ChatGPT plan")
  case world.terminal.ask("Number (Enter skips): ") |> result.map(string.trim) {
    Ok("1") -> connect(world, wizard, state, command.OpenAi)
    Ok("2") -> connect(world, wizard, state, command.OpenRouter)
    Ok("3") -> connect(world, wizard, state, command.Anthropic)
    Ok("4") -> connect(world, wizard, state, command.Ollama)
    Ok("5") -> connect(world, wizard, state, command.Compatible)
    Ok("6") -> connect(world, wizard, state, command.ChatgptPlan)
    Ok("") | Error(world.Untyped) ->
      Ok(world.Settled(world.plan.on && state.url == plan.gateway))
    Ok(_) -> menu(world, wizard, state)
  }
}

fn connect(
  world: World,
  wizard: Wizard,
  state: State,
  provider: Provider,
) -> Result(world.Outcome, hub.Failure) {
  case provider {
    command.ChatgptPlan -> plan.connect(world, wizard, state)
    command.OpenAi ->
      hosted(world, wizard, state, provider, "https://api.openai.com/v1")
    command.OpenRouter ->
      hosted(world, wizard, state, provider, "https://openrouter.ai/api/v1")
    command.Anthropic ->
      hosted(world, wizard, state, provider, "https://api.anthropic.com/v1")
    command.Ollama -> {
      let url = option.unwrap(wizard.url, ollama_from_hub)
      // A local server asks no key, and the hub wants one for a new address.
      named(world, wizard, state, provider, url, ollama_here, Some("ollama"))
    }
    command.Compatible -> {
      let url = case wizard.url, wizard.interactive {
        Some(url), _ -> url
        None, True ->
          world.terminal.ask("Address (such as https://host/v1): ")
          |> result.map(string.trim)
          |> result.unwrap("")
        None, False -> ""
      }
      case url {
        "" -> Ok(ask.missing(world, "--url"))
        _ -> {
          let key = case world.environment("KUMONREN_SETUP_KEY") {
            Some(key) -> Some(key)
            None -> ask.typed_key(world, wizard)
          }
          let key = case key {
            None if url != state.url -> Some("none")
            _ -> key
          }
          named(world, wizard, state, provider, url, url, key)
        }
      }
    }
  }
}

fn hosted(
  world: World,
  wizard: Wizard,
  state: State,
  provider: Provider,
  provider_url: String,
) -> Result(world.Outcome, hub.Failure) {
  let url = option.unwrap(wizard.url, provider_url)
  let explicit_key = world.environment("KUMONREN_SETUP_KEY")
  case
    explicit_key == None
    && url != provider_url
    && !same_https_origin(url, provider_url)
  {
    True ->
      Ok(ask.missing(world, "KUMONREN_SETUP_KEY for a custom provider address"))
    False -> {
      let key =
        option.lazy_or(explicit_key, fn() {
          provider_key(world, wizard, provider, url)
          |> option.lazy_or(fn() { ask.typed_key(world, wizard) })
        })
      case key, url == state.url {
        None, False -> Ok(ask.missing(world, "a key (KUMONREN_SETUP_KEY)"))
        _, _ -> named(world, wizard, state, provider, url, url, key)
      }
    }
  }
}

fn same_https_origin(url: String, provider_url: String) -> Bool {
  case https_host(url) {
    Some(host) -> https_host(provider_url) == Some(host)
    None -> False
  }
}

fn https_host(url: String) -> Option(String) {
  case uri.parse(url) {
    Ok(uri.Uri(
      scheme: Some("https"),
      userinfo: None,
      host: Some(host),
      port:,
      ..,
    )) ->
      case port {
        None | Some(443) -> Some(string.lowercase(host))
        Some(_) -> None
      }
    _ -> None
  }
}

fn provider_key(
  world: World,
  wizard: Wizard,
  provider: Provider,
  url: String,
) -> Option(String) {
  use variable <- option.then(ask.variable(provider))
  use key <- option.then(world.environment(variable))
  // Without a terminal the named provider is the yes.
  case
    !wizard.interactive
    || ask.yes(
      world,
      "Use the key found in " <> variable <> " at " <> url <> "? [y/N] ",
    )
  {
    True -> Some(key)
    False -> None
  }
}

/// Asks for the name of the model and goes on to the check.
fn named(
  world: World,
  wizard: Wizard,
  state: State,
  provider: Provider,
  url: String,
  listed_at: String,
  key: Option(String),
) -> Result(world.Outcome, hub.Failure) {
  let name = case wizard.model, wizard.interactive {
    Some(name), _ -> name
    None, True ->
      ask.pick(
        world.terminal,
        world.models(listed_at, ask.headers(provider, key))
          |> result.unwrap([]),
      )
    None, False if url == state.url -> state.model
    None, False -> ""
  }
  case name {
    "" -> Ok(ask.missing(world, "--model"))
    _ -> {
      use numbers <- priced(world, wizard, state, url, name)
      let candidate = Candidate(url, name, key, numbers)
      prove(world, wizard, state, provider, candidate)
    }
  }
}

/// Goes on with the prices of the model in microdollars. The connected model keeps
/// its own without an answer; those of another one are never guessed.
fn priced(
  world: World,
  wizard: Wizard,
  state: State,
  url: String,
  model: String,
  next: fn(List(#(String, Int))) -> Result(world.Outcome, hub.Failure),
) -> Result(world.Outcome, hub.Failure) {
  let kept = state.connected && url == state.url && model == state.model
  let typed = fn(variable, side) {
    case world.environment(variable), wizard.interactive && !kept {
      Some(text), _ -> Some(text)
      None, True ->
        world.terminal.ask(
          side <> " price, $ per million tokens (0: a free model of your own): ",
        )
        |> option.from_result
      None, False -> None
    }
  }
  let input = typed("KUMONREN_SETUP_INPUT_PRICE", "Input")
  let output = typed("KUMONREN_SETUP_OUTPUT_PRICE", "Output")
  case input, output {
    None, None if kept -> next([])
    _, _ ->
      case
        option.then(input, ask.microdollars),
        option.then(output, ask.microdollars)
      {
        Some(input), Some(output) -> {
          case input, output {
            0, 0 ->
              world.terminal.say(
                "Spending limits count nothing for a model that costs 0.",
              )
            _, _ -> Nil
          }
          next([#("input_price", input), #("output_price", output)])
        }
        _, _ ->
          Ok(ask.missing(
            world,
            "KUMONREN_SETUP_INPUT_PRICE and KUMONREN_SETUP_OUTPUT_PRICE, in dollars per million tokens",
          ))
      }
  }
}

/// A candidate that fails its check is never stored.
fn prove(
  world: World,
  wizard: Wizard,
  state: State,
  provider: Provider,
  candidate: Candidate,
) -> Result(world.Outcome, hub.Failure) {
  world.terminal.say("Asking the model for a short answer...")
  use checked <- result.try(calls.check(world.hub, candidate))
  case checked {
    calls.Done(Nil) -> save(world, wizard, state, candidate)
    calls.NoAnswer(category, detail) -> {
      world.terminal.say(ask.explain(provider, category, detail))
      again(world, wizard, state, provider, candidate)
    }
    calls.Wrong(setting) -> {
      world.terminal.say("The hub does not take this value: " <> setting)
      again(world, wizard, state, provider, candidate)
    }
  }
}

fn again(
  world: World,
  wizard: Wizard,
  state: State,
  provider: Provider,
  candidate: Candidate,
) -> Result(world.Outcome, hub.Failure) {
  let answer = case wizard.interactive {
    True ->
      world.terminal.ask("r: try again, c: choose another, s: skip [s] ")
      |> result.map(string.trim)
      |> result.unwrap("s")
    False -> ""
  }
  case wizard.interactive, answer {
    False, _ -> Ok(world.Ended(exit.Refused))
    True, "r" -> prove(world, wizard, state, provider, candidate)
    True, "c" ->
      menu(world, command.Wizard(..wizard, url: None, model: None), state)
    True, _ -> Ok(world.Settled(world.plan.on && state.url == plan.gateway))
  }
}

fn save(
  world: World,
  wizard: Wizard,
  state: State,
  candidate: Candidate,
) -> Result(world.Outcome, hub.Failure) {
  use saved <- result.try(calls.save_model(world.hub, candidate))
  case saved {
    calls.Done(revision) -> {
      use Nil <- result.map(calls.wait(world.hub, revision, world.pause))
      world.terminal.say("The model is connected: " <> candidate.model)
      let was_plan = world.plan.on && state.url == plan.gateway
      case was_plan && candidate.url != plan.gateway, world.plan.directory {
        True, Some(directory) -> plan.leave(world, directory)
        _, _ -> world.Settled(candidate.url == plan.gateway)
      }
    }
    calls.NoAnswer(category, detail) -> {
      world.terminal.say(ask.explain(command.Compatible, category, detail))
      Ok(world.Ended(exit.Refused))
    }
    calls.Wrong(setting) -> {
      world.terminal.say("The hub does not take this value: " <> setting)
      case wizard.interactive {
        True -> menu(world, wizard, state)
        False -> Ok(world.Ended(exit.Refused))
      }
    }
  }
}
