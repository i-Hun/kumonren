//// How the bot names itself and shows text on the chat that it talks to.

import gleam/string

/// The chat of the installation.
pub type Surface {
  Mattermost
  Slack
  Telegram
  Discord
  Teams
  WhatsApp
}

pub fn name(surface: Surface) -> String {
  case surface {
    Mattermost -> "Mattermost"
    Slack -> "Slack"
    Telegram -> "Telegram"
    Discord -> "Discord"
    Teams -> "Microsoft Teams"
    WhatsApp -> "WhatsApp"
  }
}

/// The conversation of a person that the posts open, and the word that records
/// of the bot begin with.
pub fn conversation(surface: Surface) -> String {
  case surface {
    Mattermost -> "mattermost"
    Slack -> "slack"
    Telegram -> "telegram"
    Discord -> "discord"
    Teams -> "teams"
    WhatsApp -> "whatsapp"
  }
}

/// A warning in bold.
pub fn strong(surface: Surface, text: String) -> String {
  case surface {
    Mattermost | Telegram | Discord | Teams -> "**" <> text <> "**"
    Slack | WhatsApp -> "*" <> text <> "*"
  }
}

/// A block that shows the text as it is: nothing in it is a link, an image or a
/// mention.
pub fn code_block(surface: Surface, text: String) -> String {
  case surface {
    // The fence is longer than any run of backticks inside.
    Mattermost -> fenced(text, string.repeat("`", longer_than(text, "```")))
    // Slack, Discord and Teams end a block at any three backticks, so none may stand
    // together. The blocks of Telegram are read back from the fences likewise.
    Slack | Telegram | Discord | Teams | WhatsApp ->
      case string.contains(text, "```") {
        True -> fenced(string.replace(text, "`", "`\u{200B}"), "```")
        False -> fenced(text, "```")
      }
  }
}

fn fenced(text: String, fence: String) -> String {
  fence <> "\n" <> text <> "\n" <> fence
}

fn longer_than(text: String, run: String) -> Int {
  case string.contains(text, run) {
    True -> longer_than(text, run <> "`")
    False -> string.length(run)
  }
}
