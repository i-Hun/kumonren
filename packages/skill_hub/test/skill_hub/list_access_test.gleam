//// Behaviour of the access list with a fake store.

import gleam/time/timestamp
import registry
import skill_hub
import skill_hub/domain
import skill_hub/fake
import skill_hub/ports

fn access(
  store: skill_hub.Store,
) -> Result(List(skill_hub.AccessChange), skill_hub.Refusal) {
  skill_hub.list_access(
    store,
    scopes: ["team/finance"],
    scope: "team/finance",
    name: "month-report",
  )
}

fn holding() -> skill_hub.Store {
  ports.Store(..fake.unreachable(), list_access: fn(key) {
    assert key == fake.key
    Ok([
      domain.AccessChange(
        with: "team/sales",
        number: 1,
        grant: skill_hub.given,
        changed_by: "ann",
        changed_at: timestamp.from_unix_seconds(0),
      ),
    ])
  })
}

pub fn the_owner_sees_every_change_test() -> Nil {
  let store = ports.Store(..holding(), owned: fn(_) { Ok(Nil) })
  assert access(store)
    == Ok([
      domain.AccessChange(
        with: "team/sales",
        number: 1,
        grant: skill_hub.given,
        changed_by: "ann",
        changed_at: timestamp.from_unix_seconds(0),
      ),
    ])
}

pub fn a_stranger_sees_no_change_test() -> Nil {
  let store =
    ports.Store(..holding(), owned: fn(_) { Error(registry.NotFound) })
  assert access(store) == Error(skill_hub.Refused(registry.NotFound))
}
