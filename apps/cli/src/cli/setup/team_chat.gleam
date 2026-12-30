//// Optional team chat settings; no network is needed to collect them.

import cli/command.{type Wizard}
import cli/setup/team_input.{type Inputs, type Problem, Invalid}
import cli/setup/team_settings.{type Settings}
import gleam/option.{type Option, None, Some}
import gleam/result

pub fn settings(
  input: Inputs,
  wizard: Wizard,
) -> Result(#(Settings, Option(String)), Problem) {
  let read = fn(name, prompt) { team_input.secret(input, name, prompt, "") }
  let kind = case wizard.chat {
    Some(command.NoChat) -> "none"
    Some(command.Mattermost) -> "mattermost"
    Some(command.Slack) -> "slack"
    Some(command.Telegram) -> "telegram"
    None ->
      team_input.text(
        input,
        "KUMONREN_TEAM_CHAT",
        "Optional chat (mattermost, slack, telegram or none) [none]",
        "none",
      )
  }
  case kind {
    "none" -> Ok(#([], Some("chat")))
    "mattermost" -> {
      let name = "KUMONREN_MATTERMOST_URL"
      let url =
        option.lazy_unwrap(wizard.chat_url, fn() {
          team_input.text(input, name, "Mattermost HTTPS address", "")
        })
      use _ <- result.try(team_input.address(url, name, True))
      use token <- result.map(read(
        "KUMONREN_MATTERMOST_TOKEN",
        "Mattermost bot token",
      ))
      #([#(name, url), #("KUMONREN_MATTERMOST_TOKEN", token)], None)
    }
    "slack" -> {
      use app <- result.try(read("KUMONREN_SLACK_APP_TOKEN", "Slack app token"))
      use bot <- result.map(read("KUMONREN_SLACK_BOT_TOKEN", "Slack bot token"))
      #(
        [#("KUMONREN_SLACK_APP_TOKEN", app), #("KUMONREN_SLACK_BOT_TOKEN", bot)],
        None,
      )
    }
    "telegram" -> {
      use token <- result.map(read(
        "KUMONREN_TELEGRAM_TOKEN",
        "Telegram bot token",
      ))
      #([#("KUMONREN_TELEGRAM_TOKEN", token)], None)
    }
    _ -> Error(Invalid("KUMONREN_TEAM_CHAT"))
  }
}
