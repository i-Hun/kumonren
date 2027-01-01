//// The queue of personal wiki collection in the shared test database.

import pog

/// A pass scans one person and claims one input out of all the database has. A
/// switch that an earlier test left on takes the turn that this test waits for,
/// so each test starts with no personal collection but its own.
pub fn only_this_test(database: pog.Connection) -> Nil {
  let assert Ok(_) =
    pog.query(
      "update wiki.switch set enabled = false where scope like 'personal/%'",
    )
    |> pog.execute(database)
  Nil
}
