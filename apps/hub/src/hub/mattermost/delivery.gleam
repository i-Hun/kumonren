//// Results and cards of the messages that came from Mattermost, and of the runs
//// of triggers that report to the chat. They go only to the original
//// chat, while its account still belongs to the sender and a shared thread
//// is still open. What was not posted is posted at a later pass; into a shared
//// thread, only what surely was not posted.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/access
import hub/answer
import hub/answer_note
import hub/context.{type Context, type Mattermost}
import hub/mattermost/attachments
import hub/mattermost/cards
import hub/mattermost/joined
import hub/mattermost/log
import hub/mattermost/note_card
import hub/mattermost/notes
import hub/mattermost/outbox
import hub/mattermost/recipient
import hub/mattermost/thread_delivery
import hub/mattermost/voice
import hub/run_delivery
import hub/shared_thread
import mattermost.{type Message}
import mattermost_rooms as rooms
import people.{type Language}
import rights
import session_message
import sessions
import triggers

/// One pass over everything that waits. A message that fails holds up no other.
/// It ends when the pass is no longer `still_mine`.
pub fn deliver(
  context: Context,
  bot: Mattermost,
  still_mine: fn() -> Bool,
) -> Nil {
  case mattermost.pending(bot.store) |> log.failed("the pending results") {
    Error(_) -> Nil
    Ok(messages) ->
      list.each(messages, fn(message) {
        use <- bool.guard(!still_mine(), Nil)
        let _ = one(context, bot, message, still_mine)
        Nil
      })
  }
}

fn one(
  context: Context,
  bot: Mattermost,
  message: Message,
  still_mine: fn() -> Bool,
) -> Result(Nil, log.Postponed) {
  use run <- result.try(run_delivery.of(context, message.post_id))
  case run {
    Some(run_delivery.Run(destination: Some(destination), ..) as found) ->
      thread_delivery.deliver(
        context,
        bot,
        message,
        found,
        destination,
        still_mine,
      )
    Some(run_delivery.Run(destination: None, ..)) | None ->
      personal(context, bot, message, run, still_mine)
  }
}

/// To the chat of the person who asked.
fn personal(
  context: Context,
  bot: Mattermost,
  message: Message,
  run: Option(run_delivery.Run),
  still_mine: fn() -> Bool,
) -> Result(Nil, log.Postponed) {
  use allowed <- result.try(still_theirs(context, bot, message, run))
  case allowed {
    False -> dropped(context, bot, message, run, "chat_not_linked")
    True -> {
      let state = fn(run, turn, text) {
        let spoken = voice.was_spoken(text)
        let sent =
          turn_state(context, bot, message, run, turn, spoken, still_mine)
        use postponed <- result.try_recover(sent)
        not_sent(context, bot, message, run, postponed)
      }
      use entry <- result.try(
        session_message.read(
          context.database,
          session_id: message.session_id,
          sequence: message.sequence,
        )
        |> log.failed("a message of a session"),
      )
      case entry {
        // The person took the message back before its answer was sent.
        Some(sessions.Entry(undone: True, ..)) ->
          dropped(context, bot, message, run, "taken_back")
        Some(sessions.Entry(turn: Some(turn), text:, ..)) -> {
          use run <- result.try(joined.heard(context, message, run))
          state(run, turn, text)
        }
        Some(sessions.Entry(correction: Some(sessions.Read), text:, ..)) -> {
          use turn <- result.try(joined.turn(context, bot, message, run))
          case turn {
            Some(turn) -> state(run, turn, text)
            None -> dropped(context, bot, message, run, "joined_a_working_turn")
          }
        }
        Some(sessions.Entry(correction: Some(sessions.Cancelled), ..)) ->
          dropped(context, bot, message, run, "message_cancelled")
        Some(sessions.Entry(correction: Some(sessions.Unread), ..))
        | Some(sessions.Entry(correction: None, ..)) -> Ok(Nil)
        None -> log.missing("a message of a session")
      }
    }
  }
}

