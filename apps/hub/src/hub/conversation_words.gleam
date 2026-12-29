//// What the words of a person in the chat may set: whether they are
//// theirs and fresh, and how the mode is stored with them.

import audit
import autonomy_store
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/file_api
import hub/record
import person_autonomy.{type ConversationMode}
import session_activity
import storage

/// Fewer characters are no words that ask for anything.
const least_words = 8

/// What a call asks for, and in which turn.
pub type Wanted {
  Wanted(
    person: String,
    session_id: String,
    turn_id: String,
    mode: ConversationMode,
    quote: String,
  )
}

/// What the conversation says about the words now.
pub type Said {
  Said(
    stored: Option(person_autonomy.Conversation),
    message: Option(session_activity.PersonMessage),
    changes: autonomy_store.Changes,
  )
}

pub fn said(context: Context, wanted: Wanted) -> Result(Said, storage.Failure) {
  let db = context.database
  use stored <- result.try(autonomy_store.conversation(
    db,
    session_id: wanted.session_id,
  ))
  use message <- result.try(session_activity.latest_person_message(
    db,
    wanted.turn_id,
  ))
  use changes <- result.map(autonomy_store.changes(
    db,
    person: wanted.person,
    session_id: wanted.session_id,
  ))
  Said(stored:, message:, changes:)
}

/// Not used to set a mode yet, and newer than what the person set in the web.
pub fn fresh(
  message: session_activity.PersonMessage,
  changes: autonomy_store.Changes,
) -> Bool {
  message.sequence > changes.used_sequence
  && message.written_at > changes.web_at
}

/// The quote, if it is in the latest message that the person typed and this turn
/// has that message. Lines of files are no words of theirs: whoever made a file
/// named it.
pub fn quoted(
  message: Option(session_activity.PersonMessage),
  quote: String,
) -> Option(String) {
  let quote = string.trim(quote)
  let length = list.length(string.to_utf_codepoints(quote))
  let long = length >= least_words
  case message {
    Some(message) if long && message.in_turn ->
      case
        length <= autonomy_store.max_quote_characters
        && string.contains(file_api.without_files(message.body), quote)
      {
        True -> Some(quote)
        False -> None
      }
    Some(_) | None -> None
  }
}

/// Whether the words have to be fresh still when they are stored.
pub type Check {
  Fresh
  Unchecked
}

/// The mode, the message that set it and the entry of the action log together.
/// `Locked` when the words are not fresh any more.
pub fn written(
  context: Context,
  wanted: Wanted,
  value: person_autonomy.Conversation,
  message: Option(session_activity.PersonMessage),
  check: Check,
) -> Result(Nil, autonomy_store.Refusal) {
  let Wanted(person:, session_id:, ..) = wanted
  use transaction <- storage.transaction(
    context.database,
    autonomy_store.NotStored,
  )
  let kept = fn(outcome) { result.map_error(outcome, autonomy_store.NotStored) }
  use Nil <- result.try(kept(autonomy_store.lock(transaction, person:)))
  use changes <- result.try(
    autonomy_store.changes(transaction, person:, session_id:)
    |> result.map_error(autonomy_store.NotStored),
  )
  use Nil <- result.try(case check, message {
    Fresh, Some(message) ->
      case fresh(message, changes) {
        True -> Ok(Nil)
        False -> Error(autonomy_store.Locked)
      }
    Fresh, None | Unchecked, _ -> Ok(Nil)
  })
  use Nil <- result.try(autonomy_store.set_conversation(
    transaction,
    person:,
    session_id:,
    value: Some(value),
  ))
  use Nil <- result.try(case message {
    Some(message) ->
      kept(autonomy_store.used_words(
        transaction,
        person:,
        session_id:,
        sequence: message.sequence,
      ))
    None -> Ok(Nil)
  })
  kept(audit.record_action(
    transaction,
    record.action(
      audit.Person(person),
      None,
      "autonomy.conversation_changed",
      record.session_target(person, session_id),
      audit.Done,
    ),
  ))
}
