//// Words of the skill module. Pure: no database, clock, network or process.

import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gleam/time/timestamp.{type Timestamp}

/// One text file of a skill. The path is relative to the skill.
pub type File {
  File(path: String, text: String)
}

/// What a person or a model reads to choose a skill. A card exists only for a
/// text that passed the check.
pub type Card {
  /// `agent` says that the text is an agent of its people and not a skill.
  Card(name: String, description: String, agent: Bool)
}

/// The names of the images and sizes that agents can ask for.
pub type Offered {
  Offered(images: List(String), sizes: List(String))
}

/// How the agent should split work, not permission to do so.
pub type Delegation {
  Disabled
  Auto
  Prefer
  Orchestrator
}

/// What an agent works with. It has nothing that is not named here.
pub type Agent {
  Agent(
    /// Tools of the hub by name, and `server/tool` or `server/*` for those of
    /// MCP servers.
    tools: List(String),
    /// `scope/name`.
    skills: List(String),
    /// Hosts that the sandbox of the agent may reach, of those that it would
    /// have anyway. `None` when the agent does not narrow them.
    hosts: Option(List(String)),
    /// Names of an image and a size that the operator offers, for its sandbox.
    image: Option(String),
    size: Option(String),
    delegation: Delegation,
    instructions: String,
  )
}

/// The record of a skill and the scopes in which the person may act.
pub type Key {
  Key(scopes: List(String), scope: String, name: String)
}

/// A version as the registry stores it: all files in one text.
pub type Stored {
  Stored(version: Int, sha256: String, text: String)
}

/// The version under a label of one of many skills.
pub type Listed {
  Listed(scope: String, name: String, version: Int, sha256: String)
}

/// Whether another scope may use a skill.
pub type Grant {
  Given
  NotGiven
}

/// The owner gives another scope the use of a skill, or takes it back. Changes
/// for one scope are numbered from 1 without gaps, and the last one decides.
pub type AccessChange {
  AccessChange(
    with: String,
    number: Int,
    grant: Grant,
    changed_by: String,
    changed_at: Timestamp,
  )
}

/// What the last change of the access says.
pub type Access {
  Access(number: Int, grant: Grant, changed_by: String)
}

/// The owner said no, with the answer why not.
pub type Declined {
  Declined(answer: String)
}

/// What the owner of a skill said to a proposal: `Ok` with the number of the
/// draft that it became, or why not.
pub type Decided {
  Decided(result: Result(Int, Declined), by: String)
}

/// A change proposed from a scope to a skill that another scope owns.
pub type Proposal {
  Proposal(
    id: String,
    scope: String,
    name: String,
    from: String,
    /// The version that the proposal changes.
    base: Int,
    sha256: String,
    /// Why, in the words of the person who proposes it.
    note: String,
    proposed_by: String,
    proposed_at: Timestamp,
    /// `None` while it waits.
    decided: Option(Decided),
  )
}

/// The decision of a person who acts for one of `scopes`.
pub type NewDecision {
  NewDecision(
    scopes: List(String),
    id: String,
    result: Result(Int, Declined),
    person: String,
  )
}

/// What moves a version on: into review, out of it to everybody, or back.
pub type Step {
  Submit
  Publish
  Reject
}

/// A step that was written now, or was already written.
pub type Outcome {
  Done
  Repeated
}

/// One problem and the file that has it. `file` is empty when it is about the
/// skill as a whole.
pub type Finding {
  Finding(file: String, problem: Problem)
}

/// Why a text is not a skill.
pub type Problem {
  /// The text was not written by this module.
  NotASkill
  TooManyFiles(limit: Int)
  /// Only letters, digits, `.`, `-` and `_`; no hidden file, no dot in the name
  /// of a directory, no way out of the skill.
  BadPath
  /// Two paths are equal, at least on a disk that ignores case.
  PathTaken
  /// Not on the list of text formats: a script, a picture, a program.
  FormatNotAllowed
  /// The first line asks an interpreter to run the file.
  Script
  EmptyFile
  /// A person who reads the text does not see this character.
  HiddenCharacter(code: Int)
  /// There is neither a `SKILL.md` nor an `AGENT.md` at the top, or an
  /// `AGENT.md` holds only its fields.
  NoInstructions
  NoFrontMatter
  FrontMatterTooLong(limit: Int)
  /// Not YAML, or YAML with anchors, repeated keys or no keys.
  FrontMatterUnreadable
  FieldMissing(field: String)
  /// Not a text, or longer than allowed.
  FieldInvalid(field: String)
  /// The field means nothing here. `allowed-tools` is one of them: a skill
  /// gives no rights.
  FieldUnknown(field: String)
  /// The front matter names another skill.
  OtherName(name: String)
  /// An agent is one file, and nobody would read this one.
  BesideAgent
  /// The hub has no such tool.
  ToolUnknown(name: String)
  ImageUnknown(name: String)
  SizeUnknown(name: String)
  InstructionsTooLong(limit: Int)
}

/// `refusal` is the type of the store, so the rules do not depend on the
/// registry.
pub type Refusal(refusal) {
  /// A value refused before it reached a table. The field is named.
  Invalid(field: String)
  /// No such skill, version or proposal, or not for this person.
  NotFound
  /// Somebody changed the access after the person saw it.
  AccessChanged
  /// The id belongs to another proposal.
  ProposalIdReused
  /// Somebody decided about the proposal before.
  AlreadyDecided
  CheckFailed(findings: List(Finding))
  /// The text is not the one that the person saw.
  TextChanged
  /// A label shows a version that never passed the check: somebody published
  /// it past this module.
  NeverChecked
  /// The answer of the store, passed on as it is.
  Refused(refusal)
}

