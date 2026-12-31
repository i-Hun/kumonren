//// Thread destinations and the post of a card to one: success and each error.

import gleam/http.{Delete, Get, Post}
import gleam/json
import gleam/list
import gleam/string
import hub/api_session_support.{type Browser}
import hub/company_people
import hub/context.{type Context}
import hub/openapi.{type Operation}
import hub/openapi_broken as broken
import hub/openapi_calls
import hub/support
import hub/team_board_support as board
import hub/thread_destination_support.{type Setup} as chat
import mattermost
import people
import wisp.{type Request}
import wisp/simulate

pub fn thread_operation(of: Operation) -> Nil {
  use setup <- chat.with_setup
  let team = setup.world.team
  let id = chat.destination(setup, "root1")
  let root = "/api/v1/thread-destinations"
  case of.method, of.path {
    Get, _ -> {
      let request = call(Get, root <> "?team=" <> team)
      calls(of, setup, request, 200, fn() {
        [openapi_calls.expect(setup.context, of, 403, call(Get, root))]
      })
    }
    Post, "/api/v1/thread-destinations" -> {
      let request =
        call(Post, root)
        |> with([
          #("channel", json.string(setup.room)),
          #("thread", json.string("root2")),
          #("team", json.string(team)),
        ])
      let denied = openapi_calls.expect(setup.context, of, 403, request)
      use <- company_people.local_administrator(
        setup.context.database,
        setup.world.admin,
      )
      calls(of, setup, request, 200, fn() {
        [
          denied,
          openapi_calls.expect(
            setup.context,
            of,
            422,
            call(Post, root) |> with([]),
          ),
          ..broken_bodies(of, setup.context, request)
        ]
      })
    }
    Delete, _ -> {
      let request = call(Delete, root <> "/" <> id)
      let denied = openapi_calls.expect(setup.context, of, 403, request)
      use <- company_people.local_administrator(
        setup.context.database,
        setup.world.admin,
      )
      calls(of, setup, request, 204, fn() {
        [
          denied,
          openapi_calls.expect(
            setup.context,
            of,
            404,
            call(Delete, root <> "/missing"),
          ),
        ]
      })
    }
    _, _ -> card(of, setup, id)
  }
}

fn card(of: Operation, setup: Setup, id: String) -> Nil {
  let world = setup.world
  let task = board.added(world, "Call the bank", people.local_user.id)
  let assert #(200, _) = board.act(world, task, "start", board.at(0))
  let assert #(200, _) =
    board.act(world, task, "finish", [
      #("result", json.string("Done")),
      ..board.at(1)
    ])
  let path = fn(task) { board.board_path(world.team) <> "/" <> task }
  let posting = fn(task, destination, files) {
    call(Post, path(task) <> "/thread")
    |> with([
      #("destination", json.string(destination)),
      #("files", json.array(files, json.string)),
    ])
  }
  let request = posting(task, id, [])
  let failing = chat.with_chat(setup, fn(_) { Error(mattermost.refused(500)) })
  calls(of, setup, request, 200, fn() {
    [
      openapi_calls.expect(
        setup.context,
        of,
        404,
        posting(task, id, ["missing"]),
      ),
      openapi_calls.expect(setup.context, of, 409, posting(task, "missing", [])),
      openapi_calls.expect(failing.context, of, 502, request),
      openapi_calls.expect(
        setup.context,
        of,
        422,
        call(Post, path(task) <> "/thread") |> with([]),
      ),
      ..broken_bodies(of, setup.context, request)
    ]
  })
}

/// The success, the failures that every operation has, and its own.
fn calls(
  of: Operation,
  setup: Setup,
  request: Request,
  done: Int,
  others: fn() -> List(#(Int, String)),
) -> Nil {
  let context = setup.context
  let browser = api_session_support.sign_in(context)
  let from_browser = with_session(request, browser)
  use away <- broken.database_away(context)
  let unavailable = openapi_calls.expect(away, of, 503, request)
  use defect <- broken.database_defect(context)
  let failed = openapi_calls.expect(defect, of, 500, from_browser)
  let unsigned =
    openapi_calls.expect(context, of, 401, openapi_calls.without_token(request))
  let form_key = case of.method {
    Get -> []
    _ -> [
      openapi_calls.expect(
        context,
        of,
        403,
        api_session_support.without_form_key(context, request),
      ),
    ]
  }
  let answers = others()
  openapi_calls.covered(of, [
    unavailable,
    failed,
    unsigned,
    openapi_calls.expect(context, of, done, request),
    ..list.append(form_key, answers)
  ])
}

fn broken_bodies(
  of: Operation,
  context: Context,
  good: Request,
) -> List(#(Int, String)) {
  [
    openapi_calls.expect(context, of, 400, openapi_calls.raw(good, "{")),
    openapi_calls.expect(context, of, 415, simulate.string_body(good, "Hello")),
    openapi_calls.expect(
      context,
      of,
      413,
      openapi_calls.raw(good, string.repeat(" ", 200_001)),
    ),
  ]
}

fn call(method: http.Method, path: String) -> Request {
  simulate.request(method, path)
  |> simulate.header("authorization", "Bearer " <> support.access_token)
}

fn with(request: Request, body: List(#(String, json.Json))) -> Request {
  simulate.json_body(request, json.object(body))
}

fn with_session(request: Request, browser: Browser) -> Request {
  api_session_support.with_cookie(request, browser.cookie)
  |> api_session_support.with_key(browser.form_key)
}
