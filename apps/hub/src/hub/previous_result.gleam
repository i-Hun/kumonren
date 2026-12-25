//// What the agent answered before, repeated in a later message to it. Such a
//// message is not all the word of a person.

import gleam/option.{type Option, None, Some}
import gleam/string

const heading = "\n\nPrevious result:\n"

/// The part of a message with the earlier answer.
pub fn section(result: Option(String)) -> String {
  case result {
    Some(result) -> heading <> result
    None -> ""
  }
}

/// What people wrote for sure: nothing that follows an earlier answer.
pub fn by_people(message: String) -> String {
  case string.split_once(message, heading) {
    Ok(#(before, _)) -> before
    Error(Nil) -> message
  }
}