/// The problem as a code and the value that it is about.
pub fn describe(problem: Problem) -> #(String, String) {
  case problem {
    NotASkill -> #("not_a_skill", "")
    TooManyFiles(limit:) -> #("too_many_files", int.to_string(limit))
    BadPath -> #("bad_path", "")
    PathTaken -> #("path_taken", "")
    FormatNotAllowed -> #("format_not_allowed", "")
    Script -> #("script", "")
    EmptyFile -> #("empty_file", "")
    HiddenCharacter(code:) -> #("hidden_character", "U+" <> int.to_base16(code))
    NoInstructions -> #("no_instructions", "")
    NoFrontMatter -> #("no_front_matter", "")
    FrontMatterTooLong(limit:) -> #(
      "front_matter_too_long",
      int.to_string(limit),
    )
    FrontMatterUnreadable -> #("front_matter_unreadable", "")
    FieldMissing(field:) -> #("field_missing", field)
    FieldInvalid(field:) -> #("field_invalid", field)
    FieldUnknown(field:) -> #("field_unknown", field)
    OtherName(name:) -> #("other_name", name)
    BesideAgent -> #("beside_agent", "")
    ToolUnknown(name:) -> #("tool_unknown", name)
    ImageUnknown(name:) -> #("image_unknown", name)
    SizeUnknown(name:) -> #("size_unknown", name)
    InstructionsTooLong(limit:) -> #(
      "instructions_too_long",
      int.to_string(limit),
    )
  }
}

/// The first character that a person does not see.
pub fn hidden_character(text: String) -> Option(Int) {
  string.to_utf_codepoints(text)
  |> list.map(string.utf_codepoint_to_int)
  |> list.find(is_hidden)
  |> option.from_result
}

/// Characters that a model reads and a person does not see, and those that
/// show a line in another order than it is stored. The two joiners U+200C and
/// U+200D stay allowed: Persian, Hindi and many emoji need them.
fn is_hidden(code: Int) -> Bool {
  let within = fn(first: Int, last: Int) { code >= first && code <= last }
  case code {
    // Tab, line feed and carriage return.
    0x09 | 0x0A | 0x0D -> False
    0xAD | 0x180E | 0x200B | 0xFEFF -> True
    _ ->
      within(0x00, 0x1F)
      || within(0x7F, 0x9F)
      || within(0x200E, 0x200F)
      || within(0x2028, 0x202E)
      || within(0x2060, 0x206F)
      || within(0xFFF9, 0xFFFB)
      || within(0xE0000, 0xE0FFF)
  }
}

/// `seen` is the number of the last change that the person saw, 0 when there
/// was none: a late repeat must not give back what somebody took away since.
pub fn change_access(
  last: Option(Access),
  grant grant: Grant,
  seen seen: Int,
  person person: String,
) -> Result(Outcome, Refusal(refusal)) {
  let last = case last {
    Some(last) -> last
    None -> Access(number: 0, grant: NotGiven, changed_by: "")
  }
  let same = last.grant == grant
  // The same person sends the same change again after a lost answer.
  let repeated = last.number == seen + 1 && last.changed_by == person
  use <- bool.guard(
    when: same && { repeated || last.number == seen },
    return: Ok(Repeated),
  )
  case last.number == seen {
    True -> Ok(Done)
    False -> Error(AccessChanged)
  }
}

const identifier_limit = 128

const identifier_characters =
  "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.:/"

/// The rule of the registry for a scope or a person, for values that do not
/// reach it.
pub fn check_identifier(
  value: String,
  field: String,
) -> Result(Nil, Refusal(refusal)) {
  let characters = string.to_graphemes(value)
  case
    value != ""
    && list.length(characters) <= identifier_limit
    && list.all(characters, string.contains(identifier_characters, _))
  {
    True -> Ok(Nil)
    False -> Error(Invalid(field:))
  }
}

/// A decision is final. The same person may send the same one again after a
/// lost answer.
pub fn decide(
  last: Option(Decided),
  result result: Result(Int, Declined),
  person person: String,
) -> Result(Outcome, Refusal(refusal)) {
  case last {
    None -> Ok(Done)
    Some(last) if last.result == result && last.by == person -> Ok(Repeated)
    Some(_) -> Error(AlreadyDecided)
  }
}

/// The limit of the registry for one version, where a proposal ends up.
const body_byte_limit = 1_000_000

/// Whether the registry would take the files, all of them as one text.
pub fn check_size(body: String) -> Result(Nil, Refusal(refusal)) {
  case bit_array.byte_size(bit_array.from_string(body)) <= body_byte_limit {
    True -> Ok(Nil)
    False -> Error(Invalid(field: "files"))
  }
}

const sentence_limit = 2000

/// A short text of a person for another one: seen in full, or refused.
pub fn check_sentence(
  text: String,
  field: String,
) -> Result(Nil, Refusal(refusal)) {
  case
    string.trim(text) != ""
    && string.length(text) <= sentence_limit
    && hidden_character(text) == None
  {
    True -> Ok(Nil)
    False -> Error(Invalid(field:))
  }
}

/// SHA-256 in hex, as the registry writes it.
pub fn digest(body: String) -> String {
  crypto.hash(crypto.Sha256, bit_array.from_string(body))
  |> bit_array.base16_encode
  |> string.lowercase
}
