import db
import mutation

/// Read the durable turn stream from a cursor; a reconnecting client reads on.
pub fn read(trial_id: String, cursor: Int) -> List(db.Event) {
  db.events_from(trial_id, cursor + replay_offset())
}

/// Durable stream cursor: the last written seq.
pub fn acked(trial_id: String) -> Int {
  db.acked_seq(trial_id)
}

/// Integrity: seq without gaps 1..N.
pub fn gaps(trial_id: String) -> List(String) {
  db.stream_check(trial_id)
}

fn replay_offset() -> Int {
  case mutation.active("cursor_off_by_one") {
    True -> -1
    False -> 0
  }
}
