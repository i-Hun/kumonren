//// This module contains the code to run the sql queries defined in
//// `./src/skill_hub/quarantine/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `admission` query
/// defined in `./src/skill_hub/quarantine/sql/admission.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AdmissionRow {
  AdmissionRow(scope: String, name: String, acquired: Bool)
}

/// Already holding the session: never wait for a writer that may need it.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn admission(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(AdmissionRow), pog.QueryError) {
  let decoder = {
    use scope <- decode.field(0, decode.string)
    use name <- decode.field(1, decode.string)
    use acquired <- decode.field(2, decode.bool)
    decode.success(AdmissionRow(scope:, name:, acquired:))
  }

  "-- Already holding the session: never wait for a writer that may need it.
select scope, name, pg_try_advisory_xact_lock_shared(
  hashtextextended('skill_hub.agent:' || scope || '/' || name, 0)
) as acquired
from skill_hub.chosen_agent where conversation = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `all_quarantined` query
/// defined in `./src/skill_hub/quarantine/sql/all_quarantined.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AllQuarantinedRow {
  AllQuarantinedRow(scope: String, name: String)
}

/// The agents whose latest decision holds them.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn all_quarantined(
  db: pog.Connection,
) -> Result(pog.Returned(AllQuarantinedRow), pog.QueryError) {
  let decoder = {
    use scope <- decode.field(0, decode.string)
    use name <- decode.field(1, decode.string)
    decode.success(AllQuarantinedRow(scope:, name:))
  }

  "-- The agents whose latest decision holds them.
select scope, name from (
  select distinct on (scope, name) scope, name, quarantined
  from skill_hub.agent_quarantine
  order by scope, name, revision desc
) as latest
where quarantined
order by scope, name;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `blocked` query
/// defined in `./src/skill_hub/quarantine/sql/blocked.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type BlockedRow {
  BlockedRow(quarantined: Bool)
}

/// Runs the `blocked` query
/// defined in `./src/skill_hub/quarantine/sql/blocked.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn blocked(
  db: pog.Connection,
  scope: String,
  name: String,
) -> Result(pog.Returned(BlockedRow), pog.QueryError) {
  let decoder = {
    use quarantined <- decode.field(0, decode.bool)
    decode.success(BlockedRow(quarantined:))
  }

  "select quarantined from skill_hub.agent_quarantine
where scope = $1 and name = $2 order by revision desc limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.parameter(pog.text(name))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `conversations` query
/// defined in `./src/skill_hub/quarantine/sql/conversations.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ConversationsRow {
  ConversationsRow(conversation: String)
}

/// Runs the `conversations` query
/// defined in `./src/skill_hub/quarantine/sql/conversations.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn conversations(
  db: pog.Connection,
  scope: String,
  arg_2: String,
) -> Result(pog.Returned(ConversationsRow), pog.QueryError) {
  let decoder = {
    use conversation <- decode.field(0, decode.string)
    decode.success(ConversationsRow(conversation:))
  }

  "select conversation from skill_hub.chosen_agent where scope = $1 and name = $2;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `decide` query
/// defined in `./src/skill_hub/quarantine/sql/decide.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn decide(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: Int,
  arg_4: Bool,
  arg_5: String,
  arg_6: String,
  arg_7: List(String),
  arg_8: Int,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "insert into skill_hub.agent_quarantine
  (scope, name, revision, quarantined, actor, reason, turns, cancelled)
values ($1, $2, $3, $4, $5, $6, $7, $8);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.int(arg_3))
  |> pog.parameter(pog.bool(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.parameter(pog.array(fn(value) { pog.text(value) }, arg_7))
  |> pog.parameter(pog.int(arg_8))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `latest` query
/// defined in `./src/skill_hub/quarantine/sql/latest.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LatestRow {
  LatestRow(
    revision: Int,
    quarantined: Bool,
    actor: String,
    reason: String,
    turns: List(String),
    cancelled: Int,
  )
}

/// Runs the `latest` query
/// defined in `./src/skill_hub/quarantine/sql/latest.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn latest(
  db: pog.Connection,
  scope: String,
  name: String,
) -> Result(pog.Returned(LatestRow), pog.QueryError) {
  let decoder = {
    use revision <- decode.field(0, decode.int)
    use quarantined <- decode.field(1, decode.bool)
    use actor <- decode.field(2, decode.string)
    use reason <- decode.field(3, decode.string)
    use turns <- decode.field(4, decode.list(decode.string))
    use cancelled <- decode.field(5, decode.int)
    decode.success(LatestRow(
      revision:,
      quarantined:,
      actor:,
      reason:,
      turns:,
      cancelled:,
    ))
  }

  "select revision, quarantined, actor, reason, turns, cancelled
from skill_hub.agent_quarantine where scope = $1 and name = $2
order by revision desc limit 1;
"
  |> pog.query
  |> pog.parameter(pog.text(scope))
  |> pog.parameter(pog.text(name))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_agent` query
/// defined in `./src/skill_hub/quarantine/sql/lock_agent.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockAgentRow {
  LockAgentRow(locked: Bool)
}

/// Separate statement: after waiting, read the decision in a fresh snapshot.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_agent(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
) -> Result(pog.Returned(LockAgentRow), pog.QueryError) {
  let decoder = {
    use locked <- decode.field(0, decode.bool)
    decode.success(LockAgentRow(locked:))
  }

  "-- Separate statement: after waiting, read the decision in a fresh snapshot.
select true as locked from pg_advisory_xact_lock(
  hashtextextended('skill_hub.agent:' || $1::text || '/' || $2::text, 0)
);
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `try_hold_agent` query
/// defined in `./src/skill_hub/quarantine/sql/try_hold_agent.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type TryHoldAgentRow {
  TryHoldAgentRow(acquired: Bool)
}

/// Readers already holding other locks must not wait for quarantine or restore.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn try_hold_agent(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
) -> Result(pog.Returned(TryHoldAgentRow), pog.QueryError) {
  let decoder = {
    use acquired <- decode.field(0, decode.bool)
    decode.success(TryHoldAgentRow(acquired:))
  }

  "-- Readers already holding other locks must not wait for quarantine or restore.
select pg_try_advisory_xact_lock_shared(
  hashtextextended('skill_hub.agent:' || $1::text || '/' || $2::text, 0)
) as acquired;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
