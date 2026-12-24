//// Rules of the registry. Pure: no database, clock, network or process.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/time/timestamp.{type Timestamp}

const id_limit = 128

const text_byte_limit = 1_000_000

const id_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.:/"

/// One record and the scopes in which the caller may act. A record outside of
/// them does not exist for the caller. Only `target` can build one.
pub opaque type Target {
  Target(scope: String, kind: Kind, name: String, scopes: List(String))
}

/// The text of a version with its digest. Only `text` can build one.
pub opaque type Text {
  Text(body: String, sha256: String)
}

pub type Kind {
  Skill
  McpServer
  AgentProfile
}

pub type State {
  Draft
  InReview
  Published
  Rejected
}

/// A step of a version after its text is ready.
pub type Step {
  Submit
  Publish
  Reject
}

pub type Version {
  Version(
    number: Int,
    state: State,
    sha256: String,
    /// Who saved the text.
    author: String,
    /// Who made the last step.
    changed_by: String,
    changed_at: Timestamp,
  )
}

/// One move of a label. Moves of a label are numbered from 1 without gaps.
pub type Move {
  Move(
    label: String,
    number: Int,
    version: Int,
    moved_by: String,
    moved_at: Timestamp,
  )
}

/// Where a label points now.
pub type Place {
  Place(move: Int, version: Int, moved_by: String)
}

pub type History {
  History(versions: List(Version), moves: List(Move))
}

/// The version under a label of one of many records.
pub type Listed {
  Listed(scope: String, name: String, version: Version)
}

pub type Selector {
  Numbered(Int)
  Labelled(String)
}

pub type Outcome {
  Done
  Repeated
}

pub type Refusal {
  /// A value refused before it reached a table. The field is named.
  Invalid(field: String)
  /// There is no such record, version or label, or the caller may not see it.
  NotFound
  DraftExists(version: Int)
  ReviewBusy(version: Int)
  VersionNotNext(next: Int)
  WrongState(state: State)
  TextChanged
  LabelMoved
}

pub fn target(
  scopes scopes: List(String),
  scope scope: String,
  kind kind: Kind,
  name name: String,
) -> Result(Target, Refusal) {
  use _ <- result.try(list.try_each(scopes, check_identifier(_, "scopes")))
  use _ <- result.try(check_identifier(scope, "scope"))
  use _ <- result.map(check_identifier(name, "name"))
  Target(scope:, kind:, name:, scopes:)
}

pub fn scope(target: Target) -> String {
  target.scope
}

pub fn kind(target: Target) -> Kind {
  target.kind
}

pub fn name(target: Target) -> String {
  target.name
}

pub fn scopes(target: Target) -> List(String) {
  target.scopes
}

/// An identifier is 1..128 characters from `A-Za-z0-9-_.:/`.
pub fn check_identifier(value: String, field: String) -> Result(Nil, Refusal) {
  let characters = string.to_graphemes(value)
  let length = list.length(characters)
  case
    length > 0
    && length <= id_limit
    && list.all(characters, string.contains(id_characters, _))
  {
    True -> Ok(Nil)
    False -> Error(Invalid(field:))
  }
}

pub fn check_number(value: Int, field: String) -> Result(Nil, Refusal) {
  // The column is an integer of PostgreSQL.
  case value >= 1 && value <= 2_000_000_000 {
    True -> Ok(Nil)
    False -> Error(Invalid(field:))
  }
}

pub fn check_selector(selector: Selector) -> Result(Nil, Refusal) {
  case selector {
    Numbered(number) -> check_number(number, "version")
    Labelled(label) -> check_identifier(label, "label")
  }
}

pub fn text(body: String) -> Result(Text, Refusal) {
  let bytes = bit_array.from_string(body)
  // PostgreSQL cannot store the zero character in a text.
  use <- bool.guard(
    when: body == ""
      || bit_array.byte_size(bytes) > text_byte_limit
      || string.contains(body, "\u{0000}"),
    return: Error(Invalid(field: "body")),
  )
  let sha256 =
    crypto.hash(crypto.Sha256, bytes)
    |> bit_array.base16_encode
    |> string.lowercase
  Ok(Text(body:, sha256:))
}

pub fn body(text: Text) -> String {
  text.body
}

pub fn sha256(text: Text) -> String {
  text.sha256
}

/// What saving a draft has to write.
pub type Save {
  Start
  Replace
  Keep
}

