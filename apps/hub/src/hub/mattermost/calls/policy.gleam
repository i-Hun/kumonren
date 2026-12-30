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
  entries: List(sessions.Entry),
  sequence: Int,
  checked: fn(String, String) -> Option(String),
) -> TurnAnswer {
  case list.find(entries, fn(entry) { entry.sequence == sequence }) {
    Ok(sessions.Entry(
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
    Ok(sessions.Entry(
      undone: False,
      turn: Some(sessions.Turn(state: sessions.Running, ..)),
      ..,
    ))
    | Ok(sessions.Entry(
        undone: False,
        turn: Some(sessions.Turn(state: sessions.Waiting, ..)),
        ..,
      ))
    | Ok(sessions.Entry(undone: False, turn: None, waiting: True, ..)) ->
      Pending
    Ok(sessions.Entry(undone: True, ..))
    | Ok(sessions.Entry(turn: None, waiting: False, ..))
    | Ok(sessions.Entry(
        turn: Some(sessions.Turn(state: sessions.Stopped, ..)),
        ..,
      ))
    | Ok(sessions.Entry(
        turn: Some(sessions.Turn(state: sessions.Stopping, ..)),
        ..,
      ))
    | Ok(sessions.Entry(
        turn: Some(sessions.Turn(state: sessions.Failed(..), ..)),
        ..,
      ))
    | Error(Nil) -> Silent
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
