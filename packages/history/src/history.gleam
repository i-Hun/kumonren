//// The history holds every message in full and never changes.
//// The model works with a copy computed from it.

import gleam/list
import gleam/option.{type Option, None}
import gleam/result
import history/domain
import history/planner
import history/ports
import history/prepare_context/handler as prepare
import history/read_history/handler as read
import history/read_history/postgres as read_postgres
import history/read_result/handler as read_result
import history/read_result/postgres as result_postgres
import history/record_event/handler as record
import history/record_event/postgres as record_postgres
import history/show_text/handler as show_text
import history/show_text/postgres as show_postgres
import pog
import storage

pub type HistoryStore =
  ports.HistoryStore

/// `arguments` is JSON text as the model wrote it.
pub type ToolCall {
  ToolCall(id: String, name: String, arguments: String)
}

pub type Message {
  System(text: String)
  User(text: String)
  /// `reasoning` is what the model thought before it answered, "" when it did
  /// not say. The next request has to give it back.
  ModelReply(text: String, reasoning: String, tool_calls: List(ToolCall))
  ToolResult(call_id: String, content: String)
}

/// One change of the working copy. `result` is the number of a tool result.
pub type Checkpoint {
  /// The summary replaces every message after the opening ones and up to
  /// `through`.
  Summarized(through: Int, summary: String)
  ResultRemoved(result: Int)
  /// Only the beginning and the end stay, together at most `bytes`.
  ResultShortened(result: Int, bytes: Int)
  ResultRetold(result: Int, text: String)
}

pub type Event {
  Said(Message)
  Compacted(Checkpoint)
  /// The call is about to run. Without a result later, nobody knows whether it
  /// did. The model sees neither this mark nor the next one.
  CallStarted(call_id: String)
  /// The started call did nothing: it waits for a person and may start again.
  CallHeld(call_id: String)
}

pub type Recorded {
  Recorded(sequence: Int, event: Event)
}

pub type Batch {
  Batch(replay: String, events: List(Event))
}

pub type Receipt {
  Added(sequence: Int)
  /// The same request came again. Nothing was written.
  AlreadyThere(sequence: Int)
}

pub type Context {
  /// Send these messages.
  Ready(messages: List(Message), tokens: Int)
  /// Let a model summarise `source` within `summary_tokens` output tokens.
  /// Record the text, at most `summary_bytes` of its bytes in the JSON
  /// message (the escapes count, see `escaped_bytes`), as
  /// `Summarized(through, ..)`, then prepare the context again.
  Summarize(
    through: Int,
    source: List(Message),
    summary_tokens: Int,
    summary_bytes: Int,
  )
  /// What must stay is larger than the limit. Send nothing.
  TooLarge(tokens: Int, limit: Int)
}

pub type Part {
  /// `next` is the offset of the part after this one.
  Part(content: String, next: Option(Int), total_bytes: Int)
}

pub type TextPart {
  TextPart(number: Int, text: String)
}

pub type Refusal {
  InvalidTurnId
  InvalidRequestKey
  InvalidToolCall
  EmptySummary
  InvalidNumber
  EventTooLarge(limit: Int)
  EmptyText
  /// PostgreSQL cannot store the null character in a text.
  NullCharacter
  RequestKeyReused
  /// The last reply still waits for a tool result.
  CallsOpen
  /// No open call has this id: it was never made, or it has a result.
  UnknownCall
  /// The call has started, so it may have run: it must not start again.
  CallStartedBefore
  CallNotStarted
  /// The summary would cut a call from its result, or hide what the model has
  /// not answered yet, or cover nothing new.
  UnsafeCut
  UnknownResult
  TryAgain
  Failed(detail: String)
}

pub fn postgres(db: pog.Connection) -> HistoryStore {
  ports.HistoryStore(
    record: record_postgres.record(db, _),
    read: read_postgres.read(db, _),
    find: fn(turn_id, sequence) { result_postgres.find(db, turn_id, sequence) },
    text_parts: fn(turn_id, from, to) {
      show_postgres.read(db, turn_id, from, to)
    },
  )
}

/// Caller must check write access.
pub fn record_event(
  store: HistoryStore,
  turn_id turn_id: String,
  request_key request_key: String,
  event event: Event,
) -> Result(Receipt, Refusal) {
  let command =
    record.Command(turn_id:, request_key:, event: to_domain_event(event))
  case record.handle(store, command) {
    Ok(ports.Added(sequence:)) -> Ok(Added(sequence))
    Ok(ports.AlreadyThere(sequence:)) -> Ok(AlreadyThere(sequence))
    Error(refusal) -> Error(not_recorded(refusal))
  }
}

/// A committed batch always has a first event, including a one-result edit.
pub fn has_batch(tx: pog.Connection, turn_id: String, key: String) {
  record_postgres.exists(tx, turn_id, record.event_key(key, 0))
}

