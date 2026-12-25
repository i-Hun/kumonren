//// The page where a signed-in person links or unlinks their Mattermost account.

import gleam/http.{Post}
import gleam/list
import hub/context.{type Context}
import hub/mattermost/account
import hub/pages
import hub/sign_in
import lustre/attribute as a
import lustre/element.{type Element}
import lustre/element/html as h
import mattermost
import people.{type Visit}
import wisp.{type Request, type Response}

/// The caller has checked the session. A change needs the form key of `visit`.
pub fn handle(
  request: Request,
  context: Context,
  store: mattermost.Store,
  visit: Visit,
) -> Response {
  case request.method {
    Post -> {
      use fields <- sign_in.form(request, context, visit.form_key)
      case list.key_find(fields, "action") {
        Ok("code") -> code(context, store, visit)
        Ok("unlink") -> unlink(context, store, visit)
        _ -> wisp.bad_request("Missing action")
      }
    }
    _ -> {
      use <- wisp.require_method(request, http.Get)
      page(visit, [], 200)
    }
  }
}

fn code(context: Context, store: mattermost.Store, visit: Visit) -> Response {
  case account.code(context, store, visit.person) {
    Ok(code) ->
      page(
        visit,
        [
          h.p([], [
            h.text(
              "Send this to the bot in a direct message within 10 minutes:",
            ),
          ]),
          h.p([], [h.code([], [h.text("link " <> code)])]),
        ],
        200,
      )
    Error(account.NotChanged) -> failed(visit)
  }
}

fn unlink(context: Context, store: mattermost.Store, visit: Visit) -> Response {
  case account.unlink(context, store, visit.person) {
    Ok(Nil) ->
      page(visit, [h.p([], [h.text("Your account is not linked now.")])], 200)
    Error(account.NotChanged) -> failed(visit)
  }
}

fn failed(visit: Visit) -> Response {
  page(visit, [h.p([], [h.text("That did not work. Please try again.")])], 503)
}

fn page(visit: Visit, notice: List(Element(Nil)), status: Int) -> Response {
  let button = fn(action, label) {
    h.form([a.method("post"), a.action("/mattermost")], [
      pages.hidden("csrf", visit.form_key),
      pages.hidden("action", action),
      h.button([], [h.text(label)]),
    ])
  }
  pages.page(
    "Mattermost",
    list.append(notice, [
      button("code", "Get a link code"),
      button("unlink", "Unlink"),
      h.a([a.href("/")], [h.text("Back")]),
    ]),
    status,
  )
}
