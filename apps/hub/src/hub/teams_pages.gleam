//// The pages of team roles. All names are text nodes.

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/time/calendar
import gleam/time/timestamp.{type Timestamp}
import hub/pages
import lustre/attribute as a
import lustre/element.{type Element}
import lustre/element/html as h
import people.{type Visit}
import rights
import wisp.{type Response}

/// `seen` is the number of the last change of this person, for the form.
pub type Member {
  Member(id: String, name: String, role: rights.Role, seen: Int)
}

/// An active person without a role in the team.
pub type Candidate {
  Candidate(id: String, name: String, seen: Int)
}

/// A role that was given or changed. `role` is `None` when it was taken away.
pub type Change {
  Change(at: Timestamp, by: String, member: String, role: Option(rights.Role))
}

/// The teams that the person may manage, and a form for a new one if they may
/// create it.
pub fn index(visit: Visit, management: rights.Management) -> Response {
  let teams = case management.teams {
    [] -> h.p([], [h.text("There is no team whose roles you may change.")])
    teams ->
      h.ul(
        [],
        list.map(teams, fn(name) {
          h.li([], [h.a([a.href("/teams/" <> name)], [h.text(name)])])
        }),
      )
  }
  let create = case management.team_creation {
    rights.Permitted ->
      form(visit, "/teams", [
        h.label([], [
          h.text("New team (a-z, 0-9, hyphen) "),
          h.input([a.name("team"), a.required(True)]),
        ]),
        h.button([], [h.text("Create team")]),
      ])
    rights.NotPermitted -> element.none()
  }
  pages.page("Teams", [teams, create, home()], 200)
}

/// The caller has checked that the person manages the team.
pub fn team(
  visit: Visit,
  name: String,
  members: List(Member),
  candidates: List(Candidate),
  history: List(Change),
) -> Response {
  let path = "/teams/" <> name
  let listed = case members {
    [] -> h.p([], [h.text("No members yet.")])
    _ -> h.ul([], list.map(members, member(visit, path, _)))
  }
  pages.page(
    "Team " <> name,
    [
      h.h2([], [h.text("Members")]),
      listed,
      h.h2([], [h.text("Add a person")]),
      add(visit, path, candidates),
      h.h2([], [h.text("History")]),
      h.ol([], list.map(history, past)),
      h.a([a.href("/teams")], [h.text("All teams")]),
      home(),
    ],
    200,
  )
}

fn member(visit: Visit, path: String, member: Member) -> Element(Nil) {
  let target = pages.hidden("member", target(member.seen, member.id))
  h.li([], [
    h.text(member.name <> " — " <> role_name(member.role)),
    form(visit, path, [
      target,
      roles(member.role),
      h.button([], [h.text("Change role")]),
    ]),
    form(visit, path, [
      target,
      pages.hidden("role", "none"),
      h.button([], [h.text("Remove")]),
    ]),
  ])
}

fn add(
  visit: Visit,
  path: String,
  candidates: List(Candidate),
) -> Element(Nil) {
  case candidates {
    [] -> h.p([], [h.text("There is no other active person.")])
    _ ->
      form(visit, path, [
        h.label([], [
          h.text("Person "),
          h.select(
            [a.name("member")],
            list.map(candidates, fn(candidate) {
              h.option(
                [a.value(target(candidate.seen, candidate.id))],
                candidate.name,
              )
            }),
          ),
        ]),
        roles(rights.Member),
        h.button([], [h.text("Add")]),
      ])
  }
}

fn roles(current: rights.Role) -> Element(Nil) {
  h.label([], [
    h.text("Role "),
    h.select(
      [a.name("role")],
      list.map([rights.Member, rights.Lead], fn(role) {
        h.option(
          [a.value(role_name(role)), a.selected(role == current)],
          role_name(role),
        )
      }),
    ),
  ])
}

fn past(change: Change) -> Element(Nil) {
  let what = case change.role {
    Some(role) -> "made " <> change.member <> " a " <> role_name(role)
    None -> "removed " <> change.member
  }
  h.li([], [
    h.text(
      timestamp.to_rfc3339(change.at, calendar.utc_offset)
      <> " — "
      <> change.by
      <> " "
      <> what,
    ),
  ])
}

/// The value of the field `member`.
fn target(seen: Int, id: String) -> String {
  int.to_string(seen) <> ":" <> id
}

fn role_name(role: rights.Role) -> String {
  case role {
    rights.Member -> "member"
    rights.Lead -> "lead"
  }
}

fn form(visit: Visit, path: String, body: List(Element(Nil))) -> Element(Nil) {
  h.form([a.method("post"), a.action(path)], [
    pages.hidden("csrf", visit.form_key),
    ..body
  ])
}

fn home() -> Element(Nil) {
  h.p([], [h.a([a.href("/")], [h.text("Home")])])
}

fn problem(title: String, text: String, status: Int) -> Response {
  pages.page(
    title,
    [h.p([], [h.text(text)]), h.a([a.href("/teams")], [h.text("All teams")])],
    status,
  )
}

/// Also for a team that the person may not manage.
pub fn not_found() -> Response {
  problem("Not found", "There is no such team.", 404)
}

/// Two people changed the same role, and this one was later.
pub fn stale() -> Response {
  problem(
    "Nothing changed",
    "Somebody changed this role after you opened the page. Reload the team and try again.",
    409,
  )
}

/// The name of a new team is taken.
pub fn team_exists() -> Response {
  problem("Nothing changed", "There is a team with this name already.", 409)
}

/// `field` is the name of the value in the form.
pub fn invalid(field: String) -> Response {
  problem("Nothing changed", "This value is not valid: " <> field <> ".", 422)
}

/// A role goes only to a person who can use it.
pub fn not_active() -> Response {
  problem(
    "Nothing changed",
    "This person is unknown, disabled or has to sign in first.",
    422,
  )
}

/// The change may have been stored.
pub fn no_answer() -> Response {
  problem(
    "No answer",
    "The database gives no answer now. Reload the team to see what was stored.",
    503,
  )
}
