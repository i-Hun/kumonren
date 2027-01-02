//// The hub delivers the built web interface under `/app`, through the router.

import gleam/bit_array
import gleam/crypto
import gleam/dict
import gleam/http.{Get, Post}
import gleam/http/request
import gleam/http/response
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/config
import hub/context.{type Context, Context}
import hub/router
import hub/support
import hub/web_ui
import simplifile
import wisp.{type Response}
import wisp/simulate

const module_script = "import '/app/_nuxt/entry.js'"

const config_script = "window.__NUXT__={}\nwindow.__NUXT__.config={}"

fn index() -> String {
  "<!DOCTYPE html><html><head>"
  <> "<script type=\"module\" src=\"/app/_nuxt/entry.js\" crossorigin></script>"
  <> "<script>"
  <> config_script
  <> "</script><script type=\"module\">"
  <> module_script
  <> "</script><script type=\"application/json\" id=\"data\">[1]</script>"
  <> "</head><body></body></html>"
}

/// A built interface beside a file that must never be served.
fn built() -> String {
  let root = "/tmp/" <> support.fresh("kumonren-web-ui")
  let directory = root <> "/public"
  let assert Ok(Nil) = simplifile.create_directory_all(directory <> "/_nuxt")
  let write = fn(name, body) {
    let assert Ok(Nil) = simplifile.write(directory <> "/" <> name, body)
    Nil
  }
  write("index.html", index())
  write("_nuxt/entry.js", "export {}")
  write("_nuxt/entry.css", "body{}")
  write("robots.txt", "User-agent: *")
  write(".env", "hidden")
  write("_nuxt/.env", "hidden")
  let assert Ok(Nil) = simplifile.write(root <> "/secret.txt", "secret")
  directory
}

fn hub(directory: String) -> Context {
  let assert Ok(ui) = web_ui.load(directory)
  let context =
    support.without_database(support.access_token, fn(_, _, _, _) {
      panic as "no message is sent here"
    })
  Context(..context, web_ui: Some(ui))
}

fn get(context: Context, path: String) -> Response {
  router.handle(simulate.request(Get, path), context)
}

fn header(response: Response, name: String) -> String {
  let assert Ok(value) = response.get_header(response, name)
  value
}

fn hash(script: String) -> String {
  "'sha256-"
  <> bit_array.base64_encode(crypto.hash(crypto.Sha256, <<script:utf8>>), True)
  <> "'"
}

pub fn the_page_and_its_deep_links_are_the_index_test() -> Nil {
  let context = hub(built())
  use path <- list.each([
    "/app", "/app/", "/app/index.html", "/app/skills", "/app/boards/a%20b",
  ])
  let page = get(context, path)
  assert page.status == 200
  assert simulate.read_body(page) == index()
  assert header(page, "content-type") == "text/html; charset=utf-8"
  assert header(page, "cache-control") == "no-store"
}

pub fn the_policy_allows_the_inline_scripts_of_the_index_by_hash_test() -> Nil {
  let page = get(hub(built()), "/app/")
  assert header(page, "content-security-policy")
    == "default-src 'none'; script-src 'self' "
    <> hash(config_script)
    <> " "
    <> hash(module_script)
    <> "; style-src 'self'; img-src 'self' data:; media-src blob:; "
    <> "font-src 'self'; connect-src 'self'; base-uri 'none'; form-action 'self'; "
    <> "frame-ancestors 'none'"
}

pub fn assets_are_served_with_their_types_test() -> Nil {
  let context = hub(built())
  let script = get(context, "/app/_nuxt/entry.js")
  assert script.status == 200
  assert simulate.read_body(script) == "export {}"
  assert header(script, "content-type") == "text/javascript; charset=utf-8"
  assert header(script, "cache-control")
    == "public, max-age=31536000, immutable"
  let style = get(context, "/app/_nuxt/entry.css")
  assert header(style, "content-type") == "text/css; charset=utf-8"
  let other = get(context, "/app/robots.txt")
  assert header(other, "content-type") == "text/plain; charset=utf-8"
  assert header(other, "cache-control") == "no-cache"
}

pub fn a_missing_asset_is_not_the_index_test() -> Nil {
  let context = hub(built())
  use path <- list.each([
    "/app/_nuxt/gone.js", "/app/_nuxt/gone", "/app/_nuxt", "/app/favicon.ico",
  ])
  let missing = get(context, path)
  assert missing.status == 404
  assert header(missing, "cache-control") == "no-store"
}

pub fn no_address_reaches_outside_the_directory_test() -> Nil {
  let directory = built()
  let context = hub(directory)
  use path <- list.each([
    "/app/../secret.txt",
    "/app/%2e%2e/secret.txt",
    "/app/%2E%2E/secret.txt",
    "/app/.%2e/secret.txt",
    "/app/..%2fsecret.txt",
    "/app/%2e%2e%2fsecret.txt",
    "/app/..%5csecret.txt",
    "/app/_nuxt/../../secret.txt",
    "/app/_nuxt/%2e%2e/%2e%2e/secret.txt",
    "/app//" <> directory <> "/../secret.txt",
    "/app/%2f" <> directory <> "/index.html",
  ])
  let answer = get(context, path)
  assert !string.contains(simulate.read_body(answer), "secret\n")
  assert simulate.read_body(answer) != "secret"
}

pub fn a_hidden_file_of_the_directory_is_not_served_test() -> Nil {
  let context = hub(built())
  use path <- list.each(["/app/.env", "/app/_nuxt/.env"])
  let answer = get(context, path)
  assert answer.status == 404
  assert simulate.read_body(answer) != "hidden"
}

