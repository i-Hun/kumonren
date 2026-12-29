import audit
import exception
import gleam/dict
import gleam/http/request
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/agent_quarantine
import hub/agent_support
import hub/clock
import hub/company_people
import hub/context.{type Context, Context}
import hub/delegation_support
import hub/openapi_calls
import hub/stop_closer
import hub/support
import identity
import people
import rights
import sessions
import storage

pub fn change(
  context: Context,
  name: String,
  revision: Int,
  action: String,
) -> #(Int, String) {
  change_with_reason(context, name, revision, action, "incident 529")
}

fn change_with_reason(
  context: Context,
  name: String,
  revision: Int,
  action: String,
  reason: String,
) -> #(Int, String) {
  support.send(
    context,
    support.post(
      "/api/v1/agent-quarantine" <> action,
      support.access_token,
      support.fresh("change"),
      [
        #("scope", json.string("company")),
        #("name", json.string(name)),
        #("reason", json.string(reason)),
        #("revision", json.int(revision)),
      ],
    ),
  )
}

fn with_agent(run: fn(Context, String) -> Nil) -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let store = rights.postgres(database)
  let assert Ok(_) =
    rights.first_administrator(store, person: people.local_user.id)
  use <- exception.defer(fn() {
    let assert Ok(_) =
      rights.remove_person(
        store,
        member: people.local_user.id,
        by: "installation",
      )
    Nil
  })
  let name = support.fresh("faulty")
  agent_support.publish(database, "company", name, 1, "", "Help.")
  run(context, name)
}

pub fn quarantine_reason_counts_unicode_code_points_test() -> Nil {
  use context, name <- with_agent
  check_reason_limit(context, name, 0, "")
}

pub fn release_reason_counts_unicode_code_points_test() -> Nil {
  use context, name <- with_agent
  let assert #(200, _) = change(context, name, 0, "")
  check_reason_limit(context, name, 1, "/release")
}

fn check_reason_limit(
  context: Context,
  name: String,
  revision: Int,
  action: String,
) -> Nil {
  let reason = string.repeat("e\u{0301}", 250)
  list.each([reason <> "x", reason <> "e\u{0301}"], fn(too_long) {
    assert change_with_reason(context, name, revision, action, too_long)
      == #(422, "{\"error\":\"invalid_body\"}")
  })
  let assert #(200, body) =
    change_with_reason(context, name, revision, action, reason)
  assert support.text_of(body, "reason") == reason
}

