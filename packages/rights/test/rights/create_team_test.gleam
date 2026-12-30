import gleam/list
import gleam/string
import rights
import rights/database

pub fn team_creation_validates_the_actor_and_team_test() -> Nil {
  let store = database.disconnected()
  assert rights.create_team(store, team: "finance", person: "")
    == Error(rights.Invalid("person"))
  use team <- list.each(["", "A", "a/b", "a b", string.repeat("a", 64)])
  assert rights.create_team(store, team:, person: "eve")
    == Error(rights.Invalid("team"))
}
