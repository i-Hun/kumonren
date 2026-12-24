//// The pages of skills. Names, descriptions and files are text nodes: a skill
//// is text of a person, and nothing in it becomes part of the page.

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/pages
import hub/skills.{type Address}
import lustre/attribute as a
import lustre/element.{type Element}
import lustre/element/html as h
import people.{type Visit}
import registry
import skill_hub
import wisp.{type Response}

pub type Listed {
  Listed(skill: Address, note: String)
}

/// One version with its files and what the check says about them.
pub type Version {
  Shown(
    number: Int,
    sha256: String,
    files: List(skill_hub.File),
    findings: List(skill_hub.Finding),
  )
}

pub type Row {
  Row(number: Int, state: registry.State, in_use: Bool)
}

/// What a writer of the scope sees. `start` is the version that the next one
/// begins with, when there is no draft. `moves` goes back with a form that
/// moves the label.
pub type Owned {
  Owned(
    skill: Address,
    rows: List(Row),
    draft: Option(Version),
    review: Option(Version),
    used: Option(Version),
    start: Option(Version),
    next: Int,
    moves: Int,
    may_publish: Bool,
  )
}

pub fn path(skill: Address) -> String {
  "/skills/" <> skill.scope <> "/" <> skill.name
}

pub fn state_name(state: registry.State) -> String {
  case state {
    registry.Draft -> "draft"
    registry.InReview -> "in review"
    registry.Published -> "published"
    registry.Rejected -> "rejected"
  }
}

/// `scopes` are those in which the person may write a new skill.
pub fn index(
  visit: Visit,
  words: String,
  found: List(Listed),
  written: List(Listed),
  scopes: List(String),
) -> Response {
  let search =
    h.form([a.method("get"), a.action("/skills")], [
      h.label([], [
        h.text("Search "),
        h.input([a.name("words"), a.value(words)]),
      ]),
      h.button([], [h.text("Find")]),
    ])
  pages.page(
    "Skills",
    [
      search,
      h.h2([], [h.text("In use")]),
      listed(found, "No skill in use that you can see matches."),
      h.h2([], [h.text("Where you write")]),
      listed(written, "You have written no skill yet."),
      h.h2([], [h.text("New skill")]),
      new_skill(visit, scopes),
      home(),
    ],
    200,
  )
}

fn listed(skills: List(Listed), none: String) -> Element(Nil) {
  case skills {
    [] -> h.p([], [h.text(none)])
    _ ->
      h.ul(
        [],
        list.map(skills, fn(listed) {
          h.li([], [
            h.a([a.href(path(listed.skill))], [h.text(listed.skill.name)]),
            h.text(" (" <> owner(listed.skill.scope) <> ") — " <> listed.note),
          ])
        }),
      )
  }
}

fn owner(scope: String) -> String {
  case scope {
    "personal/" <> _ -> "personal"
    "team/" <> team -> "team " <> team
    _ -> scope
  }
}

const template =
  "---
name: the-same-name-as-above
description: What the skill does and when to use it.
---
"

fn new_skill(visit: Visit, scopes: List(String)) -> Element(Nil) {
  form(visit, "/skills", [
    h.label([], [
      h.text("Owner "),
      h.select(
        [a.name("scope")],
        list.map(scopes, fn(scope) { h.option([a.value(scope)], owner(scope)) }),
      ),
    ]),
    h.label([], [
      h.text(" Name (a-z, 0-9, hyphen) "),
      h.input([a.name("name"), a.required(True)]),
    ]),
    h.label([], [
      h.text("SKILL.md"),
      h.textarea([a.name("text"), a.attribute("rows", "10")], template),
    ]),
    h.button([], [h.text("Create draft")]),
  ])
}

/// For whoever uses the skill without writing it.
pub fn used(skill: Address, found: skill_hub.Skill) -> Response {
  pages.page(
    "Skill " <> found.name,
    [
      h.p([], [h.text(owner(skill.scope))]),
      h.p([], [h.text(found.description)]),
      h.h2([], [h.text("Version " <> int.to_string(found.version))]),
      ..list.append(list.map(found.files, file), [all()])
    ],
    200,
  )
}

pub fn owned(visit: Visit, shown: Owned) -> Response {
  let edit = case shown.draft, shown.start {
    Some(draft), _ -> draft_section(visit, shown.skill, draft)
    None, Some(start) ->
      section("Start version " <> int.to_string(shown.next), [
        editor(visit, shown.skill, shown.next, "", start.files),
      ])
    None, None -> element.none()
  }
  let review = case shown.review {
    Some(review) -> review_section(visit, shown, review)
    None -> element.none()
  }
  let used = case shown.used {
    Some(used) ->
      section(
        "In use: version " <> int.to_string(used.number),
        list.map(used.files, file),
      )
    None -> element.none()
  }
  pages.page(
    "Skill " <> shown.skill.name,
    [
      h.p([], [h.text(owner(shown.skill.scope))]),
      h.ul([], list.map(shown.rows, row(visit, shown, _))),
      review,
      edit,
      used,
      all(),
    ],
    200,
  )
}