pub fn quarantine_fences_a_live_claim_and_new_messages_test() -> Nil {
  use context, name <- with_agent
  let session = support.fresh("s")
  let #(turn, _) = agent_support.asked(context, session, "company/" <> name)
  let assert #(200, body) = change(context, name, 0, "")
  assert string.contains(body, "\"pending_stops\":1")
  assert support.text_of(body, "dispatched_effects") == "not_recalled"
  assert support.text_of(body, "actor") == people.local_user.id
  assert support.text_of(body, "reason") == "incident 529"
  assert change(context, name, 0, "") == #(200, body)
  assert support.claim(context, turn.claim_key)
    == #(409, "{\"error\":\"turn_finished\"}")
  assert support.call(context, turn, turn.token, "renew", "renew", [])
    == #(409, "{\"error\":\"turn_stopped\"}")
  assert support.message(context, session, "Again") == blocked
  let assert #(200, _) =
    support.call(context, turn, turn.token, "stopped", "stopped", [])
  let request =
    openapi_calls.get("/api/v1/agent-quarantine")
    |> request.set_query([#("scope", "company"), #("name", name)])
  let assert #(200, after) = support.send(context, request)
  assert string.contains(after, "\"pending_stops\":0")
  assert string.contains(after, "\"quarantined\":true")
}

const blocked = #(409, "{\"error\":\"agent_quarantined\"}")

pub fn release_needs_an_administrator_and_the_current_revision_test() -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  let context = support.hub(database, None)
  let name = support.fresh("bad")
  agent_support.publish(database, "company", name, 1, "", "Help.")
  let assert Ok(_) =
    agent_quarantine.change(
      context,
      "company",
      name,
      admin,
      "paused by operator",
      0,
      True,
    )
  assert change(context, name, 1, "/release")
    == #(403, "{\"error\":\"forbidden\"}")
  let assert Ok(status) = agent_quarantine.status(context, "company", name)
  assert status
    == agent_quarantine.Status(True, 1, admin, "paused by operator", 0, 0)
  use <- company_people.local_administrator(database, admin)
  let assert #(200, released) = change(context, name, 1, "/release")
  assert string.contains(released, "\"quarantined\":false")
  assert change(context, name, 1, "/release") == #(200, released)
  let assert #(200, _) = change(context, name, 2, "")
  assert change(context, name, 1, "/release").0 == 409
  let assert Ok(#(actions, _)) =
    audit.latest_actions(
      database,
      audit.Filter(None, Some("agent.release"), None, None, None),
      None,
      10,
    )
  let entries =
    list.filter(actions, fn(row) {
      dict.get(row.action.facts, "name") == Ok(audit.Code(name))
    })
  let assert [entry] = entries
  assert entry.action.actor == audit.Person(people.local_user.id)
  assert entry.action.outcome == audit.Done
  assert dict.get(entry.action.facts, "revision") == Ok(audit.Number(2))
}

pub fn an_unclaimed_turn_and_unread_work_do_not_return_after_restart_or_release_test() -> Nil {
  use database <- support.with_database
  use other <- support.with_database
  use admin <- company_people.with_administrator(database)
  let context = support.hub(database, None)
  let rival = support.hub(other, None)
  support.drain(context)
  let session = support.fresh("queued")
  let name = support.fresh("bad")
  let agent = "company/" <> name
  agent_support.publish(database, "company", name, 1, "", "First.")
  let assert #(202, _) = agent_support.say(context, session, "queued", agent)
  let assert #(202, _) = agent_support.say(context, session, "unread", agent)
  let result = {
    use tx <- storage.transaction(database, agent_quarantine.Failed)
    let locked = Context(..context, database: tx)
    let held =
      agent_quarantine.change(locked, "company", name, admin, "unsafe", 0, True)
    // The other hub sees the old snapshot but must skip the locked parent.
    assert support.claim(rival, support.fresh("race")).0 == 204
    held
  }
  assert result == Ok(agent_quarantine.Status(True, 1, admin, "unsafe", 1, 1))
  assert support.claim(rival, support.fresh("after")).0 == 204
  agent_support.publish(database, "company", name, 2, "", "Second.")
  assert agent_support.say(rival, support.fresh("s"), "new", agent) == blocked
  let assert Ok(released) =
    agent_quarantine.change(context, "company", name, admin, "fixed", 1, False)
  assert released.pending_stops == 1
  let restarted = support.hub(other, None)
  let assert Ok(_) = stop_closer.pass(restarted)
  assert support.states(restarted, session) == [sessions.Stopped]
  let assert Ok([_, unread]) = sessions.read_session(restarted.turns, session)
  assert unread.correction == Some(sessions.Cancelled)
  assert support.claim(restarted, support.fresh("empty")).0 == 204
  let assert Ok(after) = agent_quarantine.status(restarted, "company", name)
  assert after.pending_stops == 0
  let #(fresh, claim) = agent_support.asked(restarted, session, agent)
  assert string.contains(claim, "Second.")
  delegation_support.finish(restarted, fresh, "Ready")
}

pub fn quarantine_wins_during_grant_assembly_for_claim_and_replay_test() -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  let context = support.hub(database, None)
  support.drain(context)
  use replay <- list.each([False, True])
  let name = support.fresh("bad")
  agent_support.publish(database, "company", name, 1, "", "Help.")
  let session = support.fresh("race")
  let assert #(202, _) =
    agent_support.say(context, session, "ask", "company/" <> name)
  let key = support.fresh("claim")
  case replay {
    False -> Nil
    True -> {
      assert support.claim(context, key).0 == 200
    }
  }
  // Signing reads the clock after the queue transaction and agent lookup.
  let during =
    identity.clock(fn() {
      let assert Ok(_) =
        agent_quarantine.change(
          context,
          "company",
          name,
          admin,
          "unsafe",
          0,
          True,
        )
      clock.unix_seconds()
    })
  assert support.claim(Context(..context, clock: during), key)
    == #(409, "{\"error\":\"turn_stopped\"}")
  assert support.states(context, session) == [sessions.Stopping]
}

pub fn same_scope_sibling_same_name_elsewhere_and_earlier_base_turn_continue_test() -> Nil {
  use database <- support.with_database
  use admin <- company_people.with_administrator(database)
  let context = support.hub(database, None)
  let name = support.fresh("agent")
  let sibling = support.fresh("other")
  agent_support.publish(database, "company", name, 1, "", "Faulty.")
  agent_support.publish(database, "personal/local", name, 1, "", "Mine.")
  agent_support.publish(database, "company", sibling, 1, "", "Sibling.")
  let #(live, _) =
    agent_support.asked(context, support.fresh("s"), "company/" <> sibling)
  let session = support.fresh("base")
  let base = support.claimed(context, session)
  let assert #(202, _) =
    agent_support.say(context, session, "next", "company/" <> name)
  let assert Ok(result) =
    agent_quarantine.change(context, "company", name, admin, "unsafe", 0, True)
  assert result.pending_stops == 0
  assert support.claim(context, base.claim_key).0 == 200
  delegation_support.finish(context, live, "Fine")
  let #(mine, _) =
    agent_support.asked(context, support.fresh("s"), "personal/local/" <> name)
  delegation_support.finish(context, mine, "Fine")
  delegation_support.finish(context, base, "Fine")
  assert agent_support.say(context, session, "later", "company/" <> name)
    == blocked
}
