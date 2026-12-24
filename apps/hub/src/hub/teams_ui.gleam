//// Team roles in the browser. `packages/rights` alone decides who may see and
//// change them: these routes pass the signed-in person on as the actor. Whoever
//// may not manage a team gets the answer of a team that does not exist.
////
//// One local user is the administrator that the hub names at its start: they see
//// every team and may create one, and the only person to add is themself.

import audit
import egress
import gleam/bool
import gleam/dict
import gleam/http.{Get, Post}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/result
import gleam/string
import gleam/time/timestamp
import hub/context.{type Context}
import hub/hosts_ui
import hub/record
import hub/reply
import hub/sign_in
import hub/teams_pages.{Candidate, Change, Member}
import lustre/element.{type Element}
import people.{type Visit}
import rights
import storage
import wisp.{type Request, type Response}

/// Saves the list of hosts when the form is about it, else goes on.
fn on_hosts(
  ctx: Context,
  visit: Visit,
  fields: List(#(String, String)),
  scope: String,
  path: String,
  next: fn() -> Response,
) -> Response {
  case hosts_ui.asked(fields) {
    Ok(text) -> hosts_ui.save(ctx, visit, scope, text, path)
    Error(Nil) -> next()
  }
}

/// Why a change of a role was not made.
type Unchanged {
  Rights(rights.Refusal)
  People(people.Refusal)
  /// Unknown, disabled or has to sign in first.
  NotActive
  Database(storage.Failure)
}

/// `path` is what follows `/teams`.
pub fn handle(request: Request, ctx: Context, path: List(String)) -> Response {
  use visit <- sign_in.require_visit(request, ctx)
  case path, request.method {
    [], Get -> index(ctx, visit)
    [], Post -> create(request, ctx, visit)
    [name], Get -> team(ctx, visit, name)
    [name], Post -> change(request, ctx, visit, name)
    [], _ | [_], _ -> wisp.method_not_allowed([Get, Post])
    _, _ -> wisp.not_found()
  }
}

fn index(ctx: Context, visit: Visit) -> Response {
  case rights.management(rights.postgres(ctx.db), person: visit.person.id) {
    Ok(management) -> {
      let hosts = case management.creates_teams {
        True -> hosts_ui.section(ctx, visit, egress.company)
        False -> element.none()
      }
      teams_pages.index(visit, management, hosts)
    }
    Error(refusal) -> refuse(refusal)
  }
}

fn create(request: Request, ctx: Context, visit: Visit) -> Response {
  use fields <- sign_in.form(request, ctx, visit.form_key)
  use <- on_hosts(ctx, visit, fields, egress.company, "/teams")
  case list.key_find(fields, "team") {
    Error(Nil) -> wisp.bad_request("Missing team")
    Ok(name) ->
      case
        rights.create_team(
          rights.postgres(ctx.db),
          team: name,
          person: visit.person.id,
        )
      {
        Ok(_) -> wisp.redirect("/teams/" <> name)
        Error(refusal) -> refuse(refusal)
      }
  }
}

fn team(ctx: Context, visit: Visit, name: String) -> Response {
  // The roles come first: nobody's name is read for whoever may not see them.
  case
    rights.list_roles(
      rights.postgres(ctx.db),
      scope: "team/" <> name,
      person: visit.person.id,
    )
  {
    Error(refusal) -> {
      record_refusal(ctx, visit, "team.read", refusal)
      refuse(refusal)
    }
    Ok(changes) -> {
      // The page is given only when the entry is written.
      let entry = entry(visit, "team.read", "team/" <> name, audit.Allowed)
      case ctx.record(entry), people.everybody(ctx.people) {
        Ok(Nil), Ok(everybody) -> {
          let hosts = hosts_ui.section(ctx, visit, "team/" <> name)
          show(visit, name, changes, everybody, hosts)
        }
        Ok(Nil), Error(refusal) -> refuse_people(refusal)
        Error(failure), _ -> {
          wisp.log_error("access not recorded: " <> string.inspect(failure))
          teams_pages.no_answer()
        }
      }
    }
  }
}

/// The name in the path is the text of the caller and is not kept.
fn record_refusal(
  ctx: Context,
  visit: Visit,
  action: String,
  refusal: rights.Refusal,
) -> Nil {
  case refusal {
    rights.NotFound | rights.Denied | rights.Invalid(_) ->
      record.keep(ctx, entry(visit, action, "team", audit.Denied))
    rights.TeamExists
    | rights.RoleChanged
    | rights.LastAdministrator
    | rights.AdministratorExists
    | rights.TryAgain
    | rights.Failed(_) -> Nil
  }
}

fn entry(
  visit: Visit,
  action: String,
  target: String,
  outcome: audit.Outcome,
) -> audit.Action {
  record.action(audit.Person(visit.person.id), None, action, target, outcome)
}

fn show(
  visit: Visit,
  name: String,
  changes: List(rights.RoleChange),
  everybody: List(people.Listed),
  hosts: Element(Nil),
) -> Response {
  let names =
    everybody
    |> list.map(fn(listed) { #(listed.person.id, label(listed.person)) })
    |> dict.from_list
  let called = fn(id) { dict.get(names, id) |> result.unwrap(id) }
  // The changes come by member and number, so the last one of a member stays.
  let last =
    changes
    |> list.map(fn(change) { #(change.member, change) })
    |> dict.from_list
  let members =
    dict.values(last)
    |> list.filter_map(fn(change) {
      case change.role {
        Some(role) ->
          Ok(Member(
            id: change.member,
            name: called(change.member),
            role:,
            seen: change.number,
          ))
        None -> Error(Nil)
      }
    })
    |> list.sort(fn(a, b) { string.compare(a.name, b.name) })
  let candidates =
    list.filter_map(everybody, fn(listed) {
      let id = listed.person.id
      let #(seen, role) = case dict.get(last, id) {
        Ok(change) -> #(change.number, change.role)
        Error(Nil) -> #(0, None)
      }
      case listed.status == people.Active && role == None {
        True -> Ok(Candidate(id:, name: called(id), seen:))
        False -> Error(Nil)
      }
    })
  let history =
    changes
    |> list.sort(fn(a, b) {
      timestamp.compare(a.changed_at, b.changed_at)
      |> order.break_tie(int.compare(a.number, b.number))
    })
    |> list.map(fn(change) {
      Change(
        at: change.changed_at,
        by: called(change.changed_by),
        member: called(change.member),
        role: change.role,
      )
    })
  teams_pages.team(visit, name, members, candidates, history, hosts)
}

/// People choose their names, and two may choose the same one.
fn label(person: people.Person) -> String {
  person.name <> " (" <> string.slice(person.id, 0, 8) <> ")"
}

fn change(
  request: Request,
  ctx: Context,
  visit: Visit,
  name: String,
) -> Response {
  use fields <- sign_in.form(request, ctx, visit.form_key)
  use <- on_hosts(ctx, visit, fields, "team/" <> name, "/teams/" <> name)
  case target(fields), role(fields) {
    Ok(#(seen, member)), Ok(role) ->
      case apply(ctx, visit, name, member, role, seen) {
        Ok(Nil) -> wisp.redirect("/teams/" <> name)
        Error(Rights(refusal)) -> {
          // The change ran in the transaction of this request, which is gone.
          record_refusal(ctx, visit, "role.changed", refusal)
          refuse(refusal)
        }
        Error(People(refusal)) -> refuse_people(refusal)
        Error(NotActive) -> teams_pages.not_active()
        Error(Database(storage.Unavailable)) -> teams_pages.no_answer()
        Error(Database(storage.Constraint(_) as failure))
        | Error(Database(storage.Defect(_) as failure)) ->
          reply.defect("teams: " <> string.inspect(failure))
      }
    _, _ -> wisp.bad_request("Missing or invalid person or role")
  }
}

/// The field `member` is `SEEN:ID`: the number of the last change of this person
/// that the page showed, and who it is.
fn target(fields: List(#(String, String))) -> Result(#(Int, String), Nil) {
  use value <- result.try(list.key_find(fields, "member"))
  use #(seen, member) <- result.try(string.split_once(value, ":"))
  use seen <- result.map(int.parse(seen))
  #(seen, member)
}

fn role(fields: List(#(String, String))) -> Result(Option(rights.Role), Nil) {
  case list.key_find(fields, "role") {
    Ok("member") -> Ok(Some(rights.Member))
    Ok("lead") -> Ok(Some(rights.Lead))
    Ok("none") -> Ok(None)
    _ -> Error(Nil)
  }
}

/// The change and the check of the person in one transaction. The check comes
/// second: the change holds the lock that `disable` needs to take roles away, so
/// whoever is shut out meanwhile is seen here or loses the role afterwards.
fn apply(
  ctx: Context,
  visit: Visit,
  name: String,
  member: String,
  role: Option(rights.Role),
  seen: Int,
) -> Result(Nil, Unchanged) {
  use tx <- storage.transaction(ctx.db, on_failure: Database)
  use _ <- result.try(
    rights.change_role(
      rights.in_transaction(tx),
      scope: "team/" <> name,
      member:,
      role:,
      seen:,
      person: visit.person.id,
    )
    |> result.map_error(Rights),
  )
  // A role may be taken away from anybody.
  use <- bool.guard(when: role == None, return: Ok(Nil))
  use active <- result.try(
    people.is_active(people.in_transaction(tx), person_id: member)
    |> result.map_error(People),
  )
  case active {
    True -> Ok(Nil)
    False -> Error(NotActive)
  }
}

fn refuse(refusal: rights.Refusal) -> Response {
  case refusal {
    rights.NotFound | rights.Denied -> teams_pages.not_found()
    rights.Invalid(field:) -> teams_pages.invalid(field)
    rights.TeamExists -> teams_pages.team_exists()
    rights.RoleChanged -> teams_pages.stale()
    rights.TryAgain -> teams_pages.no_answer()
    rights.LastAdministrator | rights.AdministratorExists ->
      reply.defect("teams: unexpected refusal")
    rights.Failed(detail:) -> reply.defect("rights: " <> detail)
  }
}

fn refuse_people(refusal: people.Refusal) -> Response {
  case refusal {
    people.TryAgain(detail:) -> {
      wisp.log_warning("teams without an answer about people: " <> detail)
      teams_pages.no_answer()
    }
    people.NotSignedIn
    | people.AttemptRefused
    | people.ProviderRefused(_)
    | people.PersonDisabled
    | people.UnknownPerson
    | people.LocalUser
    | people.Failed(_) -> reply.defect("people: " <> string.inspect(refusal))
  }
}
