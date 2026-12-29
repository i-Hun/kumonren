import change_github
import change_revision.{Check, Evidence}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/company_people
import hub/mcp/tools_support.{type Hub, Hub, Says, Works}
import hub/support.{type Turn}
import hub/task_change_test as fixture
import mcp_hub
import task_changes
import tasks

fn forge(hub: Hub) -> Hub {
  let forge = Hub(..hub, server: "forge")
  let tools =
    list.map(
      [
        "search_repositories",
        "get_commit",
        "list_pull_requests",
        "pull_request_read",
        "actions_list",
        "create_pull_request",
      ],
      fn(name) {
        let mode = case name {
          "create_pull_request" -> "ask"
          _ -> "allow"
        }
        "{\"name\":\""
        <> name
        <> "\",\"description\":\"PR\",\"input_schema\":{},\"output_schema\":{\"type\":\"string\"},\"mode\":\""
        <> mode
        <> "\"}"
      },
    )
  tools_support.publish(
    forge,
    "{\"url\":\"http://forge/mcp\",\"protocol\":\"2025-11-25\",\"key\":\"shared\",\"description\":\"Forge\",\"tools\":["
      <> string.join(tools, ",")
      <> "]}",
  )
  let assert Ok(_) =
    mcp_hub.switch_server(
      mcp_hub.catalog(hub.database),
      "company",
      "forge",
      mcp_hub.on,
      "local",
    )
  forge
}

fn step(hub: Hub, turn: Turn, id: String, line: String, answer: String) -> Nil {
  let says =
    Says(
      "\"result\":{\"content\":[{\"type\":\"text\",\"text\":"
      <> json.to_string(json.string(answer))
      <> "}]}",
    )
  let context = tools_support.answering(hub, says).context
  let _ =
    support.call(context, turn, turn.token, "send", "step", [
      #("call_id", json.string(id)),
      #("tool", json.string("call_tool")),
      #("arguments", json.string(line)),
      #("whole", json.bool(True)),
    ])
  Nil
}

type Attempt {
  Live
  WithoutIntent
  Released
  Reclaimed
}

fn exercise(hub: Hub, attempt: Attempt) -> Int {
  let context = hub.context
  let person = company_people.someone(hub.database, "Owner").id
  let #(session, turn) = fixture.start(context, person)
  let task = fixture.running(context, turn)
  let board = "person/" <> person
  let assert Ok(_) =
    task_changes.pin(hub.database, board, task, fixture.operation)
  let assert Ok(pin) = change_github.pin(task, fixture.operation)
  let #(plan, lines) =
    change_github.publication(task, fixture.operation, change_github.plan(pin))
  let turn = fixture.approve(context, session, person, turn, plan, lines)
  let proof = fixture.dispatch(task, plan, lines)
  assert fixture.change(context, turn, proof).0 == 403
  let assert #(200, _) = fixture.request_plan(context, turn, plan, lines)
  let commit = fn(c) {
    let sha = string.repeat(c, 40)
    "{\"sha\":\""
    <> sha
    <> "\",\"html_url\":\"https://github.com/shop/prices/commit/"
    <> sha
    <> "\"}"
  }
  let rows = string.split(lines, "\n")
  let _ =
    list.index_map(
      list.zip(rows, [repo, commit("a"), commit("b"), "[]"]),
      fn(row, i) {
        step(hub, turn, plan <> "/" <> int.to_string(i + 1), row.0, row.1)
      },
    )
  assert tools_support.sends(hub) == 4
  case attempt {
    WithoutIntent -> Nil
    Live | Released | Reclaimed -> {
      assert fixture.change(context, turn, proof).0 == 200
      Nil
    }
  }
  case attempt {
    Live | WithoutIntent -> Nil
    Released | Reclaimed -> {
      let assert Ok(_) = tasks.release(context.tasks, board, task, 1)
      case attempt == Reclaimed {
        True -> {
          let assert Ok(_) =
            tasks.claim(
              context.tasks,
              board,
              task,
              "session/" <> session,
              support.fresh("again"),
              60,
              None,
            )
          Nil
        }
        False -> Nil
      }
    }
  }
  let assert Ok(create) = list.last(rows)
  step(hub, turn, plan <> "/5", create, "{}")
  tools_support.sends(hub)
}

pub fn a_reclaim_by_the_same_worker_between_intent_and_send_fences_the_last_step_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let hub = forge(hub)
  let sent = exercise(hub, Live)
  let missing = exercise(hub, WithoutIntent)
  let released = exercise(hub, Released)
  let stale = exercise(hub, Reclaimed)
  let assert Ok(_) =
    mcp_hub.switch_server(
      mcp_hub.catalog(hub.database),
      "company",
      "forge",
      mcp_hub.off,
      "local",
    )
  assert sent == 1
  assert missing == 0
  assert released == 0
  assert stale == 0
}

pub fn a_reader_cannot_complete_its_own_invented_success_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let person = company_people.someone(hub.database, "Owner").id
  let #(_, owner) = fixture.start(hub.context, person)
  let task = fixture.running(hub.context, owner)
  let #(_, other) = fixture.start(hub.context, person)
  let board = "person/" <> person
  let assert Ok(_) =
    task_changes.pin(hub.database, board, task, fixture.operation)
  let assert Ok(pin) = change_github.pin(task, fixture.operation)
  let rev = change_revision.first(7, pin)
  let encode = fn(rev, evidence) {
    change_revision.encode(
      task,
      fixture.operation,
      pin,
      rev,
      other.id,
      evidence,
    )
  }
  let reading = encode(rev, None)
  let assert Ok(_) = task_changes.save(hub.database, board, task, 0, reading)
  let fake = Evidence([Check(99, 987, "success")], [])
  let state = encode(change_revision.finish(rev, [], fake), Some(fake))
  assert fixture.change(hub.context, other, fixture.save(task, 1, state)).0
    == 403
  let assert Ok(saved) = task_changes.current(hub.database, board)
  assert saved.state == reading
}

