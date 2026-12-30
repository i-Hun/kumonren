//// What a change of one chat stores, with the settings of the others and the
//// credentials that are already there.

import gleam/dict
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/setup/draft
import hub/setup_support

const address = "https://chat.example.com"

/// Every chat is set, as by the environment or an earlier write.
fn set() -> fn(String) -> Option(String) {
  let base = setup_support.settings()
  let chats =
    dict.from_list([
      #("KUMONREN_MATTERMOST_URL", address),
      #("KUMONREN_MATTERMOST_TOKEN", "mm-set"),
      #("KUMONREN_SLACK_APP_TOKEN", "xapp-set"),
      #("KUMONREN_SLACK_BOT_TOKEN", "xoxb-set"),
      #("KUMONREN_TELEGRAM_TOKEN", "1:set"),
    ])
  fn(name) {
    case dict.get(chats, name) {
      Ok(value) -> Some(value)
      Error(Nil) -> base(name)
    }
  }
}

fn stored(
  wanted: draft.Chat,
) -> Result(List(#(String, String)), draft.Invalid) {
  draft.chat(set(), wanted) |> result.map(fn(found) { found.values })
}

pub fn each_service_changes_its_own_settings_alone_test() -> Nil {
  assert stored(draft.Telegram(Some("2:new")))
    == Ok([#("KUMONREN_TELEGRAM_TOKEN", "2:new")])
  assert stored(draft.Slack(Some("xapp-new"), Some("xoxb-new")))
    == Ok([
      #("KUMONREN_SLACK_APP_TOKEN", "xapp-new"),
      #("KUMONREN_SLACK_BOT_TOKEN", "xoxb-new"),
    ])
  assert stored(draft.Mattermost(address, Some("mm-new")))
    == Ok([
      #("KUMONREN_MATTERMOST_URL", address),
      #("KUMONREN_MATTERMOST_TOKEN", "mm-new"),
    ])
}

/// An empty field of a form keeps what its service has, each token by itself.
pub fn a_token_left_empty_keeps_the_one_of_its_service_test() -> Nil {
  use empty <- list.each([None, Some("")])
  assert stored(draft.Telegram(empty))
    == Ok([#("KUMONREN_TELEGRAM_TOKEN", "1:set")])
  assert stored(draft.Slack(Some("xapp-new"), empty))
    == Ok([
      #("KUMONREN_SLACK_APP_TOKEN", "xapp-new"),
      #("KUMONREN_SLACK_BOT_TOKEN", "xoxb-set"),
    ])
  assert stored(draft.Slack(empty, Some("xoxb-new")))
    == Ok([
      #("KUMONREN_SLACK_APP_TOKEN", "xapp-set"),
      #("KUMONREN_SLACK_BOT_TOKEN", "xoxb-new"),
    ])
  assert stored(draft.Mattermost(address, empty))
    == Ok([
      #("KUMONREN_MATTERMOST_URL", address),
      #("KUMONREN_MATTERMOST_TOKEN", "mm-set"),
    ])
}

/// The token of Mattermost goes with its address, also one that the
/// environment gave.
pub fn a_kept_mattermost_token_never_goes_to_another_address_test() -> Nil {
  use url <- list.each([
    "https://other.example.com",
    "http://chat.example.com",
    address <> "/",
    address <> ":8065",
  ])
  use token <- list.each([None, Some("")])
  let refused = Error(draft.Invalid("KUMONREN_MATTERMOST_TOKEN"))
  assert stored(draft.Mattermost(url, token)) == refused
  assert stored(draft.Alone(draft.Mattermost(url, token))) == refused
}

pub fn a_chat_in_place_of_the_others_keeps_only_its_own_credentials_test() -> Nil {
  let assert Ok(values) = stored(draft.Alone(draft.Telegram(None)))
  assert list.sort(values, fn(a, b) { string.compare(a.0, b.0) })
    == [
      #("KUMONREN_MATTERMOST_TOKEN", ""),
      #("KUMONREN_MATTERMOST_URL", ""),
      #("KUMONREN_SLACK_APP_TOKEN", ""),
      #("KUMONREN_SLACK_BOT_TOKEN", ""),
      #("KUMONREN_TELEGRAM_TOKEN", "1:set"),
    ]
}
