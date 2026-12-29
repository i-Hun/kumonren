//// Express consent for one personal card result, not a change to autonomy.

import gleam/dict
import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/string
import person_autonomy.{
  type ConversationMode, type Settings, AskMe, Chosen, Limited, Review,
}
import session_activity.{type Input, Input}

/// Only the default question in Limited can be answered in the chat.
pub fn by_default(mode: Option(ConversationMode), settings: Settings) -> Bool {
  option.unwrap(mode, Chosen(settings.mode)) == Chosen(Limited)
  && dict.get(settings.changes, Review) != Ok(AskMe)
}

/// Check a whole person-authored message. Quoted or negated commands are not
/// consent, and a request for one attempt cannot accept a later result.
pub fn requested(
  latest: Option(Input),
  owner: String,
  task: String,
  revision: Int,
) -> Bool {
  case latest {
    Some(Input(author: Some(author), body:, in_turn: True)) if author == owner ->
      string.trim(body)
      == "accept card " <> task <> " revision " <> int.to_string(revision)
    Some(Input(..)) | None -> False
  }
}
