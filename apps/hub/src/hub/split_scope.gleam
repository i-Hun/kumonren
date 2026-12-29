//// Where a split lives: on the board of the team of the lead, or on
//// that of the person alone. A personal split stores an empty team.

import delegation.{type Split}
import gleam/option.{type Option, None, Some}
import rights.{type SessionRight}

const personal = ""

/// What a split of a conversation with these rights stores as its team.
pub fn of_right(right: SessionRight) -> Option(String) {
  case right.team {
    None -> Some(personal)
    Some("team/" <> team) -> Some(team)
    Some(_) -> None
  }
}

/// The team as a scope, none for a personal split.
pub fn team_scope(team: String) -> Option(String) {
  case team == personal {
    True -> None
    False -> Some("team/" <> team)
  }
}

pub fn matches(split: Split, right: SessionRight) -> Bool {
  right.person == split.person && right.team == team_scope(split.team)
}

pub fn board_id(split: Split) -> String {
  option.unwrap(team_scope(split.team), "person/" <> split.person)
}
