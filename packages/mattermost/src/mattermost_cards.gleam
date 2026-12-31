//// The card of a shared turn that waits for the yes of its sender.

import gleam/option.{type Option, None, Some}
import gleam/result
import mattermost.{type Failure}
import mattermost/rooms/postgres
import pog

/// The card that waits in a shared conversation.
pub type Card {
  Card(
    turn_id: String,
    team: String,
    title: String,
    description: String,
    /// When the chat accepted the message that shows it.
    shown_ms: Option(Int),
    expired: Bool,
  )
}

/// Replaces the card of the conversation. `False` once the channel asks for no
/// yes.
pub fn propose(
  database: pog.Connection,
  session_id: String,
  room_id: String,
  turn_id: String,
  team: String,
  title: String,
  description: String,
) -> Result(Bool, Failure) {
  postgres.propose_card(
    database,
    session_id,
    room_id,
    turn_id,
    team,
    title,
    description,
  )
}

/// Title and description of the card of this turn, to be sent now. `None` when
/// there is none, or its message was sent before: it is shown at most once.
pub fn intend(
  database: pog.Connection,
  session_id: String,
  turn_id: String,
) -> Result(Option(#(String, String)), Failure) {
  postgres.intend_card(database, session_id, turn_id)
}

/// The chat accepted the message: the card may be answered from now on.
pub fn shown(
  database: pog.Connection,
  session_id: String,
  turn_id: String,
) -> Result(Nil, Failure) {
  postgres.card_shown(database, session_id, turn_id)
}

/// The chat surely did not take the message.
pub fn unsent(
  database: pog.Connection,
  session_id: String,
  turn_id: String,
) -> Result(Nil, Failure) {
  postgres.card_unsent(database, session_id, turn_id)
}

pub fn drop_turn(
  database: pog.Connection,
  session_id: String,
  turn_id: String,
) -> Result(Nil, Failure) {
  postgres.drop_turn_card(database, session_id, turn_id)
}

pub fn find(
  database: pog.Connection,
  session_id: String,
) -> Result(Option(Card), Failure) {
  use found <- result.map(postgres.find_card(database, session_id))
  use card <- option.map(found)
  let shown_ms = case card.4 {
    -1 -> None
    at -> Some(at)
  }
  Card(
    turn_id: card.0,
    team: card.1,
    title: card.2,
    description: card.3,
    shown_ms:,
    expired: card.5,
  )
}

pub fn drop(
  database: pog.Connection,
  session_id: String,
) -> Result(Nil, Failure) {
  postgres.drop_card(database, session_id)
}
