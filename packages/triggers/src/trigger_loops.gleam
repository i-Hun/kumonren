//// Bounded schedules in one existing conversation. Dispatch still uses the
//// trigger and run rows. An accepted receipt and its next time cannot coexist.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import pog
import storage
import triggers
import triggers/conversation_loop/sql
import triggers/domain

pub type Settings {
  Settings(
    max_ticks: Int,
    spend_micro: Int,
    min_seconds: Int,
    max_seconds: Int,
    stop_condition: Option(String),
  )
}

pub type Tick {
  Tick(
    trigger_id: String,
    slot: Int,
    session_id: String,
    sequence: Int,
    max_ticks: Int,
    spend_micro: Int,
    min_seconds: Int,
    max_seconds: Int,
    interval_seconds: Int,
    completed_ticks: Int,
    stop_condition: Option(String),
    reply_digest: Option(String),
    terminal_reason: Option(String),
    spend_blocked: Bool,
  )
}

pub type ResultOfTick {
  Answered(digest: String)
  Ended(reason: String)
}

pub fn check(
  database: pog.Connection,
  name name: String,
  prompt prompt: String,
  settings settings: Settings,
  now now: Int,
) -> Result(Nil, triggers.NotCreated) {
  use Nil <- result.try(validate(settings))
  triggers.check(database, draft(name, prompt, None, now), now:)
}

pub fn create(
  database: pog.Connection,
  id id: String,
  person_id person_id: String,
  name name: String,
  prompt prompt: String,
  conversation conversation: String,
  session_id session_id: String,
  settings settings: Settings,
  now now: Int,
) -> Result(Bool, triggers.NotCreated) {
  use Nil <- result.try(validate(settings))
  use <- bool.guard(conversation == "" || session_id == "", invalid())
  use tx <- storage.transaction(database, triggers.NotStored)
  use added <- result.try(triggers.create_as(
    tx,
    id:,
    person_id:,
    draft: draft(name, prompt, Some(conversation), now),
    now:,
  ))
  use <- bool.guard(!added, Ok(False))
  sql.add_loop(
    tx,
    id,
    session_id,
    settings.max_ticks,
    settings.spend_micro,
    settings.min_seconds,
    settings.max_seconds,
    option.unwrap(settings.stop_condition, ""),
  )
  |> result.replace(True)
  |> result.map_error(fn(error) { triggers.NotStored(storage.failure(error)) })
}

fn draft(
  name: String,
  prompt: String,
  conversation: Option(String),
  now: Int,
) -> triggers.Draft {
  triggers.draft(
    None,
    name,
    prompt,
    conversation,
    triggers.once(now + 1),
    None,
    triggers.kept,
  )
}

fn validate(settings: Settings) -> Result(Nil, triggers.NotCreated) {
  let invalid_condition = case settings.stop_condition {
    None -> False
    Some(text) ->
      string.trim(text) == ""
      || string.contains(text, "\u{0}")
      || string.length(text) > 4000
  }
  use <- bool.guard(
    settings.max_ticks < 1
      || settings.max_ticks > 1000
      || settings.spend_micro < 1
      || settings.spend_micro > 9_223_372_036_854_775_807
      || settings.min_seconds < 1
      || settings.min_seconds > settings.max_seconds
      || settings.max_seconds > 2_592_000
      || invalid_condition,
    invalid(),
  )
  Ok(Nil)
}

fn invalid() -> Result(a, triggers.NotCreated) {
  Error(triggers.Invalid(domain.InvalidLoop))
}

/// Inside message acceptance, after acquiring the session lock. A refusal
/// rolls back the whole message. The stable key is also in the inbox itself.
pub fn admit(
  tx: pog.Connection,
  id: String,
  slot: Int,
  session_id: String,
  sequence: Int,
  replay replay: Bool,
) -> Result(Bool, storage.Failure) {
  use _ <- result.try(
    sql.lock_trigger(tx, id) |> result.map_error(storage.failure),
  )
  case replay {
    True ->
      sql.replay_tick(tx, id, slot, session_id, sequence)
      |> result.map(fn(found) { found.rows != [] })
      |> result.map_error(storage.failure)
    False ->
      sql.accept_tick(tx, id, slot, session_id, sequence)
      |> result.map(fn(changed) { changed.count == 1 })
      |> result.map_error(storage.failure)
  }
}

pub fn refuse(
  database: pog.Connection,
  id: String,
  slot: Int,
  reason: String,
) -> Result(Nil, storage.Failure) {
  use tx <- storage.transaction(database, fn(failure) { failure })
  use _ <- result.try(
    sql.lock_trigger(tx, id) |> result.map_error(storage.failure),
  )
  sql.refuse_tick(tx, id, slot, reason)
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}

pub fn pending(
  database: pog.Connection,
) -> Result(List(Tick), storage.Failure) {
  use found <- result.map(
    storage.write(database, sql.pending_ticks)
    |> result.map_error(storage.failure),
  )
  use row <- list.map(found.rows)
  Tick(
    trigger_id: row.trigger_id,
    slot: row.slot,
    session_id: row.session_id,
    sequence: row.sequence,
    max_ticks: row.max_ticks,
    spend_micro: row.spend_micro,
    min_seconds: row.min_seconds,
    max_seconds: row.max_seconds,
    interval_seconds: row.interval_seconds,
    completed_ticks: row.completed_ticks,
    stop_condition: row.stop_condition,
    reply_digest: row.reply_digest,
    terminal_reason: row.terminal_reason,
    spend_blocked: row.loop_spend_blocked,
  )
}

pub fn can_judge(
  database: pog.Connection,
  tick: Tick,
) -> Result(Bool, storage.Failure) {
  use found <- result.map(
    sql.can_judge(database, tick.trigger_id, tick.slot)
    |> result.map_error(storage.failure),
  )
  found.rows != []
}

pub fn resolve(
  database: pog.Connection,
  tick: Tick,
  outcome: ResultOfTick,
  now now: Int,
) -> Result(Nil, storage.Failure) {
  let #(interval, digest, reason) = case outcome {
    Answered(digest) -> {
      let interval = case tick.reply_digest == Some(digest) {
        True -> int.min(tick.max_seconds, tick.interval_seconds * 2)
        False -> tick.min_seconds
      }
      let reason = case tick.completed_ticks + 1 >= tick.max_ticks {
        True -> "repeat_limit"
        False -> ""
      }
      #(interval, digest, reason)
    }
    Ended(reason) -> #(tick.interval_seconds, "", reason)
  }
  let at = int.max(now, tick.slot) + interval
  use tx <- storage.transaction(database, fn(failure) { failure })
  use _ <- result.try(
    sql.lock_trigger(tx, tick.trigger_id) |> result.map_error(storage.failure),
  )
  sql.resolve_tick(tx, tick.trigger_id, tick.slot, at, interval, digest, reason)
  |> result.replace(Nil)
  |> result.map_error(storage.failure)
}
