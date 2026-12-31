//// What goes out to the chat for a message of a person.

import gleam/bool
import gleam/list
import gleam/result
import hub/context.{type Mattermost}
import hub/mattermost/log
import mattermost.{type Message}

/// A long result goes as several messages. A later pass goes on with the first
/// one that did not go, so the person gets none of them twice.
pub fn result_text(
  bot: Mattermost,
  message: Message,
  text: String,
) -> Result(Nil, log.Postponed) {
  result_text_while(bot, message, text, fn() { Ok(True) })
  |> result.replace(Nil)
}

/// `result_text` that asks `allowed` before each message. `False`: it said no,
/// and the rest was not sent.
pub fn result_text_while(
  bot: Mattermost,
  message: Message,
  text: String,
  allowed: fn() -> Result(Bool, log.Postponed),
) -> Result(Bool, log.Postponed) {
  use gone <- result.try(
    mattermost.sent_parts(bot.store, message.post_id)
    |> log.failed("the parts of a result"),
  )
  let parts = mattermost.messages(bot.api.surface, text)
  let count = list.length(parts)
  parts
  |> list.index_map(fn(part, index) { #(index + 1, part) })
  |> list.drop(gone)
  |> list.try_fold(True, fn(going, next) {
    use may <- result.try(case going {
      True -> allowed()
      False -> Ok(False)
    })
    use <- bool.guard(!may, Ok(False))
    use Nil <- result.try(send(bot, message, next.1, []))
    case next.0 < count {
      False -> Ok(True)
      True ->
        mattermost.part_sent(bot.store, message.post_id, next.0)
        |> log.failed("the parts of a result")
        |> result.replace(True)
    }
  })
}

pub fn send(
  bot: Mattermost,
  message: Message,
  text: String,
  buttons: List(mattermost.Attachment),
) -> Result(Nil, log.Postponed) {
  case bot.api.send(message.channel_id, text, buttons) {
    // It goes out when the account writes, so there is nothing to log.
    Error(failure) if failure == mattermost.outside_window -> Error(log.Waiting)
    sent ->
      sent
      |> result.map_error(mattermost.api_failure_to_string)
      |> log.failed("a result")
  }
}