/// Nothing of this message goes to the chat.
fn dropped(
  context: Context,
  bot: Mattermost,
  message: Message,
  run: Option(run_delivery.Run),
  why: String,
) -> Result(Nil, log.Postponed) {
  use Nil <- result.try(case run {
    Some(run) -> run_delivery.record(context, run, triggers.Failed(why))
    None -> Ok(Nil)
  })
  done(bot, message)
}

/// The account is still of the person, and a run of a team still has them in it.
fn still_theirs(
  context: Context,
  bot: Mattermost,
  message: Message,
  run: Option(run_delivery.Run),
) -> Result(Bool, log.Postponed) {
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
      use owner <- result.try(
        access.owner(context, message.session_id)
        |> log.failed("the owner of a session"),
      )
      use member <- result.try(in_team(context, message.person_id, run))
      use shared <- result.map(
        shared_thread.may_hear(context, message.session_id)
        |> log.failed("the thread of a conversation"),
      )
      active && owner == message.person_id && member && shared
    }
  }
}

fn in_team(
  context: Context,
  person_id: String,
  run: Option(run_delivery.Run),
) -> Result(Bool, log.Postponed) {
  case run {
    Some(run_delivery.Run(team: Some(team), ..)) ->
      case context.conversations.may_use(person_id, "team/" <> team) {
        Ok(_) -> Ok(True)
        Error(rights.TryAgain) ->
          log.failed(Error(rights.TryAgain), "the team of a run")
        Error(rights.NotFound)
        | Error(rights.Denied)
        | Error(rights.Invalid(..))
        | Error(rights.TeamExists)
        | Error(rights.RoleChanged)
        | Error(rights.LastAdministrator)
        | Error(rights.AdministratorExists)
        | Error(rights.Failed(..)) -> Ok(False)
      }
    Some(run_delivery.Run(team: None, ..)) | None -> Ok(True)
  }
}

fn turn_state(
  context: Context,
  bot: Mattermost,
  message: Message,
  run: Option(run_delivery.Run),
  turn: sessions.Turn,
  spoken: Bool,
  still_mine: fn() -> Bool,
) -> Result(Nil, log.Postponed) {
  // A run was not asked for just now, so its result says whose it is. The name
  // is text of the person or of the model, so it goes into a block too.
  let title = case run {
    Some(run) -> mattermost.code_block(bot.api.surface, run.name) <> "\n"
    None -> ""
  }
  let finish = fn(language, parts) {
    finish(context, bot, message, run, turn, language, parts, still_mine)
  }
  let notice = fn(language, text) {
    let parts =
      recipient.limit(language, title <> text)
      |> mattermost.messages(bot.api.surface, _)
    finish(language, parts)
  }
  case turn.state {
    sessions.Done(answer:, private_draft:) -> {
      let silent = case run {
        Some(run) -> is_silent(run, answer, private_draft)
        None -> False
      }
      case run, silent {
        Some(run), True -> {
          use Nil <- result.try(run_delivery.record(
            context,
            run,
            triggers.Silent,
          ))
          done(bot, message)
        }
        _, _ -> {
          let language =
            recipient.of(context.database, message.person_id).language
          use answer <- result.try(notes.present(
            context.database,
            turn.turn_id,
            language,
            answer,
          ))
          let said = answer.personal(answer) |> result.unwrap(answer)
          let draft = case private_draft {
            "" -> ""
            _ ->
              recipient.say(
                language,
                "\nPrivate draft:\n",
                "\nЛичный черновик:\n",
              )
              <> mattermost.code_block(bot.api.surface, private_draft)
          }
          let parts =
            outbox.answer_parts(
              bot.api.surface,
              language,
              prefix: title,
              answer: said,
              suffix: draft,
            )
          use Nil <- result.map(finish(language, parts))
          use <- bool.guard(!spoken, Nil)
          voice.answer(
            context,
            bot,
            message,
            turn.turn_id,
            language,
            said,
            fn() { still_theirs(context, bot, message, run) == Ok(True) },
          )
        }
      }
    }
    sessions.Stopped -> {
      let language = recipient.of(context.database, message.person_id).language
      notice(language, recipient.say(language, "stopped", "Остановлено."))
    }
    sessions.Failed(code:) -> {
      let language = recipient.of(context.database, message.person_id).language
      use mark <- result.try(
        rooms.mark_of(context.database, message.session_id)
        |> log.failed("the thread of a conversation"),
      )
      let text = case mark {
        Some(_) -> recipient.cannot_answer_here(language)
        None -> recipient.say(language, "failed: ", "Ошибка: ") <> code
      }
      notice(language, text)
    }
    sessions.Waiting ->
      cards.post(context, bot, message, turn.turn_id, still_mine)
    sessions.Running | sessions.Stopping -> Ok(Nil)
  }
}

