//// What goes out to the chat for a message of a person.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context.{type Mattermost}
import hub/mattermost/log
import hub/mattermost/recipient
import mattermost.{type Message}
import mattermost_notice
import people.{type Language}

/// Titles and drafts are already separate blocks. Slack escapes its control
/// characters, leaves automatic mentions off, and disables both kinds of unfurl.
pub fn answer_parts(
  surface: mattermost.Surface,
  language: Language,
  prefix prefix: String,
  answer answer: String,
  suffix suffix: String,
) -> List(String) {
  let fenced = prefix <> mattermost.code_block(surface, answer) <> suffix
  let limited = recipient.limit(language, fenced)
  let parts = mattermost.messages(surface, limited)
  // Keep the exact legacy parts: some may already be in the delivery journal.
  case parts {
    [_] if surface == mattermost.on_slack && limited == fenced ->
      case string.trim(answer) == "" || string.contains(answer, "`") {
        True -> parts
        False -> [prefix <> answer <> suffix]
      }
    _ -> parts
  }
}

/// A long result goes as several messages. A later pass goes on with the first
/// one that did not go. Into a shared thread none of them goes twice.
pub fn send_parts(
  bot: Mattermost,
  message: Message,
  parts: List(String),
  still_mine: fn() -> Bool,
) -> Result(Nil, log.Postponed) {
  send_parts_while(bot, message, parts, still_mine, fn() { Ok(True) })
  |> result.replace(Nil)
}

/// `send_parts` that asks `allowed` before each message. `False`: it said no,
/// and the rest was not sent.
pub fn send_parts_while(
  bot: Mattermost,
  message: Message,
  parts: List(String),
  still_mine: fn() -> Bool,
  allowed: fn() -> Result(Bool, log.Postponed),
) -> Result(Bool, log.Postponed) {
  use gone <- result.try(
    mattermost.sent_parts(bot.store, message.post_id)
    |> log.failed("the parts of a result"),
  )
  parts
  |> list.index_map(fn(part, index) { #(index + 1, part) })
  |> list.drop(gone)
  |> list.try_fold(True, fn(going, next) {
    use may <- result.try(case going {
      True -> allowed()
      False -> Ok(False)
    })
    use <- bool.guard(!may, Ok(False))
    use Nil <- result.try(
      send(
        bot,
        message,
        next.1,
        [],
        None,
        still_mine,
        fn() {
          mattermost_notice.sending_part(bot.store, message.post_id, next.0)
          |> log.failed("the parts of a result")
        },
        fn() {
          mattermost_notice.part_refused(bot.store, message.post_id, next.0)
          |> log.failed("the parts of a result")
        },
      ),
    )
    mattermost.part_sent(bot.store, message.post_id, next.0)
    |> log.failed("the parts of a result")
    |> result.replace(True)
  })
}

/// Posts the card of the question `id`, and records it as the one that the
/// person got last.
pub fn card(
  bot: Mattermost,
  message: Message,
  id: String,
  digest: String,
  text: String,
  buttons: List(mattermost.Attachment),
  still_mine: fn() -> Bool,
) -> Result(Nil, log.Postponed) {
  let shown = case message.card {
    Some(card) -> card.approval_id
    None -> ""
  }
  use Nil <- result.try(
    send(
      bot,
      message,
      text,
      buttons,
      Some(mattermost_notice.card(id, digest)),
      still_mine,
      fn() {
        mattermost_notice.sending_card(
          bot.store,
          message.post_id,
          shown,
          id,
          digest,
        )
        |> log.failed("a card")
      },
      fn() {
        mattermost_notice.card_refused(bot.store, message.post_id, id)
        |> log.failed("a card")
      },
    ),
  )
  mattermost.card_sent(bot.store, message.post_id, id, digest)
  |> log.failed("a card")
}

/// Sends one message. A direct chat gets it again after any failure. A shared
/// thread gets it at most once: the lease of the pass is renewed and `intend`
/// is kept before the send, and either stops it when another hub has the
/// message; `withdraw` drops the intent when the chat surely did not take the
/// message, and without that certainty the message counts as sent.
fn send(
  bot: Mattermost,
  message: Message,
  text: String,
  buttons: List(mattermost.Attachment),
  card: Option(mattermost.Card),
  still_mine: fn() -> Bool,
  intend: fn() -> Result(Bool, log.Postponed),
  withdraw: fn() -> Result(Nil, log.Postponed),
) -> Result(Nil, log.Postponed) {
  let shared = in_shared_thread(bot.api.surface, message.channel_id)
  use won <- result.try(case shared {
    True -> {
      use <- bool.guard(!still_mine(), Ok(False))
      intend()
    }
    False -> Ok(True)
  })
  use <- bool.guard(!won, Error(log.Elsewhere))
  case bot.api.send(message.channel_id, text, buttons) {
    Ok(Nil) -> Ok(Nil)
    Error(failure) -> {
      let next = mattermost_notice.next(bot.api.surface, failure, once: shared)
      use Nil <- result.try(
        case shared && next != mattermost_notice.CountsAsSent {
          True -> withdraw()
          False -> Ok(Nil)
        },
      )
      // It goes out when the account writes, so there is nothing to log.
      use <- bool.guard(
        failure == mattermost.outside_window,
        Error(log.Waiting),
      )
      let _ =
        Error(mattermost.api_failure_to_string(failure))
        |> log.failed("a result")
      case next {
        mattermost_notice.CountsAsSent -> Ok(Nil)
        mattermost_notice.Later -> Error(log.NotTaken(card:, for_good: False))
        mattermost_notice.Never -> Error(log.NotTaken(card:, for_good: True))
      }
    }
  }
}

/// The address of a thread is `<room>:<root>...`. A direct message of Slack,
/// `D...`, has threads too.
fn in_shared_thread(surface: mattermost.Surface, address: String) -> Bool {
  case string.split_once(address, ":") {
    Error(Nil) -> False
    Ok(#(room, _)) ->
      surface != mattermost.on_slack || !string.starts_with(room, "D")
  }
}