/// `seen` is the digest of the draft that the person changed, `None` when they
/// start a version. A draft that somebody else changed meanwhile stays.
pub fn save(
  versions: List(Version),
  number number: Int,
  text text: Text,
  seen seen: Option(String),
) -> Result(Save, Refusal) {
  case find(versions, number), seen {
    Ok(version), _ if version.state != Draft -> Error(WrongState(version.state))
    Ok(version), _ if version.sha256 == text.sha256 -> Ok(Keep)
    Ok(version), Some(seen) if version.sha256 == seen -> Ok(Replace)
    Ok(_), Some(_) -> Error(TextChanged)
    Ok(version), None -> Error(DraftExists(version.number))
    Error(UnknownVersion(_)), Some(_) -> Error(NotFound)
    Error(UnknownVersion(_)), None -> start(versions, number)
  }
}

fn start(versions: List(Version), number: Int) -> Result(Save, Refusal) {
  use _ <- result.try(free(versions, Draft, DraftExists))
  let next = list.fold(versions, 0, fn(last, v) { int.max(last, v.number) }) + 1
  case number == next {
    True -> Ok(Start)
    False -> Error(VersionNotNext(next))
  }
}

/// The states between which a step goes.
pub fn transition(step: Step) -> #(State, State) {
  case step {
    Submit -> #(Draft, InReview)
    Publish -> #(InReview, Published)
    Reject -> #(InReview, Rejected)
  }
}

/// `sha256` names the text that the person or the check saw. Published and
/// rejected are final.
pub fn advance(
  versions: List(Version),
  number number: Int,
  sha256 sha256: String,
  step step: Step,
) -> Result(Outcome, Refusal) {
  use version <- result.try(
    find(versions, number) |> result.replace_error(NotFound),
  )
  use <- bool.guard(when: version.sha256 != sha256, return: Error(TextChanged))
  let #(from, to) = transition(step)
  use <- bool.guard(when: version.state == to, return: Ok(Repeated))
  use <- bool.guard(
    when: version.state != from,
    return: Error(WrongState(version.state)),
  )
  case step {
    Submit -> free(versions, InReview, ReviewBusy) |> result.replace(Done)
    Publish | Reject -> Ok(Done)
  }
}

/// `seen` is the number of the last move that the person saw, 0 for a new
/// label. Of two people who saw the same place, only the first moves it.
pub fn move(
  versions: List(Version),
  place: Option(Place),
  version version: Int,
  seen seen: Int,
  person person: String,
) -> Result(Outcome, Refusal) {
  use found <- result.try(
    find(versions, version) |> result.replace_error(NotFound),
  )
  use <- bool.guard(
    when: found.state != Published,
    return: Error(WrongState(found.state)),
  )
  let last = case place {
    Some(place) -> place.move
    None -> 0
  }
  case place {
    // The same person sends the same move again after a lost answer.
    Some(place) if place.move == seen + 1 ->
      case place.version == version && place.moved_by == person {
        True -> Ok(Repeated)
        False -> Error(LabelMoved)
      }
    Some(place) if place.move == seen && place.version == version -> Ok(Repeated)
    _ if last == seen -> Ok(Done)
    _ -> Error(LabelMoved)
  }
}

pub fn kind_to_text(kind: Kind) -> String {
  case kind {
    Skill -> "skill"
    McpServer -> "mcp_server"
    AgentProfile -> "agent_profile"
  }
}

pub fn state_to_text(state: State) -> String {
  case state {
    Draft -> "draft"
    InReview -> "in_review"
    Published -> "published"
    Rejected -> "rejected"
  }
}

/// A stored text that names no state.
pub type UnknownState {
  UnknownState(text: String)
}

pub fn state_from_text(text: String) -> Result(State, UnknownState) {
  case text {
    "draft" -> Ok(Draft)
    "in_review" -> Ok(InReview)
    "published" -> Ok(Published)
    "rejected" -> Ok(Rejected)
    _ -> Error(UnknownState(text))
  }
}

/// The record has no version with this number.
type UnknownVersion {
  UnknownVersion(number: Int)
}

fn find(
  versions: List(Version),
  number: Int,
) -> Result(Version, UnknownVersion) {
  list.find(versions, fn(version) { version.number == number })
  |> result.replace_error(UnknownVersion(number))
}

/// At most one version of a record is in this state.
fn free(
  versions: List(Version),
  state: State,
  taken: fn(Int) -> Refusal,
) -> Result(Nil, Refusal) {
  case list.find(versions, fn(version) { version.state == state }) {
    Ok(version) -> Error(taken(version.number))
    Error(Nil) -> Ok(Nil)
  }
}
