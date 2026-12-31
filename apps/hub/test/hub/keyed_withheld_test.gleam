import egress
import exception
import gleam/option.{None, Some}
import gleam/string
import hub/agent_support
import hub/keyed_get_support as fixture
import hub/keyed_operator
import hub/support
import identity
import simplifile

pub fn a_key_taken_from_an_agent_is_refused_from_the_next_request_test() -> Nil {
  use hub, name, turn, _ <- fixture.personal
  assert egress.set(hub.database, egress.company, None) == Ok(Nil)
  let agent = support.fresh("a")
  agent_support.publish(
    hub.database,
    "company",
    agent,
    1,
    "tools: [sandbox]\n",
    "Do it.",
  )
  let assert Ok(grant) =
    identity.verify_turn_token(hub.turn_key, hub.clock, turn.token, turn.id)
  let named =
    identity.Grant(
      ..grant,
      written_agent: Some("company/" <> agent <> ":1"),
      tools: ["sandbox"],
    )
  let assert Ok(token) =
    identity.issue_turn_token(hub.turn_key, hub.clock, named, 60)
  let written = support.Turn(..turn, token:)
  let ask = fn(turn) {
    let id = fixture.admit(hub, name, turn, "command")
    let status =
      fixture.callback(
        hub,
        fixture.launcher,
        turn,
        id,
        name,
        fixture.host,
        "/status",
      ).0
    assert fixture.finish(hub, id) == 204
    status
  }
  let place = support.fresh("grants")
  let assert Ok(Nil) = simplifile.write(fixture.grants("unread"), to: place)
  use <- exception.defer(fn() {
    assert simplifile.delete(place) == Ok(Nil)
  })
  let command = fn(arguments) {
    keyed_operator.run(
      hub.database,
      fn(setting) {
        case setting == fixture.setting {
          True -> Some(place)
          False -> None
        }
      },
      arguments,
    )
  }
  let address = "company/" <> agent
  assert ask(written) == 200
  assert command(["withhold", "other", address])
    == Error(keyed_operator.NoSuchKey("other"))
  assert command(["withhold", "health", "company/nobody"])
    == Error(keyed_operator.NoSuchAgent("company/nobody"))
  assert command(["withhold", "health", address]) == Ok("health " <> address)
  let assert Ok(listed) = command(["list"])
  assert string.contains(listed, "health " <> address)
  assert ask(written) == 403
  // The person still has the key without that agent.
  assert ask(turn) == 200
  assert command(["allow", "health", address]) == Ok("health " <> address)
  assert ask(written) == 200
}
