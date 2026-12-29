//// The messages that the chat of the installation takes for a text of the bot.
//// Each of them goes out with one call of `send`, which cuts it no further.

import mattermost/discord/text as discord_text
import mattermost/slack/text as slack_text
import mattermost/surface.{type Surface}
import mattermost/telegram/text as telegram_text
import mattermost/whatsapp/send as whatsapp_send

pub fn messages(surface: Surface, text: String) -> List(String) {
  case surface {
    surface.Mattermost | surface.Teams -> [text]
    surface.Slack -> slack_text.parts(text)
    surface.Telegram -> telegram_text.pieces(text)
    surface.Discord -> discord_text.messages(text)
    surface.WhatsApp -> whatsapp_send.messages(text)
  }
}
