//// Skills in the browser: find them, read them, write a version and take it
//// through review. The steps are in `hub/skills`; here are the routes and what
//// each page reads. A skill that a person may not use looks to them as if it
//// did not exist.

import gleam/bool
import gleam/http.{Get, Post}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/reply
import hub/sign_in
import hub/skills.{type Address, type Stop, Address, NotPutToUse, Rights, Skill}
import hub/skills_pages.{type Version, Listed, Owned, Row, Shown}
import hub/skills_problems
import people.{type Visit}
import registry
import rights
import skill_hub
import wisp.{type Request, type Response}

/// A skill takes up to a megabyte, and a form sends it percent-encoded.
const body_limit = 3_500_000

/// `path` is what follows `/skills`.
pub fn handle(request: Request, ctx: Context, path: List(String)) -> Response {
  use visit <- sign_in.require_visit(request, ctx)
  let request = wisp.set_max_body_size(request, body_limit)
  case path, request.method {
    [], Get -> index(request, ctx, visit)
    [], Post -> create(request, ctx, visit)
    [], _ -> wisp.method_not_allowed([Get, Post])
    _, _ ->
      case address(path), request.method {
        Ok(skill), Get -> show(ctx, visit, skill)
        Ok(skill), Post -> act(request, ctx, visit, skill)
        Ok(_), _ -> wisp.method_not_allowed([Get, Post])
        Error(Nil), _ -> skills_problems.page(skills_problems.not_found(), [])
      }
  }
}

fn address(path: List(String)) -> Result(Address, Nil) {
  case path {
    ["company", name] -> Ok(Address("company", name))
    ["team", team, name] -> Ok(Address("team/" <> team, name))
    ["personal", person, name] -> Ok(Address("personal/" <> person, name))
    _ -> Error(Nil)
  }
}

fn index(request: Request, ctx: Context, visit: Visit) -> Response {
  let words =
    wisp.get_query(request) |> list.key_find("words") |> result.unwrap("")
  let listed = {
    use use_in <- result.try(skills.scopes(ctx, visit.person.id, rights.Use))
    use write_in <- result.try(skills.scopes(ctx, visit.person.id, rights.Write))
    use found <- result.try(
      skill_hub.find_skills(
        skill_hub.postgres(ctx.db),
        scopes: use_in,
        label: skills.in_use,
        words:,
      )
      |> result.map_error(Skill),
    )
    use written <- result.map(
      registry.list_newest(
        registry.postgres(ctx.db),
        scopes: write_in,
        kind: registry.Skill,
      )
      |> skills.in_registry,
    )
    let found =
      list.map(found, fn(skill) {
        Listed(Address(skill.scope, skill.name), skill.description)
      })
    let written =
      list.map(written, fn(newest) {
        let #(record, version) = newest
        Listed(
          Address(record.scope, record.name),
          "version "
            <> int.to_string(version.number)
            <> ", "
            <> skills_pages.state_name(version.state),
        )
      })
    skills_pages.index(visit, words, found, written, write_in)
  }
  answer(listed)
}

fn create(request: Request, ctx: Context, visit: Visit) -> Response {
  use fields <- sign_in.form(request, visit.form_key)
  case
    list.key_find(fields, "scope"),
    list.key_find(fields, "name"),
    list.key_find(fields, "text")
  {
    Ok(scope), Ok(name), Ok(text) -> {
      let skill = Address(scope, name)
      let files = [skill_hub.File("SKILL.md", lines(text))]
      let saved = skills.save(ctx, visit.person.id, skill, 1, files, None)
      back_keeping(skill, saved, files)
    }
    _, _, _ -> wisp.bad_request("Missing scope, name or text")
  }
}

fn show(ctx: Context, visit: Visit, skill: Address) -> Response {
  case skills.may(ctx, visit.person.id, rights.Write, skill.scope) {
    Ok(Nil) -> read(owned(ctx, visit, skill))
    // Whoever only uses a skill sees the version in use and nothing else.
    Error(Rights(rights.NotFound)) | Error(Rights(rights.Denied)) ->
      read(used(ctx, visit, skill))
    Error(stop) -> refuse(stop, [])
  }
}

