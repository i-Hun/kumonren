import agent_loop
import engine/change_provider.{type Provider, Provider} as provider
import engine/commands
import engine/fake_hub
import engine/fake_sandbox
import engine/hub_client
import engine/launcher
import engine/personal
import engine/personal_script
import engine/worktree_scope
import gleam/bool
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string

const base = provider.base

const head = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

const newer = "cccccccccccccccccccccccccccccccccccccccc"

const url = provider.url

const repo = provider.repo

fn operation(pull: Int) -> String {
  json.object([
    #("owner", json.string("shop")),
    #("repo", json.string("prices")),
    #("repository_id", json.int(42)),
    #("base", json.string("main")),
    #("base_sha", json.string(base)),
    #("head_sha", json.string(head)),
    #("pull", json.int(pull)),
    #("workflows", json.array([99], json.int)),
  ])
  |> json.to_string
}

fn fake_prefix(version: Int) -> String {
  "observation-" <> int.to_string(version) <> "-"
}

fn field(body: String, key: String) -> String {
  let assert Ok(value) = json.parse(body, decode.at([key], decode.string))
  value
}

fn number(body: String, key: String) -> Int {
  let assert Ok(value) = json.parse(body, decode.at([key], decode.int))
  value
}

fn content(text: String, partial: Bool) -> fake_hub.Reply {
  let content =
    json.object([
      #("answer", json.string(text)),
      #("left_out", json.bool(partial)),
    ])
    |> json.to_string
  Ok(#(
    200,
    json.object([
      #("state", json.string("done")),
      #("content", json.string(content)),
    ])
      |> json.to_string,
  ))
}

type Journal {
  Journal(state: String, version: Int, writes: Int)
}

const empty = Journal("", 0, 0)

