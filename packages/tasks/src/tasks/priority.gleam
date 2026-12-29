//// How urgent a card is, and its names in a table and in a request. Pure.

pub type Priority {
  Low
  Normal
  High
  Urgent
}

/// The number or word names no priority.
pub type Unknown {
  Unknown
}

/// The number in the table, which orders the cards.
pub fn rank(priority: Priority) -> Int {
  case priority {
    Low -> 0
    Normal -> 1
    High -> 2
    Urgent -> 3
  }
}

pub fn from_rank(rank: Int) -> Result(Priority, Unknown) {
  case rank {
    0 -> Ok(Low)
    1 -> Ok(Normal)
    2 -> Ok(High)
    3 -> Ok(Urgent)
    _ -> Error(Unknown)
  }
}

/// The word in a request and an answer.
pub fn to_text(priority: Priority) -> String {
  case priority {
    Low -> "low"
    Normal -> "normal"
    High -> "high"
    Urgent -> "urgent"
  }
}

pub fn from_text(text: String) -> Result(Priority, Unknown) {
  case text {
    "low" -> Ok(Low)
    "normal" -> Ok(Normal)
    "high" -> Ok(High)
    "urgent" -> Ok(Urgent)
    _ -> Error(Unknown)
  }
}