/// The skill may be shared with a scope of the person, so the module gets all
/// scopes in which they use skills.
fn used(ctx: Context, visit: Visit, skill: Address) -> Result(Response, Stop) {
  use use_in <- result.try(skills.scopes(ctx, visit.person.id, rights.Use))
  use found <- result.map(
    skill_hub.read_skill(
      skill_hub.postgres(ctx.db),
      scopes: use_in,
      scope: skill.scope,
      name: skill.name,
      label: skills.in_use,
    )
    |> result.map_error(Skill),
  )
  skills_pages.used(skill, found)
}

/// Everything for whoever writes in the scope of the skill.
fn owned(ctx: Context, visit: Visit, skill: Address) -> Result(Response, Stop) {
  let publishes = case
    skills.may(ctx, visit.person.id, rights.Publish, skill.scope)
  {
    Ok(Nil) -> Ok(True)
    Error(Rights(rights.Denied)) -> Ok(False)
    Error(stop) -> Error(stop)
  }
  use may_publish <- result.try(publishes)
  use history <- result.try(skills.history(ctx, skill))
  let used = skills.current(history)
  let open = fn(state) { newest_in(ctx, skill, history, state) }
  use draft <- result.try(open(registry.Draft))
  use review <- result.try(open(registry.InReview))
  use shown <- result.try(case used {
    Some(number) -> inspect(ctx, skill, number) |> result.map(Some)
    None -> Ok(None)
  })
  // Without a draft, the next version starts from the newest one.
  let last =
    list.fold(history.versions, 0, fn(last, version) {
      int.max(last, version.number)
    })
  use start <- result.map(case draft {
    Some(_) -> Ok(None)
    None -> inspect(ctx, skill, last) |> result.map(Some)
  })
  skills_pages.owned(
    visit,
    Owned(
      skill:,
      rows: list.map(history.versions, fn(version) {
        Row(version.number, version.state, used == Some(version.number))
      }),
      draft:,
      review:,
      used: shown,
      start:,
      next: last + 1,
      moves: skills.moves(history),
      may_publish:,
    ),
  )
}

fn newest_in(
  ctx: Context,
  skill: Address,
  history: registry.History,
  state: registry.State,
) -> Result(Option(Version), Stop) {
  let number =
    list.fold(history.versions, 0, fn(last, version) {
      case version.state == state {
        True -> int.max(last, version.number)
        False -> last
      }
    })
  case number {
    0 -> Ok(None)
    _ -> inspect(ctx, skill, number) |> result.map(Some)
  }
}

fn inspect(ctx: Context, skill: Address, number: Int) -> Result(Version, Stop) {
  skill_hub.inspect(
    skill_hub.postgres(ctx.db),
    scopes: [skill.scope],
    scope: skill.scope,
    name: skill.name,
    version: number,
  )
  |> result.map(fn(found) {
    Shown(number:, sha256: found.sha256, files: found.files, findings: {
      found.findings
    })
  })
  |> result.map_error(Skill)
}

fn act(
  request: Request,
  ctx: Context,
  visit: Visit,
  skill: Address,
) -> Response {
  use fields <- sign_in.form(request, visit.form_key)
  let field = fn(name) { list.key_find(fields, name) }
  let number = fn(name) { field(name) |> result.try(int.parse) }
  case field("action"), number("version") {
    Ok("save"), Ok(version) ->
      case files(fields), field("seen") {
        Ok(files), Ok(seen) -> {
          let seen = case seen {
            "" -> None
            _ -> Some(seen)
          }
          let saved =
            skills.save(ctx, visit.person.id, skill, version, files, seen)
          back_keeping(skill, saved, files)
        }
        _, _ -> wisp.bad_request("Missing or unpaired files")
      }
    Ok("submit"), Ok(version) ->
      step(ctx, visit, skill, version, field("sha256"), registry.Submit)
    Ok("reject"), Ok(version) ->
      step(ctx, visit, skill, version, field("sha256"), registry.Reject)
    Ok("publish"), Ok(version) ->
      case field("sha256"), number("moves") {
        Ok(sha256), Ok(seen) ->
          back(
            skill,
            skills.publish(ctx, visit.person.id, skill, version, sha256, seen),
          )
        _, _ -> wisp.bad_request("Missing digest or move")
      }
    Ok("use"), Ok(version) ->
      case number("moves") {
        Ok(seen) ->
          back(
            skill,
            skills.put_to_use(ctx, visit.person.id, skill, version, seen),
          )
        Error(Nil) -> wisp.bad_request("Missing move")
      }
    _, _ -> wisp.bad_request("Missing or unknown action or version")
  }
}

