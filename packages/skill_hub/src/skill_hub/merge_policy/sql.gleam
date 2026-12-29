//// This module contains the code to run the sql queries defined in
//// `./src/skill_hub/merge_policy/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `checked_agent_digests` query
/// defined in `./src/skill_hub/merge_policy/sql/checked_agent_digests.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type CheckedAgentDigestsRow {
  CheckedAgentDigestsRow(sha256: String)
}

/// Runs the `checked_agent_digests` query
/// defined in `./src/skill_hub/merge_policy/sql/checked_agent_digests.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn checked_agent_digests(
  db: pog.Connection,
) -> Result(pog.Returned(CheckedAgentDigestsRow), pog.QueryError) {
  let decoder = {
    use sha256 <- decode.field(0, decode.string)
    decode.success(CheckedAgentDigestsRow(sha256:))
  }

  "select sha256
from skill_hub.card
where agent;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `different_recipients` query
/// defined in `./src/skill_hub/merge_policy/sql/different_recipients.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type DifferentRecipientsRow {
  DifferentRecipientsRow(difference: Int)
}

/// A recipient of any skill must be a recipient of every skill in the group.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn different_recipients(
  db: pog.Connection,
  scope: String,
  arg_2: List(String),
) -> Result(pog.Returned(DifferentRecipientsRow), pog.QueryError) {
  let decoder = {
    use difference <- decode.field(0, decode.int)
    decode.success(DifferentRecipientsRow(difference:))
  }

  "-- A recipient of any skill must be a recipient of every skill in the group.
select 1 as difference
from skill_hub.shared
where scope = $1 and name = any($2::text[])
group by with_scope
having count(*) <> cardinality($2::text[])
limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Keep grants and the set of checked agent digests stable until commit.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_access_and_cards(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Keep grants and the set of checked agent digests stable until commit.
lock table skill_hub.access, skill_hub.card in share row exclusive mode nowait;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Keep the current archive state stable through publication or activation.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_archives(
  db: pog.Connection,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- Keep the current archive state stable through publication or activation.
lock table skill_hub.archive in share mode nowait;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}