pub type WriteResult {
  Written
  Replayed
}

/// Adds the events in order inside the transaction of the caller, so they are
/// stored together with what the caller checked there. After an error the
/// caller must roll back: then none of them is stored. A repeat with the same
/// key brings the same list and writes nothing.
pub fn record_events(
  tx: pog.Connection,
  turn_id turn_id: String,
  request_key request_key: String,
  events events: List(Event),
) -> Result(WriteResult, Refusal) {
  record_batch(tx, turn_id:, request_key:, events:, replay: None)
}

/// The caller must roll back on error. A repeat must match the entire batch.
pub fn record_batch(
  tx: pog.Connection,
  turn_id turn_id: String,
  request_key request_key: String,
  events events: List(Event),
  replay replay: Option(String),
) -> Result(WriteResult, Refusal) {
  record.handle_all(
    list.try_map(_, record_postgres.append(tx, _)),
    turn_id,
    request_key,
    list.map(events, to_domain_event),
    replay,
  )
  |> result.map(fn(receipts) {
    case receipts {
      [ports.Added(_), ..] -> Written
      _ -> Replayed
    }
  })
  |> result.map_error(not_recorded)
}

fn not_recorded(refusal: record.Refusal) -> Refusal {
  case refusal {
    record.Rejected(invalid) -> rejected(invalid)
    record.Refused(refusal) -> refused(refusal)
    record.TryAgain -> TryAgain
    record.Failed(detail:) -> Failed(detail)
  }
}

pub fn reply_count(
  tx: pog.Connection,
  turn_id: String,
) -> Result(Int, storage.Failure) {
  read_postgres.reply_count(tx, turn_id)
}

/// Every event in order, checkpoints included. An unknown turn has none.
pub fn read_history(
  store: HistoryStore,
  turn_id turn_id: String,
) -> Result(List(Recorded), Refusal) {
  let rows = read.handle(store, turn_id:) |> result.map_error(not_read)
  use rows <- result.map(rows)
  list.map(rows, fn(row) { Recorded(row.sequence, to_event(row.event)) })
}

pub fn read_batches(
  db: pog.Connection,
  turn_id turn_id: String,
) -> Result(List(Batch), Refusal) {
  let batches = read.batches(read_postgres.members(db, _), turn_id)
  use batches <- result.map(result.map_error(batches, not_read))
  list.map(batches, fn(batch) {
    Batch(batch.replay, list.map(batch.events, to_event))
  })
}

fn not_read(refusal: read.Refusal) -> Refusal {
  case refusal {
    read.Rejected(invalid) -> rejected(invalid)
    read.TryAgain -> TryAgain
    read.Failed(detail:) -> Failed(detail)
  }
}

pub const summary_bytes_limit = planner.summary_bytes_limit

/// JSON bytes without quotes, also used for `summary_bytes`.
pub fn escaped_bytes(text: String) -> Int {
  planner.escaped_bytes(text)
}

