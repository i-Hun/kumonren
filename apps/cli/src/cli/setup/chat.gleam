//// A chat where the agent also answers, beside those that are set. The step can
//// be skipped.

import cli/command.{type ChatKind, type Wizard}
import cli/exit
import cli/hub
import cli/setup/calls.{type State}
import cli/setup/world.{type World}
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string

pub fn run(
  world: World,
  wizard: Wizard,
  state: State,
) -> Result(exit.Code, hub.Failure) {
  case wizard.chat, wizard.interactive {
    Some(kind), _ -> connect(world, wizard, kind)
    None, False -> Ok(exit.Success)
    None, True -> {
      world.terminal.say(case state.chats {
        [] -> "Connect a chat? mattermost, slack or telegram."
        kinds ->
          "Chats: "
          <> string.join(kinds, ", ")
          <> ". Type mattermost, slack or telegram to add or change one, or none to turn all off."
      })
      case
        world.terminal.ask("Enter keeps it as it is: ")
        |> result.map(string.trim)
      {
        Ok("mattermost") -> connect(world, wizard, command.Mattermost)
        Ok("slack") -> connect(world, wizard, command.Slack)
        Ok("telegram") -> connect(world, wizard, command.Telegram)
        Ok("none") -> connect(world, wizard, command.NoChat)
        Ok("") | Error(world.Untyped) -> Ok(exit.Success)
        Ok(_) -> run(world, wizard, state)
      }
    }
  }
}

/// A token from the environment, or typed hidden. Without one the hub keeps
/// what it has, or says which one it misses.
fn token(
  world: World,
  wizard: Wizard,
  field: String,
  variable: String,
  prompt: String,
) -> List(#(String, String)) {
  let value = case world.environment(variable), wizard.interactive {
    Some(value), _ -> value
    None, True -> world.terminal.secret(prompt) |> result.unwrap("")
    None, False -> ""
  }
  case value {
    "" -> []
    _ -> [#(field, value)]
  }
}

fn address(world: World, wizard: Wizard) -> String {
  case wizard.chat_url, wizard.interactive {
    Some(url), _ -> url
    None, True ->
      world.terminal.ask("Address of Mattermost: ")
      |> result.map(string.trim)
      |> result.unwrap("")
    None, False -> ""
  }
}

fn fields(
  world: World,
  wizard: Wizard,
  kind: ChatKind,
) -> List(#(String, String)) {
  case kind {
    command.NoChat -> [#("kind", "none")]
    command.Mattermost ->
      list.append(
        [#("kind", "mattermost"), #("url", address(world, wizard))],
        token(
          world,
          wizard,
          "token",
          "KUMONREN_MATTERMOST_TOKEN",
          "Token of the bot (hidden): ",
        ),
      )
    command.Slack ->
      list.flatten([
        [#("kind", "slack")],
        token(
          world,
          wizard,
          "app_token",
          "KUMONREN_SLACK_APP_TOKEN",
          "App token (hidden): ",
        ),
        token(
          world,
          wizard,
          "bot_token",
          "KUMONREN_SLACK_BOT_TOKEN",
          "Bot token (hidden): ",
        ),
      ])
    command.Telegram -> [
      #("kind", "telegram"),
      ..token(
        world,
        wizard,
        "token",
        "KUMONREN_TELEGRAM_TOKEN",
        "Token of the bot (hidden): ",
      )
    ]
  }
}

fn connect(
  world: World,
  wizard: Wizard,
  kind: ChatKind,
) -> Result(exit.Code, hub.Failure) {
  use said <- result.try(calls.save_chat(world.hub, fields(world, wizard, kind)))
  case said {
    calls.Done(revision) -> {
      use Nil <- result.map(calls.wait(world.hub, revision, world.pause))
      world.terminal.say("The chat settings are stored.")
      exit.Success
    }
    calls.Wrong(setting) -> {
      world.terminal.say("The chat was not changed. Check " <> setting <> ".")
      Ok(exit.Refused)
    }
    calls.NoAnswer(category, _) -> {
      world.terminal.say("The chat was not changed: " <> category)
      Ok(exit.Refused)
    }
  }
}
