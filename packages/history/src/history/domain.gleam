//// Rules of the history of a turn. Pure: no database, clock, network, process.
////
//// The history holds every message of a turn in full and never changes. A
//// checkpoint is an event too: it says how the working copy of the model
//// differs from the messages before it.

import gleam/bool
import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import history/excerpt

/// Bytes of all texts of one event.
pub const event_byte_limit = 1_000_000

const id_limit = 64

const id_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"

/// `arguments` is JSON text as the model wrote it.
pub type ToolCall {
  ToolCall(id: String, name: String, arguments: String)
}

/// One message of the turn, in full.
pub type Message {
  System(text: String)
  User(text: String)
  /// `reasoning` is what the model thought before it answered, "" when it did
  /// not say. The next request has to give it back.
  ModelReply(text: String, reasoning: String, tool_calls: List(ToolCall))
  /// `image` is the name of the image that the result shows, never its bytes.
  /// It is a field and no mark in the text, so no file can pretend to be one.
  ToolResult(call_id: String, content: String, image: Option(String))
}

/// One change of the working copy. `result` is the number of a tool result.
pub type Checkpoint {
  /// The summary replaces every message after the opening ones and up to
  /// `through`.
  Summarized(through: Int, summary: String)
  ResultRemoved(result: Int)
  /// Only the beginning and the end stay, together at most `bytes`; the
  /// notice that says what was left out is added to them.
  ResultShortened(result: Int, bytes: Int)
  /// The result is replaced by this text, and a notice says so.
  ResultRetold(result: Int, text: String)
}

/// One line of the history.
pub type Event {
  Said(Message)
  Compacted(Checkpoint)
  /// The call is about to run. Without a result later, nobody knows whether it
  /// did. The model sees neither this mark nor the next one.
  CallStarted(call_id: String)
  /// The started call did nothing: it waits for a person and may start again.
  CallHeld(call_id: String)
}

/// An event and its number within the turn, from 1.
pub type Recorded {
  Recorded(sequence: Int, event: Event)
}

/// The first call of the replies among these events that has no result among
/// them. The events are the last reply and what followed it.
pub fn unanswered(events: List(Event)) -> Option(ToolCall) {
  let answered =
    list.filter_map(events, fn(event) {
      case event {
        Said(ToolResult(call_id:, ..)) -> Ok(call_id)
        Said(System(_))
        | Said(User(_))
        | Said(ModelReply(..))
        | Compacted(_)
        | CallStarted(_)
        | CallHeld(_) -> Error(Nil)
      }
    })
  list.flat_map(events, fn(event) {
    case event {
      Said(ModelReply(tool_calls:, ..)) -> tool_calls
      Said(System(_))
      | Said(User(_))
      | Said(ToolResult(..))
      | Compacted(_)
      | CallStarted(_)
      | CallHeld(_) -> []
    }
  })
  |> list.find(fn(call) { !list.contains(answered, call.id) })
  |> option.from_result
}

/// A piece of the text of a reply, numbered within its turn from 1.
pub type TextPart {
  TextPart(number: Int, text: String)
}

/// What is wrong with a value itself, whatever the turn holds.
pub type Invalid {
  InvalidTurnId
  InvalidRequestKey
  /// A call has no id or no name, or two calls of one reply share an id.
  InvalidToolCall
  EmptySummary
  /// A size, a limit or a position is out of range.
  InvalidNumber
  EventTooLarge(limit: Int)
  /// A part of a text has no text.
  EmptyText
  /// PostgreSQL cannot store the null character in a text.
  NullCharacter
}

/// The first event carries the replay input. Every event identifies its place
/// in the same request, even when it has no input of its own.
pub type Member {
  Member(key: String, position: Int, size: Int, replay: Option(String))
}

/// An event that passed every rule about itself.
pub opaque type Entry {
  Entry(
    turn_id: String,
    request_key: String,
    event: Event,
    member: Option(Member),
  )
}

/// An event that is recorded alone.
pub fn entry(
  turn_id turn_id: String,
  request_key request_key: String,
  event event: Event,
) -> Result(Entry, Invalid) {
  marked_entry(turn_id:, request_key:, event:, member: None)
}

/// The request key of one event of a batch. `index` counts from 0.
pub fn batch_event_key(request_key: String, index: Int) -> String {
  request_key <> "-" <> int.to_string(index + 1)
}

/// An event that belongs to a batch. Gives the first rule that it breaks.
pub fn marked_entry(
  turn_id turn_id: String,
  request_key request_key: String,
  event event: Event,
  member member: Option(Member),
) -> Result(Entry, Invalid) {
  use _ <- result.try(check_turn_id(turn_id))
  use <- bool.guard(!is_id(request_key), Error(InvalidRequestKey))
  use <- bool.guard(
    byte_size(event) > event_byte_limit,
    Error(EventTooLarge(event_byte_limit)),
  )
  use _ <- result.map(check_event(event))
  Entry(turn_id:, request_key:, event:, member:)
}

