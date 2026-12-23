//// Public entry of the skill module. Other packages import only this file.
////
//// A skill is a directory of text files with a `SKILL.md`. The registry keeps
//// its versions and labels; this module decides which text may become one. A
//// text that does not pass the check is neither reviewed nor published, and
//// `read_skill` gives only texts that passed it.
////
//// A skill is data: nothing here runs any part of it, and it gives no right.
////
//// `scopes` are the scopes in which the person may take this step, as in the
//// registry. History and labels of a skill are read and moved through the
//// registry with the record `Record(scope, registry.Skill, name)`.
////
//// A skill belongs to one scope. Its owner can let other scopes use it: they
//// find it and read the version under a label, and see neither drafts nor
//// history. When the owner takes that back, the skill is absent for them again.
////
//// The types are repeated in `skill_hub/domain`, because the slices need them
//// and cannot import this file.

import gleam/list
import gleam/option.{type Option}
import gleam/time/timestamp.{type Timestamp}
import pog
import registry
import skill_hub/adapters
import skill_hub/change_access/handler as change_access_handler
import skill_hub/change_state/handler as change_state_handler
import skill_hub/domain
import skill_hub/find_skills/handler as find_skills_handler
import skill_hub/inspect/handler as inspect_handler
import skill_hub/list_access/handler as list_access_handler
import skill_hub/ports
import skill_hub/read_skill/handler as read_skill_handler
import skill_hub/save_draft/handler as save_draft_handler

/// The path is relative to the skill, with `/` between its parts.
pub type File {
  File(path: String, text: String)
}

/// Something that keeps a text from being a skill. `file` is empty when it is
/// about the skill as a whole. `code` is one of the names in
/// `domain.describe`, `detail` the field, character or limit that it is about.
pub type Finding {
  Finding(file: String, code: String, detail: String)
}

/// One version in any state. Without findings it can be submitted.
pub type Inspection {
  Inspection(sha256: String, files: List(File), findings: List(Finding))
}

/// A published version that passed the check.
pub type Skill {
  Skill(
    name: String,
    description: String,
    version: Int,
    sha256: String,
    files: List(File),
  )
}

/// A skill in the list, without its files.
pub type Found {
  Found(
    scope: String,
    name: String,
    description: String,
    version: Int,
    sha256: String,
  )
}

/// Changes for one scope are numbered from 1, and the last one decides.
pub type AccessChange {
  AccessChange(
    with: String,
    number: Int,
    given: Bool,
    changed_by: String,
    changed_at: Timestamp,
  )
}

pub type Refusal {
  CheckFailed(findings: List(Finding))
  /// The label shows a version that was published past this module. A defect:
  /// nobody may use it.
  NeverChecked
  /// Somebody changed the access after the person saw it.
  AccessChanged
  /// The answer of the registry.
  Refused(registry.Refusal)
}

pub type Store =
  ports.Store(registry.Refusal)

pub fn postgres(db: pog.Connection) -> Store {
  adapters.postgres(db)
}

/// Starts the next version or changes the draft, by the rules of
/// `registry.save_draft`. Together the files take up to a megabyte, stored as
/// JSON; more is `Refused(registry.Invalid("body"))`.
pub fn save_draft(
  store: Store,
  scopes scopes: List(String),
  scope scope: String,
  name name: String,
  version version: Int,
  files files: List(File),
  seen seen: Option(String),
  person person: String,
) -> Result(registry.Outcome, Refusal) {
  save_draft_handler.handle(
    store,
    save_draft_handler.Command(
      skill: domain.Key(scopes:, scope:, name:),
      version:,
      files: list.map(files, fn(file) {
        domain.File(path: file.path, text: file.text)
      }),
      seen:,
      person:,
    ),
  )
  |> answer(outcome)
}

/// The files of one version and what the check says about them, for its owner.
pub fn inspect(
  store: Store,
  scopes scopes: List(String),
  scope scope: String,
  name name: String,
  version version: Int,
) -> Result(Inspection, Refusal) {
  inspect_handler.handle(
    store,
    inspect_handler.Command(skill: domain.Key(scopes:, scope:, name:), version:),
  )
  |> answer(fn(found) {
    Inspection(
      sha256: found.sha256,
      files: list.map(found.files, file),
      findings: list.map(found.findings, finding),
    )
  })
}

