//// The priority of a card, for other packages. A higher one starts first.

import tasks/priority

pub type Priority =
  priority.Priority

pub type Unknown =
  priority.Unknown

pub const low = priority.Low

pub const normal = priority.Normal

pub const high = priority.High

pub const urgent = priority.Urgent

/// The word in a request and an answer.
pub fn to_text(priority: Priority) -> String {
  priority.to_text(priority)
}

pub fn from_text(text: String) -> Result(Priority, Unknown) {
  priority.from_text(text)
}