/// The place of the event in its batch, `None` when it was recorded alone.
pub fn member(entry: Entry) -> Option(Member) {
  entry.member
}

/// Checked: see `check_turn_id`.
pub fn turn_id(entry: Entry) -> String {
  entry.turn_id
}

/// What makes a repeat of the event known.
pub fn request_key(entry: Entry) -> String {
  entry.request_key
}

/// Checked by itself only. Whether it fits the turn, `decide` says.
pub fn event(entry: Entry) -> Event {
  entry.event
}

/// 1 to 64 letters, digits, `-` and `_`.
pub fn check_turn_id(turn_id: String) -> Result(Nil, Invalid) {
  case is_id(turn_id) {
    True -> Ok(Nil)
    False -> Error(InvalidTurnId)
  }
}

/// A part has at least one byte and no null character.
pub fn check_part_text(text: String) -> Result(Nil, Invalid) {
  use <- bool.guard(text == "", Error(EmptyText))
  use <- bool.guard(string.contains(text, "\u{0000}"), Error(NullCharacter))
  Ok(Nil)
}

fn check_event(event: Event) -> Result(Nil, Invalid) {
  let valid = fn(condition, invalid) {
    bool.guard(condition, Ok(Nil), fn() { Error(invalid) })
  }
  case event {
    Said(System(_)) | Said(User(_)) | Said(ToolResult(..)) -> Ok(Nil)
    Said(ModelReply(tool_calls:, ..)) -> {
      let ids = list.map(tool_calls, fn(call) { call.id })
      let named =
        list.all(tool_calls, fn(call) { call.id != "" && call.name != "" })
      valid(named && list.unique(ids) == ids, InvalidToolCall)
    }
    Compacted(Summarized(summary: text, ..))
    | Compacted(ResultRetold(text:, ..)) ->
      valid(string.trim(text) != "", EmptySummary)
    Compacted(ResultRemoved(_)) -> Ok(Nil)
    Compacted(ResultShortened(bytes:, ..)) -> valid(bytes > 0, InvalidNumber)
    CallStarted(call_id:) | CallHeld(call_id:) ->
      valid(call_id != "", InvalidToolCall)
  }
}

fn byte_size(event: Event) -> Int {
  case event {
    Said(message) -> message_bytes(message)
    Compacted(Summarized(summary: text, ..))
    | Compacted(ResultRetold(text:, ..)) -> excerpt.size(text)
    Compacted(ResultRemoved(_)) | Compacted(ResultShortened(..)) -> 0
    CallStarted(call_id:) | CallHeld(call_id:) -> excerpt.size(call_id)
  }
}

/// Bytes of all its texts, without the JSON around them.
pub fn message_bytes(message: Message) -> Int {
  case message {
    System(text) | User(text) -> excerpt.size(text)
    ToolResult(call_id:, content:, ..) ->
      excerpt.size(call_id) + excerpt.size(content)
    ModelReply(text:, reasoning:, tool_calls:) -> {
      let texts = excerpt.size(text) + excerpt.size(reasoning)
      list.fold(tool_calls, texts, fn(total, call) {
        total
        + excerpt.size(call.id)
        + excerpt.size(call.name)
        + excerpt.size(call.arguments)
      })
    }
  }
}

/// Why the history refused an event. Decided under the lock of the turn.
pub type Refusal {
  /// The request key was already used for another event.
  RequestKeyReused
  /// The last reply still waits for a tool result.
  CallsOpen
  /// No open call has this id: it was never made, or it has a result.
  UnknownCall
  /// The call has started, so it may have run: it must not start again.
  CallStartedBefore
  /// Only a started call can be held.
  CallNotStarted
  /// The summary would cut a call from its result, or hide what the model has
  /// not answered yet, or cover nothing new.
  UnsafeCut
  /// The working copy holds no tool result with this number.
  UnknownResult
}

/// What to do with an event under the lock of the turn.
pub type Decision {
  Write
  Replay(sequence: Int)
  Refuse(Refusal)
}

/// `same_key` is the event stored under the request key. `known` are the
/// events of the turn in order: all of them for a checkpoint, for a message
/// at least those from the last reply on.
pub fn decide(
  entry: Entry,
  same_key: Option(Recorded),
  known: List(Recorded),
) -> Decision {
  case same_key {
    Some(stored) if stored.event == entry.event -> Replay(stored.sequence)
    Some(_) -> Refuse(RequestKeyReused)
    None ->
      case admit(entry.event, known) {
        Ok(Nil) -> Write
        Error(refusal) -> Refuse(refusal)
      }
  }
}

