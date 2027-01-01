//// The address and the token of Mattermost come from one source.

import gleam/dict
import gleam/option.{type Option, None, Some}
import hub/setup/draft
import hub/setup/environment
import hub/setup/flow
import hub/setup_support

const url = "KUMONREN_MATTERMOST_URL"

const token = "KUMONREN_MATTERMOST_TOKEN"

fn moved() -> fn(String) -> Option(String) {
  environment.over(
    dict.from_list([#(url, "https://two.example"), #(token, "second")]),
    setup_support.settings(),
  )
}

/// As an earlier version saved an inherited pair, and the pair moved before
/// anybody saved again.
pub fn an_address_saved_alone_is_not_used_test() -> Nil {
  let effective =
    environment.effective(
      dict.from_list([#(url, "https://one.example")]),
      moved(),
    )
  assert effective(url) == Some("https://two.example")
  assert effective(token) == Some("second")
}

pub fn a_saved_pair_stays_when_the_environment_changes_test() -> Nil {
  let effective =
    environment.effective(
      dict.from_list([#(url, "https://one.example"), #(token, "saved")]),
      moved(),
    )
  assert effective(url) == Some("https://one.example")
  assert effective(token) == Some("saved")
}

pub fn a_missing_address_is_named_before_the_token_test() -> Nil {
  let setup =
    flow.Setup(
      environment: moved(),
      load: fn() { Ok(flow.Stored(dict.new(), [], 1, 1)) },
      store: fn(_) { panic as "nothing is saved" },
      store_checked: fn(_, _, _) { panic as "nothing is saved" },
      probe: fn(_) { Ok(Nil) },
      probe_langfuse: fn(_) { panic as "not a Langfuse check" },
      restart: fn() { Nil },
    )
  assert flow.save_chat(setup, draft.Mattermost(" ", None))
    == Error(flow.Invalid(url))
}