pub fn every_answer_carries_the_security_headers_test() -> Nil {
  let context = hub(built())
  let post = router.handle(simulate.request(Post, "/app/"), context)
  assert post.status == 405
  let answers = [
    get(context, "/app/"),
    get(context, "/app/_nuxt/entry.js"),
    get(context, "/app/_nuxt/gone.js"),
    post,
  ]
  use answer <- list.each(answers)
  assert header(answer, "x-content-type-options") == "nosniff"
  assert header(answer, "referrer-policy") == "no-referrer"
  let policy = header(answer, "content-security-policy")
  assert string.starts_with(policy, "default-src 'none'; script-src 'self'")
  assert !string.contains(policy, "unsafe-")
}

pub fn bookmarks_lead_to_the_same_screen_without_carrying_a_query_test() -> Nil {
  let context = hub(built())
  use #(old, new) <- list.each([
    #("/", "/app/"),
    #("/session/month-1", "/app/c/month-1"),
    #("/teams", "/app/teams"),
    #("/mattermost", "/app/mattermost"),
    #("/background", "/app/background"),
  ])
  let redirect = get(context, old <> "?to=https://other.example")
  assert redirect.status == 303
  assert header(redirect, "location") == new
  assert simulate.read_body(get(context, new)) == index()
  assert router.handle(simulate.request(Post, old), context).status == 405
}

pub fn team_destinations_forward_to_the_spa_with_their_query_test() -> Nil {
  let context = hub(built())
  use path <- list.each([
    "/teams/ops",
    "/teams/ops/conversations",
    "/teams/ops/conversations/new",
    "/teams/ops/conversations/c/month-1",
    "/teams/ops/board",
    "/teams/ops/board/task-1",
    "/teams/ops/agents",
    "/teams/ops/agents/agent-1",
    "/teams/ops/agents/agent-1/propose",
    "/teams/ops/agents/agent-1/versions/1",
    "/teams/ops/skills",
    "/teams/ops/skills/skill-1",
    "/teams/ops/skills/skill-1/propose",
    "/teams/ops/skills/skill-1/versions/1",
    "/teams/ops/wiki",
    "/teams/ops/wiki/page-1",
    "/teams/ops/schedules",
    "/teams/ops/spend",
    "/teams/ops/members",
    "/t/ops/month-1",
  ])
  let query = "?q=a%2Fb&tab=recent"
  let redirect = get(context, path <> query)
  assert redirect.status == 303
  assert header(redirect, "location") == "/app" <> path <> query
  assert simulate.read_body(get(context, "/app" <> path)) == index()
  assert get(context, "/teams/ops/unknown").status == 404
  assert get(context, "/teams/ops/skills/skill-1/unknown").status == 404
}

pub fn the_old_forms_and_their_stylesheet_are_gone_test() -> Nil {
  let context = hub(built())
  assert get(context, "/style.css").status == 404
  assert get(context, "/login/accounts").status == 404
  use path <- list.each([
    "/login", "/logout", "/ask", "/session/a/turns/t/stop",
    "/session/a/turns/t/approvals/id", "/session/a/turns/t/questions/id",
  ])
  assert router.handle(simulate.request(Post, path), context).status == 404
}

pub fn without_the_setting_there_is_no_interface_test() -> Nil {
  let context =
    Context(
      ..support.without_database(support.access_token, fn(_, _, _, _) {
        panic as "no message is sent here"
      }),
      web_ui: None,
    )
  assert get(context, "/").status == 404
  assert get(context, "/app").status == 404
  assert get(context, "/app/").status == 404
}

pub fn the_setting_needs_a_built_interface_test() -> Nil {
  let read = fn(value) {
    let values =
      dict.from_list([#("KUMONREN_UI_DIR", value), ..support.settings()])
    config.read(support.reader(values))
  }
  let assert Ok(config) = read(built())
  assert option.is_some(config.web_ui)
  assert support.configuration().web_ui == None
  let invalid = Error(config.Invalid("KUMONREN_UI_DIR"))
  assert read("/tmp/" <> support.fresh("kumonren-no-such")) == invalid
  assert read("") == invalid
}

/// The way back from a sign-in is `localhost`, so the page opened by number goes
/// there, or the session would not come along.
pub fn a_page_opened_by_number_moves_to_the_local_address_test() -> Nil {
  let context = hub(built())
  let assert Some(ui) = context.web_ui
  let home = Some("http://localhost:4000")
  let context = Context(..context, web_ui: Some(web_ui.Ui(..ui, home:)))
  let opened = fn(host, path) {
    let asked = simulate.request(Get, path)
    router.handle(request.Request(..asked, host:, port: Some(4000)), context)
  }
  let moved = opened("127.0.0.1", "/app/skills?a=1")
  assert moved.status == 303
  assert header(moved, "location") == "http://localhost:4000/app/skills?a=1"
  assert opened("localhost", "/app/skills").status == 200
  assert opened("hub", "/app/skills").status == 200
  assert opened("127.0.0.1", "/app/_nuxt/entry.js").status == 200
}

pub fn a_public_address_keeps_the_page_on_the_requested_origin_test() -> Nil {
  let directory = built()
  let values =
    dict.from_list([
      #("KUMONREN_UI_DIR", directory),
      #("KUMONREN_LOCAL_URL", "http://localhost:4000"),
      #("KUMONREN_PUBLIC_URL", "https://127.0.0.1:4443"),
      ..support.settings()
    ])
  let assert Ok(config) = config.read(support.reader(values))
  let context = hub(directory)
  let context = Context(..context, web_ui: config.web_ui)
  let asked = simulate.request(Get, "/app/skills?a=1")
  let page =
    router.handle(
      request.Request(..asked, host: "127.0.0.1", port: Some(4443)),
      context,
    )
  assert page.status == 200
  assert simulate.read_body(page) == index()
}