const repo =
  "{\"total_count\":1,\"incomplete_results\":false,\"items\":[{\"id\":42,\"full_name\":\"shop/prices\",\"private\":false,\"fork\":false,\"archived\":false}]}"

fn detail(pin: change_github.Pin) -> String {
  let side = fn(ref, sha) {
    json.object([
      #("repo", json.object([#("full_name", json.string("shop/prices"))])),
      #("ref", json.string(ref)),
      #("sha", json.string(sha)),
    ])
  }
  json.object([
    #("number", json.int(7)),
    #("state", json.string("open")),
    #("html_url", json.string("https://github.com/shop/prices/pull/7")),
    #("head", side(pin.branch, pin.head)),
    #("base", side(pin.base, pin.start)),
  ])
  |> json.to_string
}

fn runs(pin: change_github.Pin) -> String {
  "{\"total_count\":1,\"workflow_runs\":[{\"id\":87,\"workflow_id\":99,\"pull_requests\":[7],\"head_branch\":\""
  <> pin.branch
  <> "\",\"head_sha\":\""
  <> pin.head
  <> "\",\"event\":\"pull_request\",\"html_url\":\"https://github.com/shop/prices/actions/runs/87\",\"status\":\"completed\",\"conclusion\":\"success\"}]}"
}

pub fn a_refresh_preserves_the_binding_and_only_its_reader_can_finish_test() -> Nil {
  use hub <- tools_support.hub(Works)
  let hub = forge(hub)
  let person = company_people.someone(hub.database, "Owner").id
  let #(_, owner) = fixture.start(hub.context, person)
  let task = fixture.running(hub.context, owner)
  let board = "person/" <> person
  let operation = fixture.operation
  let assert Ok(pin) = change_github.pin(task, operation)
  let assert Ok(_) = task_changes.pin(hub.database, board, task, operation)
  let pending = "{\"pending\":true}"
  let assert Ok(_) = task_changes.save(hub.database, board, task, 0, pending)
  let #(_, other) = fixture.start(hub.context, person)
  let save = fn(turn, version, state) {
    fixture.change(hub.context, turn, fixture.save(task, version, state))
  }
  let begin = fn(turn, version, state) {
    fixture.change(hub.context, turn, [
      #("start", json.bool(True)),
      ..fixture.save(task, version, state)
    ])
  }
  let prefix = fn(response) {
    let assert #(200, body) = response
    support.text_of(body, "observation")
  }
  let encode = fn(rev, observer, evidence) {
    change_revision.encode(task, operation, pin, rev, observer, evidence)
  }
  let rev = change_revision.first(7, pin)
  let reading = encode(rev, other.id, None)
  let locate = prefix(begin(other, 1, pending))
  assert save(other, 2, reading).0 == 403
  let get = change_github.read_pull(pin, 7, "get")
  let pull = detail(pin)
  step(hub, other, locate <> "repo", change_github.search(pin), repo)
  step(hub, other, locate <> "detail", get, pull)
  // A valid lookup in a different turn is not this observation's result.
  step(
    hub,
    owner,
    locate <> "lookup",
    change_github.lookup(pin),
    "[" <> pull <> "]",
  )
  assert save(other, 2, reading).0 == 403
  step(
    hub,
    other,
    locate <> "lookup",
    change_github.lookup(pin),
    "[" <> pull <> "]",
  )
  assert save(other, 2, encode(change_revision.first(123, pin), other.id, None)).0
    == 403
  let ci = prefix(save(other, 2, reading))
  let evidence = Evidence([Check(99, 87, "success")], [])
  let seen = change_revision.finish(rev, [], evidence)
  let sample = encode(seen, other.id, None)
  let complete = encode(seen, other.id, Some(evidence))
  assert save(other, 3, complete).0 == 403
  assert save(other, 3, sample).0 == 403
  step(hub, other, ci <> "runs", change_github.actions(pin), runs(pin))
  let feedback = prefix(save(other, 3, sample))
  assert save(other, 4, complete).0 == 403
  step(
    hub,
    other,
    feedback <> "reviews",
    change_github.read_pull(pin, 7, "get_reviews"),
    "[]",
  )
  assert save(other, 4, complete).0 == 403
  step(hub, other, feedback <> "detail", get, pull)
  assert save(owner, 4, complete).0 == 403
  let forged = Evidence([Check(99, 987, "success")], [])
  assert save(other, 4, encode(seen, other.id, Some(forged))).0 == 403
  let assert #(200, saved) = save(other, 4, complete)
  assert support.text_of(saved, "state") == complete
  let _ = prefix(begin(other, 5, sample))
  // Even the same turn cannot replay its completed MCP journal on refresh.
  assert save(other, 6, sample).0 == 403
  assert begin(owner, 6, encode(seen, owner.id, None)).0 == 403
  let next =
    change_revision.advance(
      change_revision.Revision(..seen, interrupted: True),
      seen.head,
    )
  assert begin(owner, 6, encode(next, owner.id, None)).0 == 200
  assert save(owner, 7, complete).0 == 403
  let assert Ok(_) =
    mcp_hub.switch_server(
      mcp_hub.catalog(hub.database),
      "company",
      "forge",
      mcp_hub.off,
      "local",
    )
  Nil
}
