//// Server-rendered HTML. All untrusted strings are text nodes.

import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import hub/answer
import hub/approval_api
import hub/session_api.{type Priced}
import hub/steps_view.{type Shown}
import lustre/attribute as a
import lustre/element.{type Element}
import lustre/element/html as h
import mcp_hub
import people.{type Visit}
import questions
import sessions
import usage
import wisp.{type Response}

pub fn page(title: String, body: List(Element(Nil)), status: Int) -> Response {
  h.html([a.lang("en")], [
    h.head([], [
      h.meta([
        a.name("viewport"),
        a.attribute("content", "width=device-width, initial-scale=1"),
      ]),
      h.title([], title),
      h.link([a.rel("stylesheet"), a.href("/style.css")]),
    ]),
    h.body([], [h.main([], [h.h1([], [h.text(title)]), ..body])]),
  ])
  |> element.to_document_string
  |> wisp.html_response(status)
}

pub fn denied() -> Response {
  page("Sign in required", [h.a([a.href("/")], [h.text("Sign in")])], 401)
}

pub fn hidden(name: String, value: String) -> Element(Nil) {
  h.input([a.type_("hidden"), a.name(name), a.value(value)])
}

/// Why nobody got a session, in the words for the person.
pub type Failure {
  StartAgain
  ProviderRefused
  PersonDisabled
  NoAnswer
}

pub fn sign_in_failed(failure: Failure) -> Response {
  let #(text, status) = case failure {
    StartAgain -> #("This sign-in is no longer valid. Please start again.", 400)
    ProviderRefused -> #("Your company did not let you in.", 403)
    PersonDisabled -> #("An administrator has closed your access.", 403)
    NoAnswer -> #("Sign-in gives no answer now. Please try again soon.", 503)
  }
  page(
    "Not signed in",
    [h.p([], [h.text(text)]), h.a([a.href("/")], [h.text("Back")])],
    status,
  )
}

pub fn company_login() -> Response {
  page(
    "Kumoren",
    [
      h.a([a.href("/login/company")], [
        h.text("Sign in with your company account"),
      ]),
    ],
    200,
  )
}

fn sign_out(visit: Visit) -> Element(Nil) {
  h.form([a.method("post"), a.action("/logout")], [
    hidden("csrf", visit.form_key),
    h.text("Signed in as " <> visit.person.name <> " "),
    h.button([], [h.text("Sign out")]),
  ])
}

pub fn local_login(csrf: String) -> Response {
  page(
    "Kumoren",
    [
      h.form([a.method("post"), a.action("/login")], [
        hidden("csrf", csrf),
        h.label([], [
          h.text("Local access token "),
          h.input([a.type_("password"), a.name("token"), a.required(True)]),
        ]),
        h.button([], [h.text("Sign in")]),
      ]),
    ],
    200,
  )
}

fn form(csrf: String, id: String, key: String, action: String) -> Element(Nil) {
  h.form([a.method("post"), a.action("/ask")], [
    hidden("csrf", csrf),
    hidden("id", id),
    hidden("key", key),
    h.label([], [
      h.text("Question "),
      h.input([a.name("question"), a.required(True)]),
    ]),
    h.button([], [h.text(action)]),
  ])
}

pub fn question(
  visit: Visit,
  id: String,
  key: String,
  configured: String,
  mattermost: Bool,
) -> Response {
  let link = case mattermost {
    True -> h.p([], [h.a([a.href("/mattermost")], [h.text("Mattermost")])])
    False -> element.none()
  }
  page(
    "Ask a question",
    [
      h.p([], [h.text(configured)]),
      form(visit.form_key, id, key, "Ask"),
      link,
      h.p([], [h.a([a.href("/teams")], [h.text("Teams")])]),
      sign_out(visit),
    ],
    200,
  )
}

pub fn session(
  visit: Visit,
  id: String,
  key: String,
  shown: Shown,
  entries: List(Priced),
) -> Response {
  let total =
    list.fold(entries, usage.TurnCost(0, 0), fn(total, priced) {
      usage.TurnCost(
        total.settled_micro + priced.cost.settled_micro,
        total.held_micro + priced.cost.held_micro,
      )
    })
  page(
    "Conversation",
    list.append(list.map(entries, entry(_, visit, id, shown)), [
      h.p([], [h.text(shown.configured)]),
      steps_view.cost("Conversation total", total),
      form(visit.form_key, id, key, "Continue"),
      h.a([a.href("/")], [h.text("New conversation")]),
      sign_out(visit),
    ]),
    200,
  )
}

fn entry(
  priced: Priced,
  visit: Visit,
  name: String,
  shown: Shown,
) -> Element(Nil) {
  let body = case priced.entry.turn {
    None -> {
      let status = case priced.entry.correction_read {
        None -> "Queued — waiting for the previous turn."
        Some(False) -> "Pending correction — reload to check progress."
        Some(True) -> "Correction read."
      }
      [h.p([], [h.text(status)])]
    }
    Some(turn) -> {
      let state = case turn.state {
        sessions.Running -> [
          h.p([], [h.text("Running.")]),
          refresh(name),
          stop_button(visit, name, turn.turn_id),
        ]
        sessions.Waiting -> [
          h.p([], [h.text("Waiting for your answer.")]),
          case priced.card {
            Some(card) -> question_card(card, visit, name, turn.turn_id)
            None -> element.none()
          },
          case priced.question {
            Some(question) -> choice(question, visit, name)
            None -> element.none()
          },
          refresh(name),
          stop_button(visit, name, turn.turn_id),
        ]
        sessions.Stopping -> [h.p([], [h.text("Stopping.")]), refresh(name)]
        sessions.Stopped -> [h.p([], [h.text("Stopped.")])]
        sessions.Failed(code) -> [h.p([], [h.text("Failed: " <> code)])]
        sessions.Done(answer, draft) -> [
          h.h3([], [h.text("Done — answer")]),
          case answer.personal(answer) {
            Ok(text) -> h.pre([], [h.text(text)])
            Error(Nil) -> comparison(answer)
          },
          h.h3([], [h.text("Private draft")]),
          h.p([], [h.text(draft)]),
        ]
      }
      [
        steps_view.cost("Cost", priced.cost),
        steps_view.turn(shown, turn.turn_id, visit.person.id),
        ..state
      ]
    }
  }
  h.article([], [h.h2([], [h.text(priced.entry.text)]), ..body])
}

