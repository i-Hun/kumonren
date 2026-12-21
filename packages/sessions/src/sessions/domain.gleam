//// Rules of a session. Pure: no database, clock, network or process.

import gleam/bool
import gleam/list
import gleam/string

pub const text_limit = 32_000

const id_limit = 64

const id_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"

/// A user message that passed every rule. Only `message` can build one.
pub opaque type Message {
  Message(session_id: String, request_key: String, text: String)
}

pub type Invalid {
  InvalidSessionId
  InvalidRequestKey
  EmptyText
  /// The text holds the null character. PostgreSQL cannot store it.
  NullCharacter
  TextTooLong(limit: Int)
}

/// What the store holds for a request key after an append.
pub type Stored {
  Added(sequence: Int)
  AlreadyThere(sequence: Int, text: String)
}

pub type Receipt {
  /// The message is new.
  Accepted(sequence: Int)
  /// The same request came again. Nothing was written.
  Replayed(sequence: Int)
}

pub fn message(
  session_id session_id: String,
  request_key request_key: String,
  text text: String,
) -> Result(Message, Invalid) {
  use <- bool.guard(!is_id(session_id), Error(InvalidSessionId))
  use <- bool.guard(!is_id(request_key), Error(InvalidRequestKey))
  use <- bool.guard(string.trim(text) == "", Error(EmptyText))
  use <- bool.guard(string.contains(text, "\u{0000}"), Error(NullCharacter))
  use <- bool.guard(
    string.length(text) > text_limit,
    Error(TextTooLong(text_limit)),
  )
  Ok(Message(session_id:, request_key:, text:))
}

pub fn session_id(message: Message) -> String {
  message.session_id
}

pub fn request_key(message: Message) -> String {
  message.request_key
}

pub fn text(message: Message) -> String {
  message.text
}

/// A request key belongs to one text. The same key with another text is refused.
pub fn receipt(message: Message, stored: Stored) -> Result(Receipt, Nil) {
  case stored {
    Added(sequence:) -> Ok(Accepted(sequence))
    AlreadyThere(sequence:, text:) if text == message.text ->
      Ok(Replayed(sequence))
    AlreadyThere(..) -> Error(Nil)
  }
}

fn is_id(value: String) -> Bool {
  let characters = string.to_graphemes(value)
  let length = list.length(characters)
  length > 0
  && length <= id_limit
  && list.all(characters, string.contains(id_characters, _))
}
