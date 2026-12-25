//// The API for linking a Mattermost account, and its settings.

import gleam/dict
import gleam/http
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/api_session_support as session
import hub/config
import hub/mattermost/settings
import hub/mattermost_support
import hub/support
import mattermost

fn read(
  values: List(#(String, String)),
) -> Result(Option(settings.Settings), settings.SettingsError) {
  settings.read(support.reader(dict.from_list(values)))
}

pub fn the_two_settings_come_together_or_not_at_all_test() -> Nil {
  let url = #("KUMONREN_MATTERMOST_URL", "https://chat.example/")
  let token = #("KUMONREN_MATTERMOST_TOKEN", "bot-token")
  assert read([]) == Ok(None)
  assert read([#(url.0, ""), #(token.0, "")]) == Ok(None)
  assert read([url, token])
    == Ok(Some(settings.Mattermost("https://chat.example", "bot-token")))
  assert read([url]) == Error(settings.NotSet("KUMONREN_MATTERMOST_TOKEN"))
  assert read([token]) == Error(settings.NotSet("KUMONREN_MATTERMOST_URL"))
  list.each(
    [
      "chat.example", "http://chat.example", "https://",
      "https://a@chat.example", "https://chat.example?x=1",
      "https://chat.example#x",
    ],
    fn(bad) {
      assert read([#(url.0, bad), token])
        == Error(settings.NotAnAddress("KUMONREN_MATTERMOST_URL"))
    },
  )
  assert config.read(
      support.reader(dict.from_list([token, ..support.settings()])),
    )
    == Error(config.Invalid("KUMONREN_MATTERMOST_URL"))
}

pub fn without_mattermost_there_is_no_link_test() -> Nil {
  use hub <- mattermost_support.hub
  let browser = session.sign_in(hub.context)
  let agents = session.ask(browser, http.Get, "/api/v1/agents")
  let assert #(200, features) = support.send(hub.context, agents)
  assert string.contains(features, "\"mattermost\":false")
  let request =
    session.ask(browser, http.Post, "/api/v1/mattermost/code")
    |> session.with_key(browser.form_key)
  assert support.send(hub.context, request).0 == 404
}

pub fn a_browser_gets_a_code_and_removes_the_link_test() -> Nil {
  use hub <- mattermost_support.hub
  let context =
    mattermost_support.with_mattermost(hub, [], [], fn(_, _) { Ok(Nil) })
  let browser = session.sign_in(context)
  let agents = session.ask(browser, http.Get, "/api/v1/agents")
  let assert #(200, features) = support.send(context, agents)
  assert string.contains(features, "\"mattermost\":true")
  let request = session.ask(browser, http.Post, "/api/v1/mattermost/code")
  let unlink = session.ask(browser, http.Delete, "/api/v1/mattermost")
  let submit = fn(request, key) {
    support.send(context, session.with_key(request, key))
  }
  assert submit(request, "forged").0 == 403
  let assert #(200, body) = submit(request, browser.form_key)
  let code = support.text_of(body, "code")
  let account = support.fresh("account")
  assert mattermost.link(hub.store, code, account) == Ok(Some("local"))
  assert submit(unlink, "forged").0 == 403
  assert mattermost.person_of(hub.store, account) == Ok(Some("local"))
  assert submit(unlink, browser.form_key) == #(204, "")
  assert mattermost.person_of(hub.store, account) == Ok(None)
}