fn refresh(name: String) -> Element(Nil) {
  h.p([], [h.a([a.href("/session/" <> name)], [h.text("Refresh")])])
}

fn stop_button(visit: Visit, name: String, turn_id: String) -> Element(Nil) {
  let path = "/session/" <> name <> "/turns/" <> turn_id <> "/stop"
  h.form([a.method("post"), a.action(path)], [
    hidden("csrf", visit.form_key),
    h.button([], [h.text("Stop")]),
  ])
}

/// What the person allows or refuses, exactly as it would be sent.
fn question_card(
  card: approval_api.Card,
  visit: Visit,
  name: String,
  turn_id: String,
) -> Element(Nil) {
  let question = card.question
  let path =
    "/session/"
    <> name
    <> "/turns/"
    <> turn_id
    <> "/approvals/"
    <> question.request_id
  let choice = fn(decision, label) {
    h.form([a.method("post"), a.action(path)], [
      hidden("csrf", visit.form_key),
      hidden("decision", decision),
      hidden("action_digest", question.action_digest),
      h.button([], [h.text(label)]),
    ])
  }
  let warning = case card.earlier_unknown {
    True ->
      h.p([], [
        h.strong([], [
          h.text(
            "The outcome of an earlier call of this tool is unknown: it may have been sent.",
          ),
        ]),
      ])
    False -> element.none()
  }
  h.section([], [
    h.h3([], [h.text("Allow " <> question.tool <> "?")]),
    h.pre([], [h.text(question.arguments)]),
    h.p([], [h.text("Answer before " <> question.expires_at)]),
    warning,
    choice("approve", "Approve"),
    choice("deny", "Deny"),
  ])
}

/// A question of the agent: a button for each option, and own words.
fn choice(
  question: questions.Question,
  visit: Visit,
  name: String,
) -> Element(Nil) {
  let path =
    "/session/"
    <> name
    <> "/turns/"
    <> question.turn_id
    <> "/questions/"
    <> question.id
  let form = fn(fields) {
    h.form([a.method("post"), a.action(path)], [
      hidden("csrf", visit.form_key),
      ..fields
    ])
  }
  let button = fn(option) {
    form([hidden("answer", option), h.button([], [h.text(option)])])
  }
  let deadline =
    "Without an answer before "
    <> question.expires_at
    <> " the agent goes on with: "
    <> question.fallback
  h.section([], [
    h.h3([], [h.text("The agent asks")]),
    h.pre([], [h.text(question.text)]),
    element.fragment(list.map(question.options, button)),
    form([
      h.label([], [
        h.text("Your own answer "),
        h.input([a.name("answer"), a.required(True)]),
      ]),
      h.button([], [h.text("Answer")]),
    ]),
    h.p([], [h.text(deadline)]),
  ])
}

// A valid stored answer can have a different shape from the comparison
// engine's. Keep all of it visible even if it has no comparison fields.
fn comparison(value: String) -> Element(Nil) {
  let raw = h.pre([], [h.text(value)])
  case json.parse(value, comparison_decoder()) {
    Ok(rows) ->
      h.section([], [
        rows,
        h.details([], [h.summary([], [h.text("Full answer")]), raw]),
      ])
    Error(_) ->
      case answer.citations(value) {
        Ok(items) -> h.section([], [raw, sources(items)])
        Error(_) -> h.section([], [raw, h.text("Cannot read citations")])
      }
  }
}

fn comparison_decoder() -> decode.Decoder(Element(Nil)) {
  use changes <- decode.field("deltas", decode.list(change_decoder()))
  use totals <- decode.field("aggregates", decode.list(total_decoder()))
  decode.success(h.section([], [h.ul([], totals), h.ol([], changes)]))
}

fn total_decoder() -> decode.Decoder(Element(Nil)) {
  use name <- decode.field("name", decode.string)
  use before <- decode.field("value_a", decode.int)
  use after <- decode.field("value_b", decode.int)
  use difference <- decode.field("value", decode.int)
  decode.success(
    h.li([], [
      h.text(
        name
        <> ": "
        <> int.to_string(before)
        <> " → "
        <> int.to_string(after)
        <> " (change: "
        <> int.to_string(difference)
        <> ")",
      ),
    ]),
  )
}

fn change_decoder() -> decode.Decoder(Element(Nil)) {
  use store <- decode.field("store", decode.string)
  use field <- decode.field("field", decode.string)
  use kind <- decode.field("kind", decode.string)
  use items <- decode.then(answer.delta_decoder())
  decode.success(
    h.li([], [h.text(store <> " · " <> field <> ": " <> kind), sources(items)]),
  )
}

fn sources(items: List(mcp_hub.Citation)) -> Element(Nil) {
  h.ul(
    [],
    list.map(items, fn(item) {
      h.li([], [
        h.text(
          item.document
          <> " · "
          <> item.pointer
          <> " = "
          <> int.to_string(item.value),
        ),
      ])
    }),
  )
}
