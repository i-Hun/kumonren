//// Behaviour of the state slice with a fake store.

import gleam/list
import registry
import skill_hub
import skill_hub/domain
import skill_hub/fake
import skill_hub/ports

fn change(
  store: skill_hub.Store,
  step: registry.Step,
) -> Result(registry.Outcome, skill_hub.Refusal) {
  skill_hub.change_state(
    store,
    scopes: ["team/finance"],
    scope: "team/finance",
    name: "month-report",
    version: 2,
    sha256: "abc",
    step:,
    person: "bob",
  )
}

fn holding(stored: domain.Stored) -> skill_hub.Store {
  ports.Store(..fake.unreachable(), read_version: fn(key, version) {
    assert key == fake.key
    assert version == 2
    Ok(stored)
  })
}

fn stepping(store: skill_hub.Store, step: domain.Step) -> skill_hub.Store {
  ports.Store(..store, change_state: fn(key, change) {
    assert key == fake.key
    assert change
      == ports.Change(version: 2, sha256: "abc", step:, person: "bob")
    Ok(domain.Done)
  })
}

pub fn a_good_text_goes_to_review_without_a_card_test() -> Nil {
  let store = holding(fake.stored(fake.files())) |> stepping(domain.Submit)
  assert change(store, registry.Submit) == Ok(registry.Done)
}

pub fn a_card_is_kept_before_the_text_is_published_test() -> Nil {
  let store =
    ports.Store(
      ..holding(fake.stored(fake.files())),
      keep_card: fn(digest, card) {
        assert digest == "abc"
        assert card == fake.card
        Ok(Nil)
      },
    )
  assert change(stepping(store, domain.Publish), registry.Publish)
    == Ok(registry.Done)
  // The card did not get its place, so nothing is published.
  let store = holding(fake.stored(fake.files())) |> stepping(domain.Publish)
  assert change(store, registry.Publish)
    == Error(skill_hub.Refused(fake.unused))
}

pub fn a_bad_text_gets_neither_in_nor_out_test() -> Nil {
  let bad = [domain.File("run.sh", "a"), ..fake.files()]
  use step <- list.each([registry.Submit, registry.Publish])
  assert change(holding(fake.stored(bad)), step)
    == Error(
      skill_hub.CheckFailed([
        skill_hub.Finding("run.sh", "format_not_allowed", ""),
      ]),
    )
}

pub fn the_check_is_about_the_text_that_was_seen_test() -> Nil {
  let stored = domain.Stored(..fake.stored(fake.files()), sha256: "other")
  use step <- list.each([registry.Submit, registry.Publish])
  assert change(holding(stored), step)
    == Error(skill_hub.Refused(registry.TextChanged))
}

pub fn a_bad_text_can_be_rejected_test() -> Nil {
  assert change(stepping(fake.unreachable(), domain.Reject), registry.Reject)
    == Ok(registry.Done)
}

pub fn a_refusal_of_the_registry_is_passed_on_test() -> Nil {
  use step <- list.each([registry.Submit, registry.Publish, registry.Reject])
  assert change(fake.unreachable(), step)
    == Error(skill_hub.Refused(fake.unused))
}
