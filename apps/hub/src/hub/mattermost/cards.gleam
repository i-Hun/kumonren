//// The cards of a waiting turn in the chat of its person.

import approvals
import gleam/bool
import gleam/option.{None, Some}
import gleam/result
import hub/approval_api
import hub/context.{type Context, type Mattermost}
import hub/mattermost/confirm
import hub/mattermost/log
import hub/mattermost/outbox
import hub/mattermost/question
import hub/mattermost/recipient
import mattermost.{type Message}
import questions

/// One post for each question of the turn: to allow a call, or to choose.
pub fn post(
  context: Context,
  bot: Mattermost,
  message: Message,
  turn_id: String,
  still_mine: fn() -> Bool,
) -> Result(Nil, log.Postponed) {
  use found <- result.try(
    approval_api.card(context, turn_id) |> log.failed("a card"),
  )
  case found {
    Some(card) -> {
      let approvals.Question(request_id:, action_digest:, ..) = card.question
      use person <- show(
        context,
        bot,
        message,
        request_id,
        action_digest,
        still_mine,
      )
      let surface = bot.api.surface
      #(
        confirm.text(surface, card, person.language),
        confirm.buttons(surface, card, person),
      )
    }
    None -> {
      use asked <- result.try(
        questions.open(context.database, turn_id) |> log.failed("a question"),
      )
      case asked {
        Some(asked) -> {
          use person <- show(context, bot, message, asked.id, "", still_mine)
          #(question.text(bot.api.surface, asked, person.language), [])
        }
        None -> Ok(Nil)
      }
    }
  }
}

/// Posts a card that is not the one that the person got last.
fn show(
  context: Context,
  bot: Mattermost,
  message: Message,
  id: String,
  digest: String,
  still_mine: fn() -> Bool,
  render: fn(recipient.Recipient) -> #(String, List(mattermost.Attachment)),
) -> Result(Nil, log.Postponed) {
  let shown = option.map(message.card, fn(card) { card.approval_id })
  use <- bool.guard(shown == Some(id), Ok(Nil))
  let person = recipient.of(context.database, message.person_id)
  let #(text, buttons) = render(person)
  outbox.card(bot, message, id, digest, text, buttons, still_mine)
}
