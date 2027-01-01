//// Decisions based on an authenticated Calls roster, not on audio metadata.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/answer
import sessions

pub type Participant {
  Participant(session: String, user: String, human: Bool)
}

pub type NotHuman {
  NotHuman
}

pub fn human_of(
  roster: List(Participant),
  session: String,
) -> Result(String, NotHuman) {
  case list.filter(roster, fn(member) { member.session == session }) {
    [Participant(user:, human: True, ..)] -> Ok(user)
    _ -> Error(NotHuman)
  }
}

pub fn can_start(
  configured: Bool,
  permitted: Bool,
  user: String,
  roster: List(Participant),
) -> Bool {
  configured
  && permitted
  && list.any(roster, fn(member) { member.human && member.user == user })
}

pub fn has_human(roster: List(Participant)) -> Bool {
  list.any(roster, fn(member) { member.human })
}

pub type TurnAnswer {
  Pending
  Silent
  Answered(turn: String, text: String)
}

pub fn answer_of(
  entry: Option(sessions.Entry),
  checked: fn(String, String) -> Option(String),
) -> TurnAnswer {
  case entry {
    Some(sessions.Entry(
      undone: False,
      turn: Some(sessions.Turn(turn_id:, state: sessions.Done(answer:, ..))),
      ..,
    )) ->
      case checked(turn_id, answer) {
        Some(stored) ->
          case answer.personal(stored) {
            Ok(text) -> Answered(turn_id, text)
            Error(_) -> Silent
          }
        None -> Silent
      }
    Some(sessions.Entry(
      undone: False,
      turn: Some(sessions.Turn(state: sessions.Running, ..)),
      ..,
    ))
    | Some(sessions.Entry(
        undone: False,
        turn: Some(sessions.Turn(state: sessions.Waiting, ..)),
        ..,
      ))
    | Some(sessions.Entry(undone: False, turn: None, waiting: True, ..)) ->
      Pending
    Some(sessions.Entry(undone: True, ..))
    | Some(sessions.Entry(turn: None, waiting: False, ..))
    | Some(sessions.Entry(
        turn: Some(sessions.Turn(state: sessions.Stopped, ..)),
        ..,
      ))
    | Some(sessions.Entry(
        turn: Some(sessions.Turn(state: sessions.Stopping, ..)),
        ..,
      ))
    | Some(sessions.Entry(
        turn: Some(sessions.Turn(state: sessions.Failed(..), ..)),
        ..,
      ))
    | None -> Silent
  }
}

pub type NoWords {
  NoWords
}

/// A transcript is only a message body. It never enters the chat command parser.
pub fn utterance(text: String) -> Result(String, NoWords) {
  let text = string.trim(text)
  case text {
    "" -> Error(NoWords)
    _ -> Ok(text)
  }
}
