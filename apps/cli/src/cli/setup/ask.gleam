//// What the steps ask and say about a model.

import cli/command.{type Provider, type Wizard}
import cli/exit
import cli/setup/world.{type Terminal, type World}
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub fn variable(provider: Provider) -> Option(String) {
  case provider {
    command.OpenAi -> Some("OPENAI_API_KEY")
    command.OpenRouter -> Some("OPENROUTER_API_KEY")
    command.Anthropic -> Some("ANTHROPIC_API_KEY")
    command.Ollama | command.Compatible | command.ChatgptPlan -> None
  }
}

pub fn found(world: World, provider: Provider) -> String {
  case variable(provider) {
    Some(name) ->
      case world.environment(name) {
        Some(_) -> " (key found in " <> name <> ")"
        None -> ""
      }
    None -> ""
  }
}

pub fn missing(world: World, flag: String) -> world.Outcome {
  world.terminal.say("Missing: " <> flag)
  world.Ended(exit.Usage)
}

pub fn typed_key(world: World, wizard: Wizard) -> Option(String) {
  case wizard.interactive {
    False -> None
    True ->
      case world.terminal.secret("Key (hidden, Enter for none): ") {
        Ok("") | Error(world.Untyped) -> None
        Ok(key) -> Some(key)
      }
  }
}

/// A price in dollars with at most six decimals, as microdollars.
pub fn microdollars(text: String) -> Option(Int) {
  let text = string.replace(string.trim(text), ",", ".")
  let #(dollars, fraction) =
    string.split_once(text, ".") |> result.unwrap(#(text, "0"))
  let digits = fn(part) {
    part != ""
    && list.all(string.to_graphemes(part), string.contains("0123456789", _))
  }
  use <- bool.guard(
    !digits(dollars) || !digits(fraction) || string.length(fraction) > 6,
    None,
  )
  int.parse(dollars <> string.pad_end(fraction, 6, "0"))
  |> option.from_result
}

pub fn yes(world: World, question: String) -> Bool {
  case world.terminal.ask(question) {
    Ok(answer) -> {
      let answer = string.lowercase(string.trim(answer))
      answer == "y" || answer == "yes"
    }
    Error(world.Untyped) -> False
  }
}

pub fn headers(
  provider: Provider,
  key: Option(String),
) -> List(#(String, String)) {
  case key, provider {
    None, command.OpenAi
    | None, command.OpenRouter
    | None, command.Anthropic
    | None, command.Ollama
    | None, command.Compatible
    | None, command.ChatgptPlan
    -> []
    Some(key), command.Anthropic -> [
      #("x-api-key", key),
      #("anthropic-version", "2023-06-01"),
    ]
    Some(key), command.OpenAi
    | Some(key), command.OpenRouter
    | Some(key), command.Ollama
    | Some(key), command.Compatible
    | Some(key), command.ChatgptPlan
    -> [#("authorization", "Bearer " <> key)]
  }
}

pub fn pick(terminal: Terminal, models: List(String)) -> String {
  let shown = list.take(models, 30)
  list.index_map(shown, fn(name, at) {
    terminal.say("  " <> int.to_string(at + 1) <> ") " <> name)
  })
  let answer =
    terminal.ask(case shown {
      [] -> "Model name: "
      _ -> "Model (number or name): "
    })
    |> result.map(string.trim)
    |> result.unwrap("")
  case int.parse(answer) {
    Ok(at) -> list.drop(shown, at - 1) |> list.first |> result.unwrap(answer)
    Error(Nil) -> answer
  }
}

pub fn explain(provider: Provider, category: String, detail: String) -> String {
  let what = case category {
    "unreachable" -> "The hub cannot reach this address."
    "unauthorized" -> "The provider refused the key."
    "model_not_found" -> "The provider has no model of this name."
    "timeout" -> "The model did not answer in time."
    "bad_answer" -> "The model answered in a way Kumonren cannot use."
    other -> "The check failed: " <> other <> "."
  }
  let what = case detail {
    "" -> what
    _ -> what <> " (" <> detail <> ")"
  }
  case provider == command.Ollama && category == "unreachable" {
    True ->
      what
      <> " Ollama must listen beyond 127.0.0.1: start it with OLLAMA_HOST=0.0.0.0."
    False -> what
  }
}
