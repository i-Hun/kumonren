//// Results and cards of the messages that came from Mattermost. They go only to
//// the direct channel of the message, and only while its account belongs to
//// the person who sent it. What was not posted is posted at a later pass.

import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/answer
import hub/approval_api
import hub/context.{type Context, type Mattermost}
import hub/mattermost/attachments
import hub/mattermost/confirm
import hub/mattermost/log
import mattermost.{type Message}
import sessions

pub fn deliver(context: Context, bot: Mattermost) -> Nil {
  case mattermost.pending(bot.store) |> log.failed("the pending results") {
    Error(Nil) -> Nil
    Ok(messages) ->
      list.each(messages, fn(message) {
        let _ = one(context, bot, message)
        Nil
      })
  }
}

fn one(
  context: Context,
  bot: Mattermost,
  message: Message,
) -> Result(Nil, Nil) {
  use allowed <- result.try(still_theirs(context, bot, message))
  case allowed {
    False -> done(bot, message)
    True -> {
      use entries <- result.try(
        sessions.read_session(context.turns, session_id: message.session_id)
        |> log.failed("a session"),
      )
      case
        list.find(entries, fn(entry) { entry.sequence == message.sequence })
      {
        Ok(sessions.Entry(turn: Some(turn), ..)) ->
          turn_state(context, bot, message, turn)
        // It became a correction of a running turn.
        Ok(sessions.Entry(turn: None, correction_read: Some(True), ..)) ->
          done(bot, message)
        Ok(sessions.Entry(turn: None, correction_read: Some(False), ..))
        | Ok(sessions.Entry(turn: None, correction_read: None, ..)) -> Ok(Nil)
        Error(Nil) -> log.failed(Error("missing"), "a message of a session")
      }
    }
  }
}

fn still_theirs(
  context: Context,
  bot: Mattermost,
  message: Message,
) -> Result(Bool, Nil) {
  use person <- result.try(
    mattermost.person_of(bot.store, message.user_id)
    |> log.failed("the link of an account"),
  )
  case person == Some(message.person_id) {
    False -> Ok(False)
    True -> {
      use active <- result.try(
        context.is_active(message.person_id)
        |> log.failed("whether a person is active"),
      )
      use owner <- result.map(
        access.owner(context, message.session_id)
        |> log.failed("the owner of a session"),
      )
      active && owner == message.person_id
    }
  }
}

fn turn_state(
  context: Context,
  bot: Mattermost,
  message: Message,
  turn: sessions.Turn,
) -> Result(Nil, Nil) {
  let finish = finish(context, bot, message, turn.turn_id, _)
  case turn.state {
    sessions.Done(answer:, private_draft:) ->
      finish(answered(answer, private_draft))
    sessions.Stopped -> finish("stopped")
    sessions.Failed(code:) -> finish("failed: " <> code)
    sessions.Waiting -> card(context, bot, message, turn.turn_id)
    sessions.Running | sessions.Stopping -> Ok(Nil)
  }
}

/// Model text goes into code blocks, as the web shows it as plain text: an
/// image or a link in it must not make anybody's client call an address.
fn answered(answer: String, private_draft: String) -> String {
  let text = answer.personal(answer) |> result.unwrap(answer)
  let draft = case private_draft {
    "" -> ""
    _ -> "\nPrivate draft:\n" <> mattermost.code_block(private_draft)
  }
  mattermost.code_block(text) <> draft
}

fn finish(
  context: Context,
  bot: Mattermost,
  message: Message,
  turn_id: String,
  text: String,
) -> Result(Nil, Nil) {
  use _ <- result.try(send(bot, message, mattermost.limit(text)))
  use _ <- result.map(done(bot, message))
  attachments.send(context, bot, message, turn_id, fn() {
    still_theirs(context, bot, message) == Ok(True)
  })
}

fn done(bot: Mattermost, message: Message) -> Result(Nil, Nil) {
  mattermost.done(bot.store, message.post_id) |> log.failed("a result")
}

fn send(bot: Mattermost, message: Message, text: String) -> Result(Nil, Nil) {
  bot.api.send(message.channel_id, text, []) |> log.failed("a result")
}

/// One post for each question of the turn.
fn card(
  context: Context,
  bot: Mattermost,
  message: Message,
  turn_id: String,
) -> Result(Nil, Nil) {
  use found <- result.try(
    approval_api.card(context, turn_id) |> log.failed("a card"),
  )
  let shown = option.map(message.card, fn(card) { card.approval_id })
  let asked = option.map(found, fn(card) { card.question.request_id })
  case found {
    Some(card) if shown != asked -> {
      let question = card.question
      use _ <- result.try(send(bot, message, card_text(card)))
      mattermost.card_sent(
        bot.store,
        message.post_id,
        question.request_id,
        question.action_digest,
      )
      |> log.failed("a card")
    }
    _ -> Ok(Nil)
  }
}

fn card_text(card: approval_api.Card) -> String {
  let question = card.question
  let code = string.slice(question.request_id, 0, confirm.code_length)
  let warning = case card.earlier_unknown {
    True ->
      "**The outcome of an earlier call of this tool is unknown: it may have been sent.**\n"
    False -> ""
  }
  let text =
    "Allow "
    <> question.tool
    <> "?\n"
    <> mattermost.code_block(question.arguments)
    <> "\nAnswer before "
    <> question.expires_at
    <> "\n"
    <> warning
    <> "Reply `approve "
    <> code
    <> "` or `deny "
    <> code
    <> "`"
  // Nobody may approve what they cannot see whole.
  case mattermost.limit(text) == text {
    True -> text
    False ->
      "A confirmation is waiting that is too long to show here. Answer it on the web, in the conversation `mattermost`."
  }
}
