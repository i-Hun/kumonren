//// The page where a person of a company decides whether Kumonren may work for them
//// while no browser of theirs is open.

import gleam/http.{Get, Post}
import gleam/list
import gleam/string
import hub/context.{type Context}
import hub/pages
import hub/sign_in
import lustre/attribute as a
import lustre/element.{type Element}
import lustre/element/html as h
import people.{type Visit}
import wisp.{type Request, type Response}

pub fn handle(request: Request, ctx: Context, visit: Visit) -> Response {
  let background = people.background(ctx.people, ctx.company)
  let person = visit.person.id
  case request.method {
    Post -> {
      use fields <- sign_in.form(request, ctx, visit.form_key)
      case list.key_find(fields, "action") {
        Ok("withdraw") -> changed(background.withdraw_grant(person))
        Ok("allow") -> changed(background.allow_grant(person))
        _ -> wisp.bad_request("Missing action")
      }
    }
    _ -> {
      use <- wisp.require_method(request, Get)
      case background.grant(person) {
        Ok(grant) -> page(describe(visit, grant), 200)
        Error(refusal) -> failed(refusal)
      }
    }
  }
}

fn changed(outcome: Result(Nil, people.Refusal)) -> Response {
  case outcome {
    Ok(Nil) -> wisp.redirect("/background")
    Error(refusal) -> failed(refusal)
  }
}

fn failed(refusal: people.Refusal) -> Response {
  wisp.log_warning("background grant: " <> string.inspect(refusal))
  page([paragraph("That did not work. Please try again.")], 503)
}

/// The module `people` writes each change to the action log.
fn describe(visit: Visit, grant: people.Grant) -> List(Element(Nil)) {
  let button = fn(action, label) {
    h.form([a.method("post"), a.action("/background")], [
      pages.hidden("csrf", visit.form_key),
      pages.hidden("action", action),
      h.button([], [h.text(label)]),
    ])
  }
  case grant {
    people.Given -> [
      paragraph("Kumonren may work for you while you are away."),
      paragraph(
        "For this it keeps a token of your company sign-in, encrypted. It uses"
        <> " the token only to ask whether your account is still open.",
      ),
      button("withdraw", "Withdraw"),
    ]
    people.Withdrawn -> [
      paragraph(
        "You took back the permission to work while you are away. Kumonren keeps"
        <> " no token of your company sign-in and will not ask for one.",
      ),
      button("allow", "Allow"),
    ]
    people.Absent -> [
      paragraph(
        "Kumonren cannot start work for you while you are away. If you allow it,"
        <> " it keeps a token of your company sign-in, encrypted, to ask whether"
        <> " your account is still open.",
      ),
      h.p([], [
        h.a([a.href("/login/background")], [
          h.text("Let Kumonren work while I am away"),
        ]),
      ]),
      button("withdraw", "Do not ask at sign-in"),
    ]
  }
}

fn paragraph(text: String) -> Element(Nil) {
  h.p([], [h.text(text)])
}

fn page(body: List(Element(Nil)), status: Int) -> Response {
  pages.page(
    "Work while you are away",
    list.append(body, [h.a([a.href("/")], [h.text("Back")])]),
    status,
  )
}