/// `input_tokens` is what the model accepts, without the tools and the room
/// for its answer. A tool result longer than `result_bytes` is shortened in
/// the working copy; the notice around the excerpt takes a few more bytes.
/// Earlier successful exchanges are (message sequence, question, answer).
/// A negative cut names a session message; positive cuts stay turn-local.
pub fn prepare_context(
  store: HistoryStore,
  turn_id turn_id: String,
  summary summary: Option(String),
  exchanges exchanges: List(#(Int, List(String), String)),
  input_tokens input_tokens: Int,
  result_bytes result_bytes: Int,
) -> Result(Context, Refusal) {
  let limits = planner.Limits(input_tokens:, result_bytes:)
  let command = prepare.Command(turn_id:, limits:, summary:, exchanges:)
  case prepare.handle(store, command) {
    Ok(planner.Fits(messages:, tokens:)) ->
      Ok(Ready(list.map(messages, to_message), tokens))
    Ok(planner.Summarize(through:, source:, summary_tokens:, summary_bytes:)) ->
      Ok(Summarize(
        through,
        list.map(source, to_message),
        summary_tokens,
        summary_bytes,
      ))
    Ok(planner.TooLarge(tokens:, limit:)) -> Ok(TooLarge(tokens, limit))
    Error(prepare.Rejected(invalid)) -> Error(rejected(invalid))
    Error(prepare.CallsOpen) -> Error(CallsOpen)
    Error(prepare.TryAgain) -> Error(TryAgain)
    Error(prepare.Failed(detail:)) -> Error(Failed(detail))
  }
}

pub fn read_result(
  store: HistoryStore,
  turn_id turn_id: String,
  result result: Int,
  offset offset: Int,
  bytes bytes: Int,
) -> Result(Part, Refusal) {
  let command = read_result.Command(turn_id:, result:, offset:, bytes:)
  use refusal <- result.map_error(
    read_result.handle(store, command)
    |> result.map(fn(part) { Part(part.content, part.next, part.total_bytes) }),
  )
  case refusal {
    read_result.Rejected(invalid) -> rejected(invalid)
    read_result.UnknownResult -> UnknownResult
    read_result.TryAgain -> TryAgain
    read_result.Failed(detail:) -> Failed(detail)
  }
}

/// Caller locks the turn and rolls back on error.
pub fn add_text_part(
  tx: pog.Connection,
  turn_id turn_id: String,
  text text: String,
) -> Result(Int, Refusal) {
  show_text.add(
    fn(turn_id, text) { show_postgres.append(tx, turn_id, text) },
    turn_id:,
    text:,
  )
  |> result.map_error(text_refused)
}

/// Inclusive range; deleted temporary parts are absent.
pub fn text_parts(
  store: HistoryStore,
  turn_id turn_id: String,
  from from: Int,
  to to: Int,
) -> Result(List(TextPart), Refusal) {
  show_text.read(store, turn_id:, from:, to:)
  |> result.map(list.map(_, fn(part) { TextPart(part.number, part.text) }))
  |> result.map_error(text_refused)
}

fn text_refused(refusal: show_text.Refusal) -> Refusal {
  case refusal {
    show_text.Rejected(invalid) -> rejected(invalid)
    show_text.TryAgain -> TryAgain
    show_text.Failed(detail:) -> Failed(detail)
  }
}

fn to_domain_event(event: Event) -> domain.Event {
  case event {
    Said(System(text)) -> domain.Said(domain.System(text))
    Said(User(text)) -> domain.Said(domain.User(text))
    Said(ModelReply(text:, reasoning:, tool_calls:)) ->
      domain.Said(domain.ModelReply(
        text:,
        reasoning:,
        tool_calls: list.map(tool_calls, fn(call) {
          domain.ToolCall(call.id, call.name, call.arguments)
        }),
      ))
    Said(ToolResult(call_id:, content:)) ->
      domain.Said(domain.ToolResult(call_id:, content:))
    Compacted(Summarized(through:, summary:)) ->
      domain.Compacted(domain.Summarized(through:, summary:))
    Compacted(ResultRemoved(result:)) ->
      domain.Compacted(domain.ResultRemoved(result:))
    Compacted(ResultShortened(result:, bytes:)) ->
      domain.Compacted(domain.ResultShortened(result:, bytes:))
    Compacted(ResultRetold(result:, text:)) ->
      domain.Compacted(domain.ResultRetold(result:, text:))
    CallStarted(call_id:) -> domain.CallStarted(call_id:)
    CallHeld(call_id:) -> domain.CallHeld(call_id:)
  }
}

fn to_event(event: domain.Event) -> Event {
  case event {
    domain.Said(message) -> Said(to_message(message))
    domain.Compacted(domain.Summarized(through:, summary:)) ->
      Compacted(Summarized(through:, summary:))
    domain.Compacted(domain.ResultRemoved(result:)) ->
      Compacted(ResultRemoved(result:))
    domain.Compacted(domain.ResultShortened(result:, bytes:)) ->
      Compacted(ResultShortened(result:, bytes:))
    domain.Compacted(domain.ResultRetold(result:, text:)) ->
      Compacted(ResultRetold(result:, text:))
    domain.CallStarted(call_id:) -> CallStarted(call_id:)
    domain.CallHeld(call_id:) -> CallHeld(call_id:)
  }
}

fn to_message(message: domain.Message) -> Message {
  case message {
    domain.System(text) -> System(text)
    domain.User(text) -> User(text)
    domain.ModelReply(text:, reasoning:, tool_calls:) ->
      ModelReply(
        text:,
        reasoning:,
        tool_calls: list.map(tool_calls, fn(call) {
          ToolCall(call.id, call.name, call.arguments)
        }),
      )
    domain.ToolResult(call_id:, content:) -> ToolResult(call_id:, content:)
  }
}

fn rejected(invalid: domain.Invalid) -> Refusal {
  case invalid {
    domain.InvalidTurnId -> InvalidTurnId
    domain.InvalidRequestKey -> InvalidRequestKey
    domain.InvalidToolCall -> InvalidToolCall
    domain.EmptySummary -> EmptySummary
    domain.InvalidNumber -> InvalidNumber
    domain.EventTooLarge(limit:) -> EventTooLarge(limit)
    domain.EmptyText -> EmptyText
    domain.NullCharacter -> NullCharacter
  }
}

fn refused(refusal: domain.Refusal) -> Refusal {
  case refusal {
    domain.RequestKeyReused -> RequestKeyReused
    domain.CallsOpen -> CallsOpen
    domain.UnknownCall -> UnknownCall
    domain.CallStartedBefore -> CallStartedBefore
    domain.CallNotStarted -> CallNotStarted
    domain.UnsafeCut -> UnsafeCut
    domain.UnknownResult -> UnknownResult
  }
}
