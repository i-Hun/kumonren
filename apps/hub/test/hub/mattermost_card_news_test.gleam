//// A card of a team that waits for a person is told to whoever started it.

import gleam/list
import gleam/string
import hub/company_people
import hub/mattermost_support.{type Hub, type Person}
import hub/support
import hub/team_board/settle
import hub/team_board_support.{World} as board
import mattermost
import people

fn link(hub: Hub, person: Person) -> List(String) {
  let assert Ok(code) = mattermost.issue_code(hub.store, person.id)
  let post = mattermost_support.post(person, "link " <> code)
  mattermost_support.pass(hub, person, [post])
  mattermost_support.said(hub, person)
}

fn told(hub: Hub, person: Person) -> List(String) {
  mattermost_support.pass(hub, person, [])
  mattermost_support.said(hub, person)
}

fn news(said: List(String)) -> List(String) {
  list.filter(said, string.contains(_, "waits for you"))
}

pub fn the_starter_of_a_team_card_hears_once_that_it_waits_test() -> Nil {
  use hub <- mattermost_support.hub
  use admin <- company_people.with_administrator(hub.database)
  let context = support.with_sandboxes(hub.context)
  support.drain(context)
  let team = company_people.team_of(hub.database, admin, people.local_user.id)
  let bo = company_people.someone(hub.database, "Bo")
  let world = World(context:, database: hub.database, admin:, team:, bo:)
  board.set_default(world)
  let title = support.fresh("Totals")
  let id = board.added(world, title, "agent")
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(turn, _) = board.engine_takes(world, title)
  board.complete(world, turn, "The answer")
  settle.pass(context)
  assert board.status(world, id) == "review"
  let owner =
    mattermost_support.Person(..mattermost_support.person(), id: "local")
  let assert [notice] = news(link(hub, owner))
  assert string.contains(notice, "A card of your team waits for you")
  assert string.contains(notice, title)
  assert news(told(hub, owner)) == []
  let _ = mattermost.unlink(hub.store, "local")
  support.drain(context)
}
