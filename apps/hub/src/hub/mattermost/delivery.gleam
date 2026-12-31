//// Results and cards of the messages that came from Mattermost, and of the runs
//// of triggers that report to the chat. They go only to the original
//// chat, while its account still belongs to the sender and a shared thread
//// is still open. What was not posted is posted at a later pass.

import approvals
import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/access
import hub/answer
import hub/answer_note
import hub/approval_api
import hub/context.{type Context, type Mattermost}
import hub/mattermost/attachments
import hub/mattermost/confirm
import hub/mattermost/joined
import hub/mattermost/log
import hub/mattermost/notes
import hub/mattermost/outbox
import hub/mattermost/question
import hub/mattermost/recipient
import hub/mattermost/voice
import hub/run_delivery
import hub/shared_thread
import mattermost.{type Message}
import mattermost_rooms as rooms
import people.{type Language}
import questions
import rights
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
        let _ = one(context, bot, message)
        Nil
      })
  }
}

fn one(
  context: Context,
  bot: Mattermost,
  message: Message,
) -> Result(Nil, log.Postponed) {
  use run <- result.try(run_delivery.of(context, message.post_id))
  use allowed <- result.try(still_theirs(context, bot, message, run))
  case allowed {
    False -> dropped(context, bot, message, run, "chat_not_linked")
    True -> {
      use entries <- result.try(
        sessions.read_session(context.turns, session_id: message.session_id)
        |> log.failed("a session"),
      )
      case
        list.find(entries, fn(entry) { entry.sequence == message.sequence })
      {
        // The person took the message back before its answer was sent.
        Ok(sessions.Entry(undone: True, ..)) ->
          dropped(context, bot, message, run, "taken_back")
        Ok(sessions.Entry(turn: Some(turn), text:, ..)) -> {
          use run <- result.try(joined.heard(context, message, run))
          turn_state(context, bot, message, run, turn, voice.was_spoken(text))
        }
        Ok(sessions.Entry(
          turn: None,
          correction: Some(sessions.Read),
          text:,
          ..,
        )) -> {
          let turn = joined.turn(context, bot, message, run, entries)
          use turn <- result.try(turn)
          case turn {
            Some(turn) ->
              turn_state(
                context,
                bot,
                message,
                run,
                turn,
                voice.was_spoken(text),
              )
            None -> dropped(context, bot, message, run, "joined_a_working_turn")
          }
        }
        Ok(sessions.Entry(turn: None, correction: Some(sessions.Cancelled), ..)) ->
          dropped(context, bot, message, run, "message_cancelled")
        Ok(sessions.Entry(turn: None, correction: Some(sessions.Unread), ..))
        | Ok(sessions.Entry(turn: None, correction: None, ..)) -> Ok(Nil)
        Error(Nil) -> log.missing("a message of a session")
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
) -> Result(Nil, log.Postponed) {
  // A run was not asked for just now, so its result says whose it is. The name
  // is text of the person or of the model, so it goes into a block too.
  let title = case run {
    Some(run) -> mattermost.code_block(bot.api.surface, run.name) <> "\n"
    None -> ""
  }
  let finish = fn(language, text) {
    finish(context, bot, message, run, turn.turn_id, language, title <> text)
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
          let text = answered(bot.api.surface, language, said, private_draft)
          use Nil <- result.map(finish(language, text))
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
      finish(language, recipient.say(language, "stopped", "Остановлено."))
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
      finish(language, text)
    }
    sessions.Waiting -> card(context, bot, message, turn.turn_id)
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

/// Model text goes into code blocks, as the web shows it as plain text: an
/// image or a link in it must not make anybody's client call an address.
fn answered(
  surface: mattermost.Surface,
  language: Language,
  text: String,
  private_draft: String,
) -> String {
  let draft = case private_draft {
    "" -> ""
    _ ->
      recipient.say(language, "\nPrivate draft:\n", "\nЛичный черновик:\n")
      <> mattermost.code_block(surface, private_draft)
  }
  mattermost.code_block(surface, text) <> draft
}

fn finish(
  context: Context,
  bot: Mattermost,
  message: Message,
  run: Option(run_delivery.Run),
  turn_id: String,
  language: Language,
  text: String,
) -> Result(Nil, log.Postponed) {
  case outbox.result_text(bot, message, recipient.limit(language, text)) {
    Ok(Nil) -> {
      // The chat already took it. Do not send it again if recording fails.
      let _ = case run {
        Some(run) -> run_delivery.record(context, run, triggers.Delivered)
        None -> Ok(Nil)
      }
      use _ <- result.map(done(bot, message))
      attachments.send(context, bot, message, turn_id, language, fn() {
        still_theirs(context, bot, message, run) == Ok(True)
      })
    }
    Error(postponed) ->
      case run {
        Some(run) -> not_sent(context, bot, message, run, postponed)
        None -> Error(postponed)
      }
  }
}

/// The person sees on the run that its result is not there.
fn not_sent(
  context: Context,
  bot: Mattermost,
  message: Message,
  run: run_delivery.Run,
  postponed: log.Postponed,
) -> Result(Nil, log.Postponed) {
  case postponed {
    // It is sent when the person writes, however long that takes.
    log.Waiting -> {
      use Nil <- result.try(run_delivery.record(
        context,
        run,
        triggers.Pending("waits_for_you"),
      ))
      Error(postponed)
    }
    log.StepFailed(..) | log.NoAnswer ->
      case run_delivery.not_sent(context, run) {
        True -> dropped(context, bot, message, Some(run), "not_sent")
        False -> Error(postponed)
      }
  }
}

fn done(bot: Mattermost, message: Message) -> Result(Nil, log.Postponed) {
  mattermost.done(bot.store, message.post_id) |> log.failed("a result")
}

/// One post for each question of the turn: to allow a call, or to choose.
fn card(
  context: Context,
  bot: Mattermost,
  message: Message,
  turn_id: String,
) -> Result(Nil, log.Postponed) {
  use found <- result.try(
    approval_api.card(context, turn_id) |> log.failed("a card"),
  )
  case found {
    Some(card) -> {
      let approvals.Question(request_id:, action_digest:, ..) = card.question
      use person <- show(context, bot, message, request_id, action_digest)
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
          use person <- show(context, bot, message, asked.id, "")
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
  render: fn(recipient.Recipient) -> #(String, List(mattermost.Attachment)),
) -> Result(Nil, log.Postponed) {
  let shown = option.map(message.card, fn(card) { card.approval_id })
  use <- bool.guard(shown == Some(id), Ok(Nil))
  let person = recipient.of(context.database, message.person_id)
  let #(text, buttons) = render(person)
  use _ <- result.try(outbox.send(bot, message, text, buttons))
  mattermost.card_sent(bot.store, message.post_id, id, digest)
  |> log.failed("a card")
}
