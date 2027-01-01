import agent_keys
import egress
import exception
import gleam/dict
import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/action_log_support
import hub/agent_support
import hub/autonomy
import hub/keyed_get_support as fixture
import hub/keyed_operator
import hub/keyed_resume_test as resume
import hub/person_content
import hub/rights_file
import hub/support
import identity
import people
import simplifile
import storage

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
  // Giving back what was not taken is no success.
  assert command(["allow", "health", address])
    == Error(keyed_operator.NotWithheld("health " <> address))
  assert command(["withhold", "health", address]) == Ok("health " <> address)
  assert command(["withhold", "health", address])
    == Ok("already withheld: health " <> address)
  let assert Ok(listed) = command(["list"])
  assert string.contains(listed, "health " <> address)
  assert ask(written) == 403
  // The person still has the key without that agent.
  assert ask(turn) == 200
  assert command(["allow", "health", address]) == Ok("health " <> address)
  assert ask(written) == 200
}

/// Nobody published the agent that answers a person who chose no other.
pub fn a_key_can_be_taken_from_the_own_agent_of_a_person_test() -> Nil {
  use hub, name, turn, _ <- fixture.personal
  assert egress.set(hub.database, egress.company, None) == Ok(Nil)
  let person = people.local_user.id
  let place = support.fresh("grants")
  let assert Ok(Nil) = simplifile.write(fixture.grants("unread"), to: place)
  use <- exception.defer(fn() {
    assert simplifile.delete(place) == Ok(Nil)
  })
  let run = fn(word, address) {
    keyed_operator.run(hub.database, fn(_) { Some(place) }, [
      word,
      "health",
      address,
    ])
  }
  let ask = fn(turn) {
    let id = fixture.admit(hub, name, turn, "command")
    let launcher = fixture.launcher
    let host = fixture.host
    let reply = fixture.callback(hub, launcher, turn, id, name, host, "/status")
    assert fixture.finish(hub, id) == 204
    reply.0
  }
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
  let own = "personal/" <> person
  use <- exception.defer(fn() {
    let key = agent_keys.Withheld("health", "personal", person)
    let assert Ok(_) = agent_keys.allow(hub.database, key)
    Nil
  })
  assert ask(turn) == 200
  assert run("withhold", own) == Ok("health " <> own)
  assert ask(turn) == 403
  // Another agent that the person chose is another agent.
  assert ask(written) == 200
  assert run("allow", own) == Ok("health " <> own)
  assert ask(turn) == 200
  let nobody = "personal/" <> support.fresh("p")
  assert run("withhold", nobody) == Error(keyed_operator.NoSuchAgent(nobody))
}

/// A grant takes keys that the action log does not: they are told by digest.
pub fn every_key_of_a_grant_can_be_withheld_test() -> Nil {
  use database <- support.with_database
  let agent = support.fresh("a")
  agent_support.publish(database, "company", agent, 1, "", "Do it.")
  let long = string.repeat("k", 129)
  let place = support.fresh("grants")
  let grant = fixture.grants("unread")
  let grants =
    "["
    <> string.drop_end(string.drop_start(grant, 1), 1)
    |> string.replace("\"health\"", "\"a~b\"")
    <> ","
    <> string.drop_end(string.drop_start(grant, 1), 1)
    |> string.replace("\"health\"", "\"" <> long <> "\"")
    <> "]"
  let assert Ok(Nil) = simplifile.write(grants, to: place)
  use <- exception.defer(fn() {
    assert simplifile.delete(place) == Ok(Nil)
  })
  let mark = action_log_support.mark(database)
  let address = "company/" <> agent
  use key <- list.each(["a~b", long])
  let run = fn(word) {
    keyed_operator.run(database, fn(_) { Some(place) }, [word, key, address])
  }
  assert run("withhold") == Ok(key <> " " <> address)
  assert run("allow") == Ok(key <> " " <> address)
  let facts =
    action_log_support.after(database, mark)
    |> action_log_support.targeting(address)
    |> list.flat_map(fn(entry) { dict.keys(entry.action.facts) })
  assert list.contains(facts, "key_sha256")
}

pub fn a_withheld_key_survives_a_restore_and_goes_with_its_person_test() -> Nil {
  use database <- support.with_database
  let person = support.fresh("p")
  let kept = agent_keys.Withheld(support.fresh("key"), "company", "reports")
  let own = agent_keys.Withheld(kept.key, "personal/" <> person, "mine")
  let default = agent_keys.Withheld(kept.key, "personal", person)
  assert agent_keys.withhold(database, kept) == Ok(True)
  assert agent_keys.withhold(database, own) == Ok(True)
  assert agent_keys.withhold(database, default) == Ok(True)
  let assert Ok(lines) = rights_file.marks(database)
  let assert Ok(newer) = rights_file.parse(rights_file.write(lines))
  assert list.contains(newer.withheld, #(kept.key, kept.scope, kept.name))
  // As a database from before the command would be.
  assert agent_keys.allow(database, kept) == Ok(True)
  let redo = fn() {
    use transaction <- storage.transaction(database, fn(failure) { failure })
    rights_file.redo(transaction, newer, "installation")
  }
  let assert Ok(done) = redo()
  assert done.2 == 1
  assert agent_keys.of(database, [#("company", "reports")])
    |> result.map(list.contains(_, kept.key))
    == Ok(True)
  let assert Ok(again) = redo()
  assert again.2 == 0
  let assert Ok(Nil) = {
    use transaction <- storage.transaction(database, fn(failure) { failure })
    person_content.erase(transaction, person)
  }
  assert agent_keys.of(database, [#(own.scope, own.name)]) == Ok([])
  assert agent_keys.of(database, [#(default.scope, person)]) == Ok([])
  assert agent_keys.allow(database, kept) == Ok(True)
}

pub fn a_write_that_waits_is_refused_once_its_key_is_withheld_test() -> Nil {
  use hub, name, first, sent <- resume.granted(
    autonomy.Reversible,
    resume.filtered,
  )
  let agent = support.fresh("a")
  agent_support.publish(
    hub.database,
    "company",
    agent,
    1,
    "tools: [sandbox]\n",
    "Do it.",
  )
  let as_agent = fn(turn: support.Turn) {
    let assert Ok(grant) =
      identity.verify_turn_token(hub.turn_key, hub.clock, turn.token, turn.id)
    let grant =
      identity.Grant(
        ..grant,
        written_agent: Some("company/" <> agent <> ":1"),
        tools: ["sandbox"],
      )
    let assert Ok(token) =
      identity.issue_turn_token(hub.turn_key, hub.clock, grant, 60)
    support.Turn(..turn, token:)
  }
  let resumed =
    as_agent(resume.confirm(hub, name, as_agent(first), sent, "PATCH"))
  let ask = fn() {
    let next = fixture.admit(hub, name, resumed, "command")
    let reply = resume.callback(hub, name, resumed, next, "keyed-target", [])
    assert fixture.finish(hub, next) == 204
    reply.0
  }
  assert ask() == 200
  let key = agent_keys.Withheld("health", "company", agent)
  assert agent_keys.withhold(hub.database, key) == Ok(True)
  assert ask() == 403
  assert process.receive(sent, within: 0) == Error(Nil)
}