/// The form sends `path` and `text` once for each file. A pair that is empty
/// on both sides is left out, which is also how a file is removed.
fn files(fields: List(#(String, String))) -> Result(List(skill_hub.File), Nil) {
  let values = fn(wanted) {
    list.filter_map(fields, fn(field) {
      case field.0 == wanted {
        True -> Ok(field.1)
        False -> Error(Nil)
      }
    })
  }
  use pairs <- result.map(list.strict_zip(values("path"), values("text")))
  list.filter_map(pairs, fn(pair) {
    let #(path, text) = pair
    use <- bool.guard(when: path == "" && text == "", return: Error(Nil))
    Ok(skill_hub.File(path:, text: lines(text)))
  })
}

/// A browser ends the lines of a form with two characters.
fn lines(text: String) -> String {
  string.replace(text, "\r\n", "\n")
}

fn step(
  ctx: Context,
  visit: Visit,
  skill: Address,
  version: Int,
  sha256: Result(String, Nil),
  step: registry.Step,
) -> Response {
  case sha256 {
    Ok(sha256) ->
      back(
        skill,
        skills.change(ctx, visit.person.id, skill, version, sha256, step),
      )
    Error(Nil) -> wisp.bad_request("Missing digest")
  }
}

fn answer(result: Result(Response, Stop)) -> Response {
  case result {
    Ok(response) -> response
    Error(stop) -> refuse(stop, [])
  }
}

/// An address that no skill can have is one that is not there.
fn read(result: Result(Response, Stop)) -> Response {
  case result {
    Error(Skill(skill_hub.Refused(registry.Invalid(_)))) ->
      skills_problems.page(skills_problems.not_found(), [])
    _ -> answer(result)
  }
}

fn back(skill: Address, result: Result(a, Stop)) -> Response {
  back_keeping(skill, result, [])
}

/// `sent` are the files of the form, shown again when it is refused.
fn back_keeping(
  skill: Address,
  result: Result(a, Stop),
  sent: List(skill_hub.File),
) -> Response {
  case result {
    Ok(_) -> wisp.redirect(skills_pages.path(skill))
    Error(stop) -> refuse(stop, sent)
  }
}

fn refuse(stop: Stop, sent: List(skill_hub.File)) -> Response {
  let say = skills_problems.page(_, sent)
  case stop {
    // The same answer with and without a form, so it gives nothing away.
    Rights(rights.NotFound) | Rights(rights.Invalid(_)) ->
      skills_problems.page(skills_problems.not_found(), [])
    Rights(rights.Denied) -> say(skills_problems.denied())
    Rights(rights.TryAgain) -> say(skills_problems.no_answer())
    Rights(rights.Failed(detail:)) -> reply.defect("rights: " <> detail)
    Rights(rights.TeamExists)
    | Rights(rights.RoleChanged)
    | Rights(rights.LastAdministrator)
    | Rights(rights.AdministratorExists) ->
      reply.defect("skills: unexpected refusal of rights")
    Skill(skill_hub.CheckFailed(findings:)) ->
      say(skills_problems.check_failed(findings))
    Skill(skill_hub.NeverChecked) -> say(skills_problems.never_checked())
    Skill(skill_hub.Refused(registry.NotFound)) ->
      skills_problems.page(skills_problems.not_found(), [])
    Skill(skill_hub.Refused(refusal)) -> refused(refusal, sent)
    Skill(skill_hub.AccessChanged)
    | Skill(skill_hub.ProposalIdReused)
    | Skill(skill_hub.AlreadyDecided) ->
      reply.defect("skills: unexpected refusal")
    NotPutToUse(cause) -> {
      wisp.log_warning("skills: published, not used: " <> string.inspect(cause))
      say(skills_problems.published_not_used())
    }
  }
}

fn refused(refusal: registry.Refusal, sent: List(skill_hub.File)) -> Response {
  let say = skills_problems.page(_, sent)
  case refusal {
    registry.NotFound -> say(skills_problems.not_found())
    registry.Invalid(field:) -> say(skills_problems.invalid(field))
    registry.DraftExists(_)
    | registry.VersionNotNext(_)
    | registry.WrongState(_)
    | registry.TextChanged
    | registry.LabelMoved -> say(skills_problems.stale())
    registry.ReviewBusy(version:) -> say(skills_problems.review_busy(version))
    registry.TryAgain -> say(skills_problems.no_answer())
    registry.Failed(detail:) -> reply.defect("skills: " <> detail)
  }
}
