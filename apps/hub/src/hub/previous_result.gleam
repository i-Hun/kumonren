//// What the agent answered before, repeated in a later message to it, and what
//// another program sent with a message. Such a message is not all the word of a
//// person.

import gleam/option.{type Option, None, Some}
import gleam/string
import history

const heading = "\n\nPrevious result:\n"

/// The part of a message with the earlier answer.
pub fn section(result: Option(String)) -> String {
  case result {
    Some(result) -> heading <> result
    None -> ""
  }
}

/// What people wrote for sure: nothing that follows an earlier answer, and
/// nothing that another program sent.
pub fn by_people(message: String) -> String {
  let own = history.own_words(message)
  case string.split_once(own, heading) {
    Ok(#(before, _)) -> before
    Error(Nil) -> own
  }
}