fn section(title: String, body: List(Element(Nil))) -> Element(Nil) {
  h.section([], [h.h2([], [h.text(title)]), ..body])
}

fn row(visit: Visit, shown: Owned, row: Row) -> Element(Nil) {
  let note = case row.in_use {
    True -> ", in use"
    False -> ""
  }
  let offer = case shown.may_publish && !row.in_use, row.state {
    True, registry.Published ->
      button(visit, shown.skill, "use", row.number, "Use this version", [
        pages.hidden("moves", int.to_string(shown.moves)),
      ])
    _, _ -> element.none()
  }
  h.li([], [
    h.text(
      "Version "
      <> int.to_string(row.number)
      <> " — "
      <> state_name(row.state)
      <> note,
    ),
    offer,
  ])
}

fn draft_section(visit: Visit, skill: Address, draft: Version) -> Element(Nil) {
  section("Draft: version " <> int.to_string(draft.number), [
    findings(draft.findings),
    editor(visit, skill, draft.number, draft.sha256, draft.files),
    h.p([], [h.text("Review gets the saved text, so save your changes first.")]),
    button(visit, skill, "submit", draft.number, "Send to review", [
      pages.hidden("sha256", draft.sha256),
    ]),
  ])
}

fn review_section(visit: Visit, shown: Owned, review: Version) -> Element(Nil) {
  let digest = pages.hidden("sha256", review.sha256)
  let decide = case shown.may_publish {
    True -> [
      button(visit, shown.skill, "publish", review.number, "Publish and use", [
        digest,
        pages.hidden("moves", int.to_string(shown.moves)),
      ]),
      button(visit, shown.skill, "reject", review.number, "Reject", [digest]),
    ]
    False -> [h.p([], [h.text("A lead of the team publishes or rejects it.")])]
  }
  section(
    "In review: version " <> int.to_string(review.number),
    list.flatten([
      [findings(review.findings)],
      list.map(review.files, file),
      decide,
    ]),
  )
}

pub fn findings(findings: List(skill_hub.Finding)) -> Element(Nil) {
  case findings {
    [] -> element.none()
    _ ->
      h.div([], [
        h.p([], [h.text("The check does not let this text through:")]),
        h.ul([], list.map(findings, finding)),
      ])
  }
}

fn finding(finding: skill_hub.Finding) -> Element(Nil) {
  let skill_hub.Finding(file:, code:, detail:) = finding
  let words = string.replace(code, "_", " ")
  let file = case file {
    "" -> ""
    _ -> file <> ": "
  }
  let detail = case detail {
    "" -> ""
    _ -> " (" <> detail <> ")"
  }
  h.li([], [h.text(file <> words <> detail)])
}

pub fn file(file: skill_hub.File) -> Element(Nil) {
  h.div([], [
    h.p([], [h.text(file.path)]),
    h.pre([], [h.text(first_line(file.text))]),
  ])
}

/// A browser drops the first line break inside `pre` and `textarea`, so there
/// is one for it to drop. A file that begins with an empty line keeps it.
fn first_line(text: String) -> String {
  "\n" <> text
}

/// Every file as a path and a text, and one empty pair for a new file.
fn editor(
  visit: Visit,
  skill: Address,
  version: Int,
  seen: String,
  files: List(skill_hub.File),
) -> Element(Nil) {
  let pairs =
    list.append(files, [skill_hub.File("", "")])
    |> list.map(fn(file) {
      h.div([], [
        h.label([], [
          h.text("File "),
          h.input([a.name("path"), a.value(file.path)]),
        ]),
        h.textarea(
          [a.name("text"), a.attribute("rows", "10")],
          first_line(file.text),
        ),
      ])
    })
  form(
    visit,
    path(skill),
    list.append(
      [
        pages.hidden("action", "save"),
        pages.hidden("version", int.to_string(version)),
        pages.hidden("seen", seen),
        ..pairs
      ],
      [
        h.p([], [
          h.text("To remove a file, empty its name and its text."),
        ]),
        h.button([], [h.text("Save draft")]),
      ],
    ),
  )
}

fn button(
  visit: Visit,
  skill: Address,
  action: String,
  version: Int,
  label: String,
  fields: List(Element(Nil)),
) -> Element(Nil) {
  form(
    visit,
    path(skill),
    list.append(
      [
        pages.hidden("action", action),
        pages.hidden("version", int.to_string(version)),
        ..fields
      ],
      [h.button([], [h.text(label)])],
    ),
  )
}

fn form(visit: Visit, path: String, body: List(Element(Nil))) -> Element(Nil) {
  h.form([a.method("post"), a.action(path)], [
    pages.hidden("csrf", visit.form_key),
    ..body
  ])
}

pub fn all() -> Element(Nil) {
  h.p([], [h.a([a.href("/skills")], [h.text("All skills")])])
}

fn home() -> Element(Nil) {
  h.p([], [h.a([a.href("/")], [h.text("Home")])])
}