fn is_silent(
  run: run_delivery.Run,
  answer: String,
  private_draft: String,
) -> Bool {
  // The stored answer may carry the hub's model line and notes; silence is the
  // agent's own answer, not those lines.
  let answer = answer_note.original(answer)
  let text = answer.personal(answer) |> result.unwrap(answer)
  private_draft == "" && run_delivery.is_nothing(run, text)
}

fn finish(
  context: Context,
  bot: Mattermost,
  message: Message,
  run: Option(run_delivery.Run),
  turn: sessions.Turn,
  language: Language,
  parts: List(String),
  still_mine: fn() -> Bool,
) -> Result(Nil, log.Postponed) {
  use Nil <- result.try(outbox.send_parts(bot, message, parts, still_mine))
  use Nil <- result.try(note_card.show(
    context,
    bot,
    message,
    turn,
    language,
    still_mine,
  ))
  // Before the post is done: after a restart the files come again, not never.
  use Nil <- result.try(
    attachments.send(context, bot, message, turn.turn_id, language, fn() {
      still_mine() && still_theirs(context, bot, message, run) == Ok(True)
    }),
  )
  use <- bool.guard(!still_mine(), Error(log.Elsewhere))
  // The chat already took it. Do not send it again if recording fails.
  let _ = case run {
    Some(run) -> run_delivery.record(context, run, triggers.Delivered)
    None -> Ok(Nil)
  }
  done(bot, message)
}

/// A later pass sends it again, unless it is given up. Then it is only on the web:
/// a card alone, as the answer of its turn still comes here, or the answer, and
/// the person sees on a run that its result is not in the chat.
fn not_sent(
  context: Context,
  bot: Mattermost,
  message: Message,
  run: Option(run_delivery.Run),
  postponed: log.Postponed,
) -> Result(Nil, log.Postponed) {
  let waits_for_you = fn() {
    case run {
      Some(run) ->
        run_delivery.record(context, run, triggers.Pending("waits_for_you"))
      None -> Ok(Nil)
    }
  }
  use over <- result.try(run_delivery.given_up(
    context,
    bot,
    message,
    run,
    postponed,
  ))
  case postponed {
    log.NotTaken(card: Some(card), ..) if over -> {
      use Nil <- result.try(waits_for_you())
      // As if it was shown, so it is not sent again.
      mattermost.card_sent(
        bot.store,
        message.post_id,
        card.approval_id,
        card.action_digest,
      )
      |> log.failed("a card")
    }
    log.NotTaken(card: None, ..) if over ->
      dropped(context, bot, message, run, "not_sent")
    // It is sent when the person writes, however long that takes.
    log.Waiting -> {
      use Nil <- result.try(waits_for_you())
      Error(postponed)
    }
    log.NotTaken(..) | log.Elsewhere | log.NoAnswer | log.StepFailed(..) ->
      Error(postponed)
  }
}

fn done(bot: Mattermost, message: Message) -> Result(Nil, log.Postponed) {
  mattermost.done(bot.store, message.post_id) |> log.failed("a result")
}
