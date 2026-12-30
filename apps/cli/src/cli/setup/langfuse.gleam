//// Optional metadata-only traces, checked and saved by the hub.

import cli/exit
import cli/hub
import cli/setup/calls
import cli/setup/world.{type World}
import gleam/result
import gleam/string

pub fn run(world: World) -> exit.Code {
  world.terminal.say(
    "Export metadata-only traces to Langfuse? Type cloud for the EU cloud, or custom for self-hosted or other regions.",
  )
  case
    world.terminal.ask("Langfuse (Enter skips): ")
    |> result.map(string.trim)
    |> result.map(string.lowercase)
  {
    Ok("") | Error(world.Untyped) -> exit.Success
    Ok("cloud") -> connect(world, "https://cloud.langfuse.com")
    Ok("custom") ->
      case
        world.terminal.ask(
          "Langfuse origin (for example, https://langfuse.example.com): ",
        )
        |> result.map(string.trim)
      {
        Ok("") | Error(world.Untyped) -> missing(world, "an origin")
        Ok(url) -> connect(world, url)
      }
    Ok(_) -> {
      world.terminal.say(
        "Langfuse was not configured. Choose cloud or custom, or press Enter to skip.",
      )
      exit.Usage
    }
  }
}

fn connect(world: World, url: String) -> exit.Code {
  case world.terminal.secret("Langfuse public key (hidden): ") {
    Ok("") | Error(world.Untyped) -> missing(world, "a public key")
    Ok(public_key) ->
      case world.terminal.secret("Langfuse secret key (hidden): ") {
        Ok("") | Error(world.Untyped) -> missing(world, "a secret key")
        Ok(secret_key) -> save(world, url, public_key, secret_key)
      }
  }
}

fn missing(world: World, what: String) -> exit.Code {
  world.terminal.say(
    "Langfuse was not configured. Provide "
    <> what
    <> "; keys must be typed in a terminal that supports hidden input.",
  )
  exit.Usage
}

fn save(
  world: World,
  url: String,
  public_key: String,
  secret_key: String,
) -> exit.Code {
  case calls.save_langfuse(world.hub, url, public_key, secret_key) {
    Error(failure) -> {
      world.terminal.say(explain(failure))
      hub.exit_code(failure)
    }
    Ok(#(revision, trace_id)) -> {
      world.terminal.say(
        "Langfuse accepted the synthetic trace "
        <> trace_id
        <> ". This does not confirm indexing; search for the trace in your Langfuse project.",
      )
      case calls.wait(world.hub, revision, world.pause) {
        Ok(Nil) -> {
          world.terminal.say("The Langfuse settings are active.")
          exit.Success
        }
        Error(failure) -> {
          world.terminal.say(
            "The Langfuse settings were saved, but the hub did not confirm they are active. Check the hub before trying again.",
          )
          hub.exit_code(failure)
        }
      }
    }
  }
}

fn explain(failure: hub.Failure) -> String {
  case failure {
    hub.Denied(422, "destination_conflict") ->
      "Langfuse was not configured. Remove KUMONREN_TRACES_URL from the hub before choosing Langfuse."
    hub.Denied(422, "invalid") ->
      "Langfuse was not configured. Check the origin and both project keys."
    hub.Denied(422, "invalid_body") ->
      "The hub did not understand the Langfuse request. Check that the hub and CLI are the same version."
    hub.Denied(422, "langfuse_refused") ->
      "Langfuse refused the synthetic trace. Check the project keys and region or origin."
    hub.Denied(422, "langfuse_unreachable") ->
      "The hub could not reach Langfuse. Check the origin and network access from the hub."
    hub.Denied(422, "langfuse_partial_rejection") ->
      "Langfuse rejected part of the synthetic trace. Check OTLP ingestion in the Langfuse project."
    hub.Denied(409, "setup_changed") | hub.Denied(503, "try_again") ->
      "The hub could not save the Langfuse settings. Run `kumonren setup` again."
    hub.SignedOut | hub.Denied(401, "not_for_keys") ->
      "The hub did not authorize Langfuse setup. Sign in as the installation operator."
    hub.Denied(404, _) ->
      "Langfuse setup is unavailable. Check that this hub supports personal installation setup."
    hub.Unanswered(_) | hub.Unreadable(_) ->
      "Could not confirm the outcome of Langfuse setup. Check the hub before trying again."
    hub.Denied(_, _) ->
      "The hub refused Langfuse setup. Check the hub and run `kumonren setup` again."
  }
}