/// A step of `registry.change_state`. Submit and publish check the text first
/// and give `CheckFailed` with everything they found; the version stays where
/// it was. A version in review that fails can only be rejected.
pub fn change_state(
  store: Store,
  scopes scopes: List(String),
  scope scope: String,
  name name: String,
  version version: Int,
  sha256 sha256: String,
  step step: registry.Step,
  person person: String,
) -> Result(registry.Outcome, Refusal) {
  change_state_handler.handle(
    store,
    change_state_handler.Command(
      skill: domain.Key(scopes:, scope:, name:),
      version:,
      sha256:,
      step: case step {
        registry.Submit -> domain.Submit
        registry.Publish -> domain.Publish
        registry.Reject -> domain.Reject
      },
      person:,
    ),
  )
  |> answer(outcome)
}

/// The skill under a label, for whoever puts it to use: in one of `scopes`, or
/// shared with one of them.
pub fn read_skill(
  store: Store,
  scopes scopes: List(String),
  scope scope: String,
  name name: String,
  label label: String,
) -> Result(Skill, Refusal) {
  read_skill_handler.handle(
    store,
    read_skill_handler.Command(
      skill: domain.Key(scopes:, scope:, name:),
      label:,
    ),
  )
  |> answer(fn(skill) {
    Skill(
      name: skill.card.name,
      description: skill.card.description,
      version: skill.version,
      sha256: skill.sha256,
      files: list.map(skill.files, file),
    )
  })
}

/// The skills under a label that the person may use. `words` are looked for in
/// the name and the description, without regard to case; an empty text finds
/// all.
pub fn find_skills(
  store: Store,
  scopes scopes: List(String),
  label label: String,
  words words: String,
) -> Result(List(Found), Refusal) {
  find_skills_handler.handle(
    store,
    find_skills_handler.Command(scopes:, label:, words:),
  )
  |> answer(
    list.map(_, fn(found) {
      let #(domain.Listed(scope:, name:, version:, sha256:), card) = found
      Found(scope:, name:, description: card.description, version:, sha256:)
    }),
  )
}

/// Lets the scope `with` use the skill, or takes that back. `seen` is the
/// number of the last change for this scope that the person saw, 0 when there
/// was none: of two people who saw the same, the second gets `AccessChanged`.
///
/// Whether this person may share a skill of their scope is a right (issue #56)
/// and is not checked here.
pub fn change_access(
  store: Store,
  scopes scopes: List(String),
  scope scope: String,
  name name: String,
  with with: String,
  given given: Bool,
  seen seen: Int,
  person person: String,
) -> Result(registry.Outcome, Refusal) {
  change_access_handler.handle(
    store,
    change_access_handler.Command(
      skill: domain.Key(scopes:, scope:, name:),
      with:,
      given:,
      seen:,
      person:,
    ),
  )
  |> answer(outcome)
}

/// Every change of the access, by scope and number, for the owner.
pub fn list_access(
  store: Store,
  scopes scopes: List(String),
  scope scope: String,
  name name: String,
) -> Result(List(AccessChange), Refusal) {
  list_access_handler.handle(store, domain.Key(scopes:, scope:, name:))
  |> answer(
    list.map(_, fn(change) {
      let domain.AccessChange(with:, number:, given:, changed_by:, changed_at:) =
        change
      AccessChange(with:, number:, given:, changed_by:, changed_at:)
    }),
  )
}

fn file(file: domain.File) -> File {
  File(path: file.path, text: file.text)
}

fn finding(finding: domain.Finding) -> Finding {
  let #(code, detail) = domain.describe(finding.problem)
  Finding(file: finding.file, code:, detail:)
}

fn outcome(outcome: domain.Outcome) -> registry.Outcome {
  case outcome {
    domain.Done -> registry.Done
    domain.Repeated -> registry.Repeated
  }
}

fn answer(
  result: Result(a, domain.Refusal(registry.Refusal)),
  convert: fn(a) -> b,
) -> Result(b, Refusal) {
  case result {
    Ok(value) -> Ok(convert(value))
    Error(domain.CheckFailed(findings:)) ->
      Error(CheckFailed(list.map(findings, finding)))
    Error(domain.Invalid(field:)) -> Error(Refused(registry.Invalid(field:)))
    Error(domain.AccessChanged) -> Error(AccessChanged)
    Error(domain.TextChanged) -> Error(Refused(registry.TextChanged))
    Error(domain.NeverChecked) -> Error(NeverChecked)
    Error(domain.Refused(refusal)) -> Error(Refused(refusal))
  }
}