// Exercise the personal agent through its production turn transport. Only the
// Hub boundary is simulated. A lost create reply never supplies a PR number.
fn run(
  provider: Provider,
  pin: String,
  before: Journal,
  event: String,
  arguments: String,
) -> #(agent_loop.ToolReport, Journal) {
  let answer = content(_, False)
  let disk = process.new_subject()
  process.send(disk, before)
  let read = fn() { process.receive_forever(disk) }
  // An empty pin is a standing change that the hub has not completed yet.
  let completed = process.new_subject()
  process.send(completed, pin != "" && pin != unpublished)
  let reply = fn(saved: Journal) {
    process.send(disk, saved)
    let done = process.receive_forever(completed)
    process.send(completed, done)
    let #(current, reads) = case done {
      True ->
        case pin {
          "" -> #(operation(0), [])
          _ -> #(pin, [])
        }
      False -> #("", [
        tip("main"),
        tip(case pin == unpublished {
          True -> "missing"
          False -> provider.branch()
        }),
      ])
    }
    Ok(#(
      200,
      json.object([
        #("reads", json.array(reads, json.string)),
        #("task", json.string("task-9")),
        #("operation", json.string(current)),
        #("version", json.int(saved.version)),
        #("state", json.string(saved.state)),
        #("owner", json.bool(provider.owner)),
        #("observation", json.string(fake_prefix(saved.version))),
      ])
        |> json.to_string,
    ))
  }
  let send = fn(call: hub_client.Call) {
    case fake_hub.action(call) {
      "task-change" if call.body == "{}" -> reply(read())
      "task-change" ->
        case string.contains(call.body, "base_call") {
          True -> {
            let _ = process.receive_forever(completed)
            process.send(completed, True)
            reply(read())
          }
          False -> {
            let old = read()
            assert number(call.body, "version") == old.version
            assert field(call.body, "task") == "task-9"
            let state = field(call.body, "state")
            case provider.overlap && string.contains(state, newer) {
              True -> {
                // R1 observed B; R2 reads the withdrawn A before R1's CAS.
                let #(_, winner) =
                  run(provider.github(head), pin, old, "late A", "{}")
                process.send(disk, winner)
                Ok(#(409, "{\"error\":\"change_conflict\"}"))
              }
              False ->
                case
                  string.contains(call.body, "\"plan\":") && provider.revoked
                {
                  True -> {
                    process.send(disk, old)
                    Ok(#(403, "{\"error\":\"tool_denied\"}"))
                  }
                  False -> reply(Journal(state, old.version + 1, old.writes))
                }
            }
          }
        }
      "send" -> {
        let line = field(call.body, "arguments")
        case field(call.body, "tool") {
          "call_tools" -> {
            assert string.contains(line, "forge/create_pull_request")
            assert string.contains(line, head) && string.contains(line, base)
            Ok(#(200, "{\"state\":\"ready\",\"content\":\"in_order\"}"))
          }
          _ -> {
            assert json.parse(call.body, decode.at(["whole"], decode.bool))
              == Ok(True)
            case field(line, "tool") {
              "forge/search_repositories" ->
                case provider.repository {
                  "" -> Ok(#(200, hub_said("done", tool_error("502"))))
                  found -> answer(found)
                }
              "forge/get_commit" -> {
                let in_plan =
                  string.ends_with(field(call.body, "call_id"), "/3")
                use <- bool.lazy_guard(
                  in_plan && option.is_some(provider.head_read),
                  fn() {
                    let assert Some(body) = provider.head_read
                    Ok(#(200, body))
                  },
                )
                use <- bool.guard(
                  string.contains(line, "missing"),
                  // What the hub records for a tool that answered with an error.
                  Ok(#(
                    200,
                    "{\"state\":\"done\",\"content\":\"{\\\"error\\\":\\\"no ref\\\"}\"}",
                  )),
                )
                let sha = case string.contains(line, provider.branch()) {
                  True -> head
                  False -> base
                }
                answer(
                  "{\"sha\":\""
                  <> sha
                  <> "\",\"html_url\":\""
                  <> provider.commit_repo
                  <> "/commit/"
                  <> sha
                  <> "\"}",
                )
              }
              "forge/list_pull_requests" -> {
                assert string.contains(line, "shop:" <> provider.branch())
                let saved = read()
                process.send(disk, saved)
                case saved.writes == 0 {
                  True -> answer(provider.pulls)
                  False -> answer("[" <> provider.detail <> "]")
                }
              }
              "forge/create_pull_request" -> {
                let saved = read()
                assert saved.state != ""
                process.send(disk, Journal(..saved, writes: saved.writes + 1))
                Ok(#(200, "{\"state\":\"unknown\",\"content\":\"lost\"}"))
              }
              "forge/actions_list" -> {
                let saved = read()
                process.send(disk, saved)
                assert field(call.body, "call_id")
                  == fake_prefix(saved.version) <> "runs"
                content(provider.runs, provider.partial)
              }
              "forge/pull_request_read" ->
                case string.contains(line, "get_reviews") {
                  True -> answer(provider.reviews)
                  False -> answer(provider.detail)
                }
              other -> panic as other
            }
          }
        }
      }
      other -> panic as other
    }
  }
  let seen = process.new_subject()
  let sandbox =
    fake_sandbox.start(in: launcher.Running, seen:, answer: fn(_) {
      fake_sandbox.printed("")
    })
  let turn =
    hub_client.Turn(
      ..personal_script.claimed,
      tools: ["call_tools", "call_tool"],
      question: event,
    )
  let door = commands.start(open: 0)
  let agent =
    personal.assignment(send, turn, sandbox.launcher, door, worktree_scope.Home)
  let report =
    agent.execute(agent_loop.tool_call("call", "task_change", arguments))
  commands.end(door)
  assert personal_script.received(seen) == []
  #(report, read())
}

const unpublished = "unpublished"

fn tip(ref: String) -> String {
  json.object([
    #("tool", json.string("forge/get_commit")),
    #("arguments", json.object([#("sha", json.string(ref))])),
  ])
  |> json.to_string
}

pub fn a_standing_change_is_completed_then_opened_once_test() -> Nil {
  let absent = provider.Provider(..provider.github(head), pulls: "[]")
  let #(_, journal) = run(absent, "", empty, "opening", "{}")
  assert journal.writes == 1
}

pub fn an_unpublished_branch_is_not_opened_test() -> Nil {
  let #(report, journal) =
    run(provider.github(head), unpublished, empty, "opening", "{}")
  assert string.contains(string.inspect(report), "Publish your commits")
  assert journal == empty
}

pub fn lost_create_is_recovered_by_readback_and_events_only_refresh_test() -> Nil {
  let first = Provider(..provider.github(head), pulls: "[]")
  let #(report, saved) = run(first, operation(0), empty, "publish", "{}")
  assert saved.writes == 1
  assert agent_loop.report_outcome(report) == "returned"
  assert number(saved.state, "number") == 7
  assert field(saved.state, "head") == head
  assert !string.contains(saved.state, "APPROVED")
  assert string.contains(saved.state, "CHANGES_REQUESTED")
  let wake = Provider(..provider.github(head), owner: False)
  let #(_, duplicate) = run(wake, operation(0), saved, "opened", "{}")
  assert duplicate.state == saved.state
  assert duplicate.writes == 1
  let wake =
    Provider(
      ..provider.github(newer),
      owner: False,
      runs: provider.checks(head, [87]),
      reviews: provider.feedback(head),
    )
  let #(_, moved) =
    run(wake, operation(0), duplicate, "synchronize with " <> head, "{}")
  assert field(moved.state, "head") == newer
  assert !string.contains(moved.state, "success")
  assert !string.contains(moved.state, "CHANGES_REQUESTED")
  assert number(moved.state, "generation") > number(saved.state, "generation")
  let #(_, late) = run(wake, operation(0), moved, "opened at " <> head, "{}")
  assert late.state == moved.state
  assert late.writes == 1
}

pub fn restart_after_lost_send_and_empty_read_only_reconciles_test() -> Nil {
  let lost = Provider(..provider.github(head), pulls: "[]", detail: "")
  let #(unknown, pending) = run(lost, operation(0), empty, "open", "{}")
  assert agent_loop.report_outcome(unknown) == "errored"
  assert pending.writes == 1
  let #(still_unknown, again) = run(lost, operation(0), pending, "wake", "{}")
  assert agent_loop.report_outcome(still_unknown) == "errored"
  assert again.writes == 1
  let #(found, saved) =
    run(provider.github(head), operation(0), again, "wake", "{}")
  assert agent_loop.report_outcome(found) == "returned"
  assert saved.writes == 1
  assert number(saved.state, "number") == 7
}

pub fn returning_to_an_earlier_sha_does_not_revive_its_agent_review_test() -> Nil {
  let #(_, first) =
    run(provider.github(head), operation(7), empty, "wake", "{}")
  let moved =
    Provider(..provider.github(newer), runs: provider.checks(newer, [88]))
  let #(_, next) = run(moved, operation(7), first, "wake", "{}")
  assert string.contains(next.state, "\"run\":88")
  // A new lease advances the CAS version without replacing the evidence.
  let reclaimed = Journal(..next, version: next.version + 1)
  let #(_, back) =
    run(provider.github(head), operation(7), reclaimed, "wake", "{}")
  assert field(first.state, "revision") != field(next.state, "revision")
  assert field(first.state, "revision") != field(back.state, "revision")
  assert !string.contains(back.state, "success")
  assert string.contains(back.state, "pending")
  let #(_, same) = run(provider.github(head), operation(7), back, "same", "{}")
  assert !string.contains(same.state, "success")
  let absent =
    Provider(..provider.github(head), runs: provider.checks(head, []))
  let #(_, baseline) = run(absent, operation(7), reclaimed, "early", "{}")
  let #(_, late) =
    run(provider.github(head), operation(7), baseline, "late old run", "{}")
  assert !string.contains(late.state, "success")
  let fresh =
    Provider(..provider.github(head), runs: provider.checks(head, [87, 89]))
  let #(_, updated) = run(fresh, operation(7), same, "new run", "{}")
  assert string.contains(updated.state, "\"run\":89")
  assert string.contains(updated.state, "success")
}

pub fn a_run_seen_before_its_head_arrives_cannot_pass_that_head_test() -> Nil {
  let pin = operation(7)
  let runs = provider.checks(newer, [88])
  let #(_, first) =
    run(Provider(..provider.github(head), runs:), pin, empty, "A", "{}")
  assert string.contains(first.state, "pending")
  let #(_, moved) =
    run(Provider(..provider.github(newer), runs:), pin, first, "B", "{}")
  assert field(moved.state, "head") == newer
  assert !string.contains(moved.state, "success")
  assert string.contains(moved.state, "pending")
  let fresh =
    Provider(..provider.github(newer), runs: provider.checks(newer, [88, 89]))
  let #(_, passed) = run(fresh, pin, moved, "new run", "{}")
  assert string.contains(passed.state, "\"run\":89")
  assert string.contains(passed.state, "success")
  let broken = Provider(..provider.github(head), runs:, reviews: "not a list")
  let #(error, interrupted) = run(broken, pin, empty, "A", "{}")
  assert agent_loop.report_outcome(error) == "errored"
  let #(_, retry) =
    run(Provider(..provider.github(newer), runs:), pin, interrupted, "B", "{}")
  assert field(retry.state, "head") == newer
  assert string.contains(retry.state, "pending")
}

pub fn superseding_a_reader_that_saw_another_head_invalidates_approval_test() -> Nil {
  let pin = operation(7)
  let #(_, first) = run(provider.github(head), pin, empty, "wake", "{}")
  let race = Provider(..provider.github(newer), overlap: True)
  let #(report, winner) = run(race, pin, first, "B", "{}")
  assert agent_loop.report_outcome(report) == "errored"
  assert field(winner.state, "head") == head
  assert field(winner.state, "revision") != field(first.state, "revision")
  assert !string.contains(winner.state, "success")
}

pub fn denied_repository_or_revocation_never_reaches_create_test() -> Nil {
  let clean = Provider(..provider.github(head), pulls: "[]")
  list.each(
    [
      Provider(..clean, revoked: True),
      Provider(..clean, commit_repo: "https://github.com/other/prices"),
      Provider(..clean, owner: False),
      Provider(..clean, repository: string.replace(repo, "42", "43")),
      Provider(..clean, repository: string.replace(repo, "false", "true")),
      Provider(
        ..clean,
        repository: string.replace(repo, "shop/prices", "bad/prices"),
      ),
    ],
    fn(provider) {
      let #(report, after) = run(provider, operation(0), empty, "open", "{}")
      assert after.writes == 0
      assert agent_loop.report_outcome(report) == "errored"
    },
  )
  let #(_, after) =
    run(clean, operation(0), empty, "open", "{\"task\":\"other\"}")
  assert after == empty
}

pub fn ambiguity_forks_and_partial_reads_are_not_evidence_test() -> Nil {
  let good = provider.github(head)
  let #(report, saved) = run(good, operation(7), empty, "refresh", "{}")
  assert agent_loop.report_outcome(report) == "returned"
  assert string.contains(saved.state, "success")
  list.each(
    [
      Provider(..good, partial: True),
      Provider(..good, runs: string.replace(good.runs, "[7]", "[8]")),
      Provider(
        ..good,
        runs: string.replace(good.runs, url, "https://github.com/bad/prices"),
      ),
      Provider(
        ..good,
        detail: string.replace(good.detail, "shop/prices", "bad/prices"),
      ),
      Provider(
        ..good,
        detail: string.replace(good.detail, "/pull/7", "/pull/8"),
      ),
      Provider(
        ..good,
        runs: string.replace(good.runs, "total_count\":1", "total_count\":2"),
      ),
      Provider(
        ..good,
        reviews: string.replace(good.reviews, "/pull/7", "/pull/8"),
      ),
    ],
    fn(provider) {
      let #(report, after) = run(provider, operation(7), saved, "refresh", "{}")
      assert agent_loop.report_outcome(report) == "errored"
      assert !string.contains(after.state, "success")
      assert after.writes == 0
    },
  )
  let ambiguous =
    Provider(..good, pulls: "[" <> good.detail <> "," <> good.detail <> "]")
  let #(report, after) = run(ambiguous, operation(0), empty, "open", "{}")
  assert agent_loop.report_outcome(report) == "errored"
  assert after.writes == 0
}

fn hub_said(state: String, content: String) -> String {
  json.object([
    #("state", json.string(state)),
    #("content", json.string(content)),
  ])
  |> json.to_string
}

fn tool_error(why: String) -> String {
  json.object([#("error", json.string(why))]) |> json.to_string
}

const unanswered = "GitHub did not answer, so nothing was opened"

const unopened = "nothing was opened in this attempt"

/// The model is told the same at each call, and a later turn opens one.
fn stops_then_opens(head_read: String, expected: String) -> Nil {
  let clean = Provider(..provider.github(head), pulls: "[]")
  let broken = Provider(..clean, head_read: Some(head_read))
  let #(first, journal) = run(broken, operation(0), empty, "open", "{}")
  assert agent_loop.report_outcome(first) == "errored"
  assert string.contains(string.inspect(first), expected)
  assert string.contains(string.inspect(first), "Do not ask the person")
  assert string.contains(string.inspect(first), "finish the answer now")
  assert journal == empty
  let #(second, journal) = run(broken, operation(0), journal, "again", "{}")
  assert string.inspect(second) == string.inspect(first)
  assert journal == empty
  let #(_, journal) = run(clean, operation(0), journal, "next turn", "{}")
  assert journal.writes == 1
}

pub fn a_failed_head_read_in_the_plan_is_left_to_the_next_attempt_test() -> Nil {
  stops_then_opens(
    hub_said("done", tool_error("failed to get commit: 502 Bad Gateway")),
    unanswered,
  )
}

pub fn a_permanent_refusal_of_github_is_not_named_silence_test() -> Nil {
  list.each(
    [
      #("401 Bad credentials", "GitHub credential"),
      #("404 Not Found", "no access"),
      #("422 No commit found for SHA: main", "does not accept"),
    ],
    fn(refusal) {
      let #(why, next) = refusal
      let head_read =
        hub_said(
          "done",
          tool_error(
            "failed to get commit: GET https://api.github.com/x: "
            <> why
            <> " []",
          ),
        )
      let broken = Provider(..provider.github(head), head_read: Some(head_read))
      let #(report, journal) = run(broken, operation(0), empty, "open", "{}")
      assert agent_loop.report_outcome(report) == "errored"
      let said = string.inspect(report)
      assert string.contains(said, "GitHub refused")
      assert string.contains(said, "HTTP " <> string.slice(why, 0, 3))
      assert string.contains(said, next)
      assert !string.contains(said, "did not answer")
      assert journal == empty
    },
  )
}

/// A replay can come back without a cause, like a refusal of the hub.
pub fn a_stopped_read_without_a_cause_claims_none_test() -> Nil {
  list.each(
    [
      hub_said("unknown", "outcome unknown"),
      hub_said("done", "not made: the call before it did not succeed"),
      hub_said("done", "not sent: the hub refused it: turn_over"),
    ],
    fn(head_read) {
      stops_then_opens(head_read, unopened)
      let broken = Provider(..provider.github(head), head_read: Some(head_read))
      let #(report, _) = run(broken, operation(0), empty, "open", "{}")
      assert !string.contains(string.inspect(report), "GitHub did not answer")
    },
  )
}

pub fn a_failed_plan_check_keeps_its_message_test() -> Nil {
  let broken =
    Provider(
      ..provider.github(head),
      head_read: Some(hub_said(
        "done",
        tool_error("the check of the plan failed: /sha is not the head"),
      )),
    )
  let #(report, journal) = run(broken, operation(0), empty, "open", "{}")
  assert string.contains(string.inspect(report), "incomplete provider read")
  assert journal == empty
}

pub fn a_failed_repository_read_before_the_plan_says_the_same_test() -> Nil {
  let broken = Provider(..provider.github(head), repository: "", pulls: "[]")
  let #(report, journal) = run(broken, operation(0), empty, "open", "{}")
  assert string.contains(string.inspect(report), unanswered)
  assert journal == empty
}
