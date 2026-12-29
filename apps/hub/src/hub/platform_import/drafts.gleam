//// The skills of the file. Each comes in as a draft, so the usual check and
//// review stand between it and any use.

import gleam/bool
import gleam/list
import gleam/option.{None}
import gleam/result
import gleam/string
import hub/platform_import/file
import hub/platform_import/part.{
  type Part, type People, type Reason, type Stopped, Part, Reason, Stopped,
}
import hub/platform_import/report.{LeftOut, Moved, Present}
import pog
import registry
import skill_hub

pub fn run(
  transaction: pog.Connection,
  file: file.File,
  known: People,
) -> Result(Part, Stopped) {
  use parts <- result.map(
    list.try_map(
      part.once(file.skills, fn(skill) {
        case skill.scope {
          file.Personal -> #(skill.scope, skill.name, skill.author)
          file.Company | file.Team(_) -> #(skill.scope, skill.name, "")
        }
      }),
      fn(record) {
        let #(skill, repeated) = record
        let out = fn(reason) {
          Part([part.entry(report.Skills, skill.name, LeftOut(reason))], [])
        }
        use <- bool.guard(repeated, Ok(out(part.twice)))
        case part.person(known, skill.author) {
          Error(Reason(reason)) -> Ok(out(reason))
          Ok(author) -> {
            use scope <- result.try(scope(transaction, skill.scope, author.id))
            case scope {
              Error(Reason(reason)) -> Ok(out(reason))
              Ok(scope) -> save(transaction, skill, scope, author.id)
            }
          }
        }
      },
    ),
  )
  part.join(parts)
}

fn scope(
  transaction: pog.Connection,
  scope: file.Scope,
  author: String,
) -> Result(Result(String, Reason), Stopped) {
  case scope {
    file.Company -> Ok(Ok("company"))
    file.Personal -> Ok(Ok("personal/" <> author))
    file.Team(name) -> {
      use exists <- result.map(part.scope_exists(transaction, "team/" <> name))
      case exists {
        True -> Ok("team/" <> name)
        False -> Error(part.no_team(name))
      }
    }
  }
}

/// Writes the draft, or finds it. A skill that is here with other text stays as
/// it is.
fn save(
  transaction: pog.Connection,
  skill: file.Skill,
  scope: String,
  person: String,
) -> Result(Part, Stopped) {
  let store = skill_hub.postgres(transaction)
  let entry = fn(fate) { part.entry(report.Skills, skill.name, fate) }
  let files =
    list.map(skill.files, fn(found) {
      skill_hub.File(path: found.path, text: found.text)
    })
  let inspect = fn() {
    skill_hub.inspect(
      store,
      scopes: [scope],
      scope:,
      name: skill.name,
      version: 1,
    )
  }
  case inspect() {
    Ok(found) ->
      case sorted(found.files) == sorted(files) {
        True -> Ok(Part([entry(Present)], findings(skill.name, found.findings)))
        False ->
          Ok(
            Part(
              [entry(LeftOut("a skill of this name is here with other text"))],
              [],
            ),
          )
      }
    Error(refusal) ->
      // Only an unknown skill is saved. Any other answer keeps it as it is.
      case refusal == skill_hub.Refused(registry.NotFound) {
        False ->
          unsaved(refusal) |> result.map(fn(why) { Part([entry(why)], []) })
        True ->
          case
            skill_hub.save_draft(
              store,
              scopes: [scope],
              scope:,
              name: skill.name,
              version: 1,
              files:,
              seen: None,
              person:,
            )
          {
            Ok(_) ->
              case inspect() {
                Ok(found) ->
                  Ok(Part([entry(Moved)], findings(skill.name, found.findings)))
                Error(refusal) -> Error(broken(refusal))
              }
            Error(refusal) ->
              unsaved(refusal) |> result.map(fn(why) { Part([entry(why)], []) })
          }
      }
  }
}

fn sorted(files: List(skill_hub.File)) -> List(skill_hub.File) {
  list.sort(files, fn(a, b) { string.compare(a.path, b.path) })
}

fn findings(name: String, findings: List(skill_hub.Finding)) -> List(String) {
  list.map(findings, fn(found) {
    "skill "
    <> part.quoted(name)
    <> " is a draft that cannot be submitted yet: "
    <> part.quoted(found.file)
    <> " "
    <> found.code
    <> " "
    <> part.quoted(found.detail)
  })
}

fn unsaved(refusal: skill_hub.Refusal) -> Result(report.Fate, Stopped) {
  case refusal {
    skill_hub.Refused(registry.Invalid(field:)) ->
      Ok(LeftOut("its " <> field <> " is not allowed"))
    skill_hub.Refused(registry.NotFound)
    | skill_hub.Refused(registry.DraftExists(_))
    | skill_hub.Refused(registry.ReviewBusy(_))
    | skill_hub.Refused(registry.VersionNotNext(_))
    | skill_hub.Refused(registry.WrongState(_))
    | skill_hub.Refused(registry.TextChanged) ->
      Ok(LeftOut("a skill of this name is here already"))
    skill_hub.Refused(registry.LabelMoved)
    | skill_hub.Refused(registry.TryAgain)
    | skill_hub.Refused(registry.Failed(_))
    | skill_hub.CheckFailed(_)
    | skill_hub.NeverChecked
    | skill_hub.AccessChanged
    | skill_hub.ProposalIdReused
    | skill_hub.AlreadyDecided -> Error(broken(refusal))
  }
}

fn broken(refusal: skill_hub.Refusal) -> Stopped {
  Stopped("skills: " <> string.inspect(refusal))
}
