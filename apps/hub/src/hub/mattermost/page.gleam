//// The page where a signed-in person links or unlinks their Mattermost account.

import gleam/http.{Post}
import gleam/list
import hub/pages
import hub/sign_in
import lustre/attribute as a
import lustre/element.{type Element}
import lustre/element/html as h
import mattermost
import people.{type Visit}
import wisp.{type Request, type Response}

pub fn handle(
  request: Request,
  store: mattermost.Store,
  visit: Visit,
) -> Response {
  case request.method {
    Post -> {
      use fields <- sign_in.form(request, visit.form_key)
      case list.key_find(fields, "action") {
        Ok("code") -> code(store, visit)
        Ok("unlink") -> unlink(store, visit)
        _ -> wisp.bad_request("Missing action")
      }
    }
    _ -> {
      use <- wisp.require_method(request, http.Get)
      page(visit, [], 200)
    }
  }
}

fn code(store: mattermost.Store, visit: Visit) -> Response {
  case mattermost.issue_code(store, visit.person.id) {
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
    Error(_) -> failed(visit)
  }
}

fn unlink(store: mattermost.Store, visit: Visit) -> Response {
  case mattermost.unlink(store, visit.person.id) {
    Ok(Nil) ->
      page(visit, [h.p([], [h.text("Your account is not linked now.")])], 200)
    Error(_) -> failed(visit)
  }
}

fn failed(visit: Visit) -> Response {
  wisp.log_warning("mattermost: the link was not changed")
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
