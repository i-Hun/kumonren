//// The conversation of a person that the posts of the bot open, one for each
//// chat.

import files
import gleam/bool
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/access_record
import hub/context.{type Context, type Mattermost}
import hub/file_api
import hub/mattermost/log
import hub/mattermost/recipient.{type Recipient}
import hub/person_stop
import mattermost
import session_rewind
import sessions

pub fn open(
  context: Context,
  bot: Mattermost,
  person: String,
) -> Result(String, log.Postponed) {
  let name = mattermost.conversation(bot.api.surface)
  let found = access.conversation(context, person, name)
  // A permission that cannot be recorded is not given: the post is retried.
  use _ <- result.try(
    access_record.conversation(context, person, found)
    |> log.failed("the access to the conversation"),
  )
  found |> log.failed("the conversation")
}

/// Stops what runs there, as the button of the web does. The answer is what to
/// tell the person.
pub fn stop(
  context: Context,
  bot: Mattermost,
  person: Recipient,
) -> Result(String, log.Postponed) {
  use session_id <- result.try(open(context, bot, person.id))
  use entries <- result.try(entries(context, session_id))
  let running =
    list.filter_map(entries, fn(entry) {
      case entry.turn {
        None -> Error(Nil)
        Some(sessions.Turn(turn_id:, state:)) ->
          case state {
            sessions.Running | sessions.Waiting | sessions.Stopping ->
              Ok(turn_id)
            sessions.Done(..) | sessions.Stopped | sessions.Failed(..) ->
              Error(Nil)
          }
      }
    })
  use _ <- result.map(
    list.try_each(running, fn(turn_id) {
      let stopped = person_stop.stop_turn(context, session_id, turn_id)
      // `TurnFinished`: it ended meanwhile.
      case stopped == Error(sessions.TurnFinished) {
        True -> Ok(Nil)
        False -> log.failed(stopped, "a stop") |> result.replace(Nil)
      }
    }),
  )
  case running {
    [] ->
      recipient.say(
        person.language,
        "Nothing is running.",
        "Сейчас ничего не выполняется.",
      )
    [_, ..] -> recipient.say(person.language, "Stopping.", "Останавливаю.")
  }
}

pub fn undo(
  context: Context,
  bot: Mattermost,
  person: Recipient,
  key: String,
) -> Result(String, log.Postponed) {
  use session_id <- result.try(open(context, bot, person.id))
  use undone <- result.try(
    session_rewind.undo(context.database, session_id:, key:)
    |> log.failed("an undo"),
  )
  use files <- result.map(case undone {
    session_rewind.Undone(text) ->
      file_api.attached(context, session_id, text)
      |> log.failed("the files of an undo")
    session_rewind.NothingToUndo | session_rewind.UndoBusy -> Ok([])
  })
  case undone {
    session_rewind.Undone(text) ->
      attach_again(bot, person, files)
      <> recipient.say(
        person.language,
        "Taken back. Your message was:\n",
        "Убрано. Ваше сообщение было таким:\n",
      )
      <> file_api.without_files(text)
    session_rewind.NothingToUndo -> nothing_to_undo(person)
    session_rewind.UndoBusy -> busy(person)
  }
  |> recipient.limit(person.language, _)
}

/// Before the text, which may be long enough to lose its end.
fn attach_again(
  bot: Mattermost,
  person: Recipient,
  files: List(files.File),
) -> String {
  use <- bool.guard(files == [], "")
  let names =
    list.map(files, fn(file) { file.name })
    |> string.join("\n")
    |> mattermost.code_block(bot.api.surface, _)
  recipient.say(
    person.language,
    "Attach these files again:\n",
    "Приложите эти файлы ещё раз:\n",
  )
  <> names
  <> "\n"
}

pub fn compact(
  context: Context,
  bot: Mattermost,
  person: Recipient,
) -> Result(String, log.Postponed) {
  use session_id <- result.try(open(context, bot, person.id))
  use asked <- result.map(
    session_rewind.compact(context.database, session_id:)
    |> log.failed("a compaction"),
  )
  case asked {
    session_rewind.CompactionAsked ->
      recipient.say(
        person.language,
        "The earlier conversation will be summarised before the next answer, if that makes it shorter.",
        "Перед следующим ответом ранний разговор будет сжат в сводку, если так он станет короче.",
      )
    session_rewind.NothingToCompact ->
      recipient.say(
        person.language,
        "There is nothing to summarise yet.",
        "Пока нечего сжимать.",
      )
    session_rewind.CompactionBusy -> busy(person)
  }
}

pub fn nothing_to_undo(person: Recipient) -> String {
  recipient.say(
    person.language,
    "There is nothing to take back.",
    "Убирать нечего.",
  )
}

pub fn busy(person: Recipient) -> String {
  recipient.say(
    person.language,
    "Something is still running. Wait for it or send `stop`.",
    "Ещё выполняется запрос. Дождитесь ответа или отправьте `stop`.",
  )
}

fn entries(
  context: Context,
  session_id: String,
) -> Result(List(sessions.Entry), log.Postponed) {
  let found = sessions.read_session(context.turns, session_id:)
  // Nothing was ever written there.
  case found == Error(sessions.UnknownSession) {
    True -> Ok([])
    False -> log.failed(found, "a session")
  }
}