fn admit(event: Event, known: List(Recorded)) -> Result(Nil, Refusal) {
  let require = fn(condition, refusal) {
    bool.guard(condition, Ok(Nil), fn() { Error(refusal) })
  }
  case event {
    Said(ToolResult(call_id:, ..)) ->
      require(list.contains(open_calls(known), call_id), UnknownCall)
    Said(System(_)) | Said(User(_)) | Said(ModelReply(..)) ->
      require(open_calls(known) == [], CallsOpen)
    CallStarted(call_id:) -> {
      use _ <- result.try(require(
        list.contains(open_calls(known), call_id),
        UnknownCall,
      ))
      require(!started(known, call_id), CallStartedBefore)
    }
    CallHeld(call_id:) -> {
      use _ <- result.try(require(
        list.contains(open_calls(known), call_id),
        UnknownCall,
      ))
      require(started(known, call_id), CallNotStarted)
    }
    Compacted(Summarized(through:, ..)) ->
      require(list.contains(safe_cuts(known), through), UnsafeCut)
    Compacted(ResultRemoved(result:))
    | Compacted(ResultShortened(result:, ..))
    | Compacted(ResultRetold(result:, ..)) ->
      require(
        result > summarized_through(known)
          && list.any(known, fn(recorded) {
          recorded.sequence == result && is_result(recorded.event)
        }),
        UnknownResult,
      )
  }
}

fn is_result(event: Event) -> Bool {
  case event {
    Said(ToolResult(..)) -> True
    Said(System(_))
    | Said(User(_))
    | Said(ModelReply(..))
    | Compacted(_)
    | CallStarted(_)
    | CallHeld(_) -> False
  }
}

/// Ids of the calls of the last reply that have no result yet.
pub fn open_calls(events: List(Recorded)) -> List(String) {
  list.fold(events, [], open_after)
}

fn open_after(open: List(String), recorded: Recorded) -> List(String) {
  case recorded.event {
    Said(ModelReply(tool_calls:, ..)) ->
      list.map(tool_calls, fn(call) { call.id })
    Said(ToolResult(call_id:, ..)) ->
      list.filter(open, fn(id) { id != call_id })
    Said(System(_))
    | Said(User(_))
    | Compacted(_)
    | CallStarted(_)
    | CallHeld(_) -> open
  }
}

/// From the last reply and its marks and results, in model order.
pub fn started_tools(events: List(#(Recorded, Int))) -> List(#(ToolCall, Int)) {
  case events {
    [#(Recorded(_, Said(ModelReply(tool_calls:, ..))), _), ..marks] -> {
      let running = started_calls(marks, fn(mark) { mark.0 })
      list.filter_map(tool_calls, fn(call) {
        use mark <- result.map(dict.get(running, call.id))
        #(call, mark.1)
      })
    }
    _ -> []
  }
}

fn started(events: List(Recorded), id: String) -> Bool {
  dict.has_key(started_calls(events, fn(recorded) { recorded }), id)
}

/// Keep the original mark: another tool finishing must not extend its deadline.
fn started_calls(
  events: List(a),
  recorded: fn(a) -> Recorded,
) -> Dict(String, a) {
  list.fold(events, dict.new(), fn(started, mark) {
    case recorded(mark).event {
      Said(ModelReply(..)) -> dict.new()
      CallStarted(call_id:) -> dict.insert(started, call_id, mark)
      CallHeld(call_id:) | Said(ToolResult(call_id:, ..)) ->
        dict.delete(started, call_id)
      Said(System(_)) | Said(User(_)) | Compacted(_) -> started
    }
  })
}

/// The last event that a summary already covers, or 0.
pub fn summarized_through(events: List(Recorded)) -> Int {
  list.fold(events, 0, fn(through, recorded) {
    case recorded.event {
      Compacted(Summarized(through: newer, ..)) -> newer
      Compacted(ResultRemoved(..))
      | Compacted(ResultShortened(..))
      | Compacted(ResultRetold(..))
      | Said(_)
      | CallStarted(_)
      | CallHeld(_) -> through
    }
  })
}

/// Where a new summary may end, in order: after a reply whose calls all have
/// results. The last reply and all that follows it stay, because the model has
/// not answered them yet.
pub fn safe_cuts(events: List(Recorded)) -> List(Int) {
  let covered = summarized_through(events)
  let last_reply =
    list.fold(events, 0, fn(last, recorded) {
      case recorded.event {
        Said(ModelReply(..)) -> recorded.sequence
        Said(System(_))
        | Said(User(_))
        | Said(ToolResult(..))
        | Compacted(_)
        | CallStarted(_)
        | CallHeld(_) -> last
      }
    })
  let #(_, cuts) =
    list.fold(events, #([], []), fn(state, recorded) {
      let #(open, cuts) = state
      let open = open_after(open, recorded)
      let ends = case recorded.event {
        Said(ModelReply(..)) | Said(ToolResult(..)) -> open == []
        Said(System(_))
        | Said(User(_))
        | Compacted(_)
        | CallStarted(_)
        | CallHeld(_) -> False
      }
      case
        ends && recorded.sequence > covered && recorded.sequence < last_reply
      {
        True -> #(open, [recorded.sequence, ..cuts])
        False -> #(open, cuts)
      }
    })
  list.reverse(cuts)
}

fn is_id(value: String) -> Bool {
  let characters = string.to_graphemes(value)
  let length = list.length(characters)
  length > 0
  && length <= id_limit
  && list.all(characters, string.contains(id_characters, _))
}
