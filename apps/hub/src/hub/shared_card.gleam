//// The card of a shared turn: made at once, or kept until its sender says yes.

import audit
import gleam/bit_array
import gleam/crypto
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/mattermost/log
import hub/mattermost/recipient
import hub/team_board/card_request
import hub/team_board/creation
import hub/team_board/shared
import mattermost
import mattermost_cards as cards
import people.{type Language, English, Russian}
import tasks

/// What fits into the reply that asks for the yes.
const most_title_characters = 200

const most_description_characters = 4000

pub type Made {
  Made
  /// The board did not answer: ask again.
  Busy
  Refused(why: String)
}

/// The same title and description in one turn are one card.
pub fn create(
  context: Context,
  person: String,
  team: String,
  turn_id: String,
  title: String,
  description: String,
) -> Made {
  let card =
    card_request.New(
      title:,
      body: description,
      assignee: None,
      waits_for: [],
      model: None,
      plan: None,
      priority: None,
      start_at: None,
      check: None,
    )
  let board = shared.new(context, team, audit.Person(person))
  let task_id = "task-" <> digest([turn_id, title, description])
  case creation.add(board, person, task_id, card) {
    Ok(_) -> Made
    Error(shared.Refused(tasks.TryAgain)) -> Busy
    Error(shared.Refused(..) as problem)
    | Error(shared.Turn(..) as problem)
    | Error(shared.Members(..) as problem)
    | Error(shared.NotAssignee as problem)
    | Error(shared.NoSandbox as problem)
    | Error(shared.ModelChanged as problem)
    | Error(shared.ConversationUsed as problem) ->
      Refused(string.inspect(problem))
  }
}

fn digest(parts: List(String)) -> String {
  json.array(parts, json.string)
  |> json.to_string
  |> bit_array.from_string
  |> crypto.hash(crypto.Sha256, _)
  |> bit_array.base16_encode
  |> string.lowercase
  |> string.slice(0, 32)
}

pub type Unfit {
  /// As the model is told.
  Unfit(why: String)
}

/// Whether a card can wait for a yes.
pub fn fits(title: String, description: String) -> Result(Nil, Unfit) {
  let length = fn(text) { list.length(string.to_utf_codepoints(text)) }
  case
    string.trim(title) == "",
    length(title) > most_title_characters
    || length(description) > most_description_characters
  {
    True, True | True, False -> Error(Unfit("no card: a title is needed"))
    False, True ->
      Error(Unfit(
        "no card: keep the title within 200 characters and the description within 4,000",
      ))
    False, False -> Ok(Nil)
  }
}

/// The reply of a turn, cut to length, and under it the card that waits, if one
/// does: that is never cut off, and may be answered from now on.
pub fn reply(
  context: Context,
  surface: mattermost.Surface,
  session_id: String,
  turn_id: String,
  language: Language,
  text: String,
) -> Result(String, log.Postponed) {
  use under <- result.map(
    note(context, surface, session_id, turn_id, language)
    |> log.failed("a card that waits"),
  )
  recipient.limit(language, text) <> under
}

fn note(
  context: Context,
  surface: mattermost.Surface,
  session_id: String,
  turn_id: String,
  language: Language,
) -> Result(String, mattermost.Failure) {
  use found <- result.map(cards.show(context.database, session_id, turn_id))
  case found {
    None -> ""
    Some(#(title, description)) -> {
      let block = mattermost.code_block(surface, title <> "\n\n" <> description)
      let name = case
        surface == mattermost.on_mattermost,
        context.rooms
        |> option.to_result(Nil)
        |> result.try(fn(chat) { chat.name() |> result.replace_error(Nil) })
      {
        True, Ok(name) -> Some(name)
        True, Error(Nil) | False, _ -> None
      }
      let answer = fn(word) {
        case name {
          Some(name) -> "`@" <> name <> " " <> word <> "`"
          None -> "`" <> word <> "`"
        }
      }
      let how = case language, name {
        English, Some(_) ->
          "Reply "
          <> answer("yes")
          <> " to create it, or "
          <> answer("no")
          <> " to drop it."
        English, None ->
          "Reply here, mentioning me with "
          <> answer("yes")
          <> " to create it, or with "
          <> answer("no")
          <> " to drop it."
        Russian, Some(_) ->
          "Ответьте "
          <> answer("да")
          <> ", чтобы создать её, или "
          <> answer("нет")
          <> ", чтобы отменить."
        Russian, None ->
          "Ответьте здесь, упомянув меня со словом "
          <> answer("да")
          <> ", чтобы создать её, или "
          <> answer("нет")
          <> ", чтобы отменить."
      }
      let head = case language {
        English -> "This card is not created yet:"
        Russian -> "Эта карточка ещё не создана:"
      }
      "\n" <> head <> "\n" <> block <> "\n" <> how
    }
  }
}
