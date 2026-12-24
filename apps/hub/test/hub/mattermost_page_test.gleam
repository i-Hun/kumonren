//// The page that links a Mattermost account, and its settings.

import gleam/dict
import gleam/http
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/config
import hub/mattermost/settings
import hub/mattermost_support
import hub/router
import hub/send_support
import hub/support
import mattermost
import wisp/simulate

fn read(
  values: List(#(String, String)),
) -> Result(Option(settings.Settings), settings.SettingsError) {
  settings.read(support.reader(dict.from_list(values)))
}

pub fn the_two_settings_come_together_or_not_at_all_test() -> Nil {
  let url = #("KUMOREN_MATTERMOST_URL", "https://chat.example/")
  let token = #("KUMOREN_MATTERMOST_TOKEN", "bot-token")
  assert read([]) == Ok(None)
  assert read([#(url.0, ""), #(token.0, "")]) == Ok(None)
  assert read([url, token])
    == Ok(Some(settings.Settings("https://chat.example", "bot-token")))
  assert read([url]) == Error(settings.NotSet("KUMOREN_MATTERMOST_TOKEN"))
  assert read([token]) == Error(settings.NotSet("KUMOREN_MATTERMOST_URL"))
  list.each(
    [
      "chat.example", "http://chat.example", "https://",
      "https://a@chat.example", "https://chat.example?x=1",
      "https://chat.example#x",
    ],
    fn(bad) {
      assert read([#(url.0, bad), token])
        == Error(settings.NotAnAddress("KUMOREN_MATTERMOST_URL"))
    },
  )
  assert config.read(
      support.reader(dict.from_list([token, ..support.settings()])),
    )
    == Error(config.Invalid("KUMOREN_MATTERMOST_URL"))
}

pub fn without_mattermost_there_is_no_page_test() -> Nil {
  use hub <- mattermost_support.hub
  let request =
    simulate.request(http.Get, "/mattermost")
    |> simulate.header("cookie", send_support.login(hub.context))
  assert router.handle(request, hub.context).status == 404
  let front =
    simulate.request(http.Get, "/")
    |> simulate.header("cookie", send_support.login(hub.context))
    |> router.handle(hub.context)
    |> simulate.read_body
  assert !string.contains(front, "/mattermost")
}

pub fn the_page_gives_a_code_and_removes_the_link_test() -> Nil {
  use hub <- mattermost_support.hub
  let context =
    mattermost_support.with_mattermost(hub, [], [], fn(_, _) { Ok(Nil) })
  let cookie = send_support.login(context)
  let get = fn(path) {
    simulate.request(http.Get, path)
    |> simulate.header("cookie", cookie)
    |> router.handle(context)
  }
  assert string.contains(simulate.read_body(get("/")), "href=\"/mattermost\"")
  let shown = get("/mattermost")
  assert shown.status == 200
  let csrf = send_support.hidden(simulate.read_body(shown), "csrf")
  let submit = fn(csrf, action) {
    simulate.request(http.Post, "/mattermost")
    |> simulate.header("cookie", cookie)
    |> simulate.form_body([#("csrf", csrf), #("action", action)])
    |> router.handle(context)
  }
  assert submit("forged", "code").status == 403
  let body = simulate.read_body(submit(csrf, "code"))
  let assert Ok(#(_, rest)) = string.split_once(body, "<code>link ")
  let assert Ok(#(code, _)) = string.split_once(rest, "</code>")
  let account = support.fresh("account")
  assert mattermost.link(hub.store, code, account) == Ok(Some("local"))
  assert submit(csrf, "unlink").status == 200
  assert mattermost.person_of(hub.store, account) == Ok(None)
}
