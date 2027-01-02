//// A key of the model that is not typed goes only to the address that its own
//// source says.

import gleam/dict
import gleam/erlang/process
import gleam/list
import gleam/option.{type Option, None, Some}
import hub/setup/draft
import hub/setup/environment
import hub/setup/flow
import hub/setup_support

const address = "https://one.example/v1"

fn inherited(url: String, key: String) -> fn(String) -> Option(String) {
  environment.over(
    dict.from_list([
      #("KUMONREN_MODEL_URL", url),
      #("KUMONREN_MODEL_KEY", key),
    ]),
    setup_support.settings(),
  )
}

/// The environment has the address and a key; these values are stored. What
/// is saved goes to the subject.
fn setup(
  stored: List(#(String, String)),
  saved: process.Subject(#(List(String), List(#(String, String)))),
) -> flow.Setup {
  flow.Setup(
    environment: inherited(address, "first"),
    load: fn() { Ok(flow.Stored(dict.from_list(stored), [], 1, 1)) },
    store_checked: fn(_, replaced, values) {
      process.send(saved, #(replaced, values))
      Ok(2)
    },
    probe: fn(_) { Ok(Nil) },
    probe_langfuse: fn(_) { panic as "not a Langfuse check" },
    restart: fn() { Nil },
  )
}

fn wanted(url: String) -> draft.Model {
  draft.Model(url:, model: "m-new", key: None, profile: None, numbers: [])
}

pub fn an_inherited_key_leaves_its_address_to_the_environment_test() -> Nil {
  let saved = process.new_subject()
  // As an earlier version saved it: the address alone.
  let setup = setup([#("KUMONREN_MODEL_URL", address)], saved)
  assert flow.save_model(setup, wanted(address)) == Ok(2)
  let assert Ok(#(replaced, values)) = process.receive(saved, 0)
  // A stored key that does not open goes too.
  assert list.contains(replaced, "KUMONREN_MODEL_URL")
  assert list.contains(replaced, "KUMONREN_MODEL_KEY")
  assert list.key_find(values, "KUMONREN_MODEL_URL") == Error(Nil)
  let effective =
    environment.effective(
      dict.from_list(values),
      inherited("https://two.example/v1", "second"),
    )
  assert effective("KUMONREN_MODEL_URL") == Some("https://two.example/v1")
  assert effective("KUMONREN_MODEL_KEY") == Some("second")
}

/// The environment may change before anything is saved again.
pub fn a_saved_address_without_a_key_does_not_get_the_new_key_test() -> Nil {
  let effective =
    environment.effective(
      dict.from_list([#("KUMONREN_MODEL_URL", address)]),
      inherited("https://two.example/v1", "second"),
    )
  assert effective("KUMONREN_MODEL_URL") == Some("https://two.example/v1")
  assert effective("KUMONREN_MODEL_KEY") == Some("second")
}

pub fn a_saved_pair_of_address_and_key_stands_over_the_environment_test() -> Nil {
  let stored =
    dict.from_list([
      #("KUMONREN_MODEL_URL", address),
      #("KUMONREN_MODEL_KEY", "typed"),
    ])
  let effective =
    environment.effective(stored, inherited("https://two.example/v1", "second"))
  assert effective("KUMONREN_MODEL_URL") == Some(address)
  assert effective("KUMONREN_MODEL_KEY") == Some("typed")
}

pub fn an_inherited_key_never_goes_to_a_saved_address_test() -> Nil {
  let saved = process.new_subject()
  let other = "https://saved.example/v1"
  let setup = setup([#("KUMONREN_MODEL_URL", other)], saved)
  assert flow.check(setup, wanted(other))
    == Error(flow.Invalid("KUMONREN_MODEL_KEY"))
  assert flow.save_model(setup, wanted(other))
    == Error(flow.Invalid("KUMONREN_MODEL_KEY"))
  assert process.receive(saved, 0) == Error(Nil)
}

pub fn a_stored_key_stays_with_its_stored_address_test() -> Nil {
  let saved = process.new_subject()
  let other = "https://saved.example/v1"
  let stored = [
    #("KUMONREN_MODEL_URL", other),
    #("KUMONREN_MODEL_KEY", "stored"),
  ]
  assert flow.save_model(setup(stored, saved), wanted(other)) == Ok(2)
  let assert Ok(#(replaced, values)) = process.receive(saved, 0)
  assert !list.contains(replaced, "KUMONREN_MODEL_KEY")
  assert list.key_find(values, "KUMONREN_MODEL_URL") == Ok(other)
}

pub fn a_model_is_not_saved_over_another_save_test() -> Nil {
  let saved = process.new_subject()
  let changed =
    flow.Setup(..setup([], saved), store_checked: fn(revision, _, _) {
      assert revision == 1
      Error(flow.StoreChanged)
    })
  assert flow.save_model(changed, wanted(address)) == Error(flow.Changed)
}
