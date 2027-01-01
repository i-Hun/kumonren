//// What goes to the hub beside the events of the real turn loop.

import agent_loop
import engine/board_request
import engine/fake_hub
import engine/fake_sandbox
import engine/files
import engine/hub_client.{type Call}
import engine/journal
import engine/launcher
import engine/model_profile
import engine/personal_script
import engine/skills
import engine/task_checkout
import engine/tools
import engine/turn
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string

fn records(hub: fake_hub.Hub) -> List(Call) {
  list.filter(hub.calls(), fn(call) { fake_hub.action(call) == "events" })
}

fn fake_launcher() -> launcher.Launcher {
  let seen = process.new_subject()
  let fake =
    fake_sandbox.start(in: launcher.Running, seen:, answer: fn(_) {
      fake_sandbox.printed("")
    })
  fake.launcher
}

pub fn only_discovery_openings_carry_the_search_version_test() -> Nil {
  let opening = fn(count) {
    let hub = fake_hub.start(fn(_, _) { panic as "only journal writes" })
    let offered =
      int.range(0, count, [], fn(acc, n) {
        let name = "tool_" <> int.to_string(n)
        [agent_loop.shared_tool(name, "Read", json.object([])), ..acc]
      })
    let config = agent_loop.turn_config(offered, 3, 0, 0)
    let entries = [agent_loop.said(agent_loop.user_message("go"))]
    let assert Ok(Nil) =
      journal.record(
        hub.send,
        personal_script.claimed,
        0,
        entries,
        journal.Opening(config),
        [],
      )
    let assert [call] = records(hub)
    let marker =
      decode.optional_field("tool_search", "", decode.string, decode.success)
    json.parse(call.body, decode.at(["replay"], marker))
  }
  assert opening(64) == Ok("")
  assert opening(65) == Ok("v1")
}

pub fn opening_saves_only_the_model_profile_limits_and_tools_test() -> Nil {
  let task = agent_loop.task(report_a: "a", report_b: "b")
  let read_result =
    list.filter(tools.results(), fn(tool) { tool.name == "read_result" })
  let personal =
    list.flatten([
      agent_loop.sandbox_tools(),
      files.offered(),
      task_checkout.offered(personal_script.claimed),
      [board_request.tool()],
      [skills.tool()],
      read_result,
    ])
  use #(reports, profile, offered) <- list.each([
    #([], "personal", personal),
    #(["a", "b"], "compare_reports", tools.all(task)),
  ])
  let hub = fake_hub.start(fn(_, _) { personal_script.says("done") })
  let sandbox =
    hub_client.Sandbox(
      "http://launcher",
      "local",
      "sandbox-secret",
      hub_client.Kept,
    )
  let _ =
    turn.run_with(
      hub.send,
      fn(_) { fake_launcher() },
      hub_client.Turn(
        ..personal_script.claimed,
        reports:,
        sandbox: Some(sandbox),
      ),
      model_pause_ms: 0,
      stop_limit_ms: 0,
      steer_policy: agent_loop.skip_batches,
      draining: fn() { False },
    )
  let assert [opening, ..] = records(hub)
  assert !string.contains(opening.body, personal_script.claimed.token)
  assert !string.contains(opening.body, sandbox.key)
  assert !string.contains(opening.body, sandbox.url)
  let tool = {
    use name <- decode.field("name", decode.string)
    use description <- decode.field("description", decode.string)
    use parameters <- decode.field("parameters", decode.string)
    use exclusive <- decode.field("exclusive", decode.bool)
    decode.success(#(name, description, parameters, exclusive))
  }
  let snapshot = {
    use kind <- decode.field("kind", decode.string)
    use model <- decode.field("model", decode.string)
    use profile <- decode.field("profile", decode.string)
    use reports <- decode.field("reports", decode.list(decode.string))
    use limit <- decode.field("request_limit", decode.int)
    use window <- decode.field("context_window", decode.int)
    use output <- decode.field("max_output_tokens", decode.int)
    use tools <- decode.field("tools", decode.list(tool))
    decode.success(#(
      kind,
      model,
      profile,
      reports,
      limit,
      window,
      output,
      tools,
    ))
  }
  let expected =
    list.map(offered, fn(tool) {
      #(
        tool.name,
        tool.description,
        json.to_string(tool.parameters),
        list.contains(
          [
            "write",
            "edit",
            "bash",
            "process",
            "get_file",
            "send_file",
            "task_checkout",
            "tasks",
            "skills",
          ],
          tool.name,
        ),
      )
    })
  assert json.parse(opening.body, decode.at(["replay"], snapshot))
    == Ok(#(
      "opening",
      personal_script.claimed.model,
      profile,
      reports,
      10_000,
      0,
      0,
      expected,
    ))
}

/// Only executed calls have reports. The loop refuses the unknown tool itself
/// and makes repeated ids unique before dispatch.
pub fn completions_and_reports_belong_to_their_own_journal_batches_test() -> Nil {
  let hub =
    fake_hub.start(fn(action, call) {
      case action, call.key {
        "model-calls", "model-1" -> personal_script.asks("missing", [])
        "model-calls", "model-2" -> personal_script.asks("read_result", [])
        "model-calls", "model-3" -> personal_script.asks("list_results", [])
        "model-calls", _ -> personal_script.says("the answer")
        "list-results", _ -> Ok(#(200, "{\"results\":[]}"))
        _, _ -> Ok(#(200, "{}"))
      }
    })
  // The free profile has `list_results`.
  let end =
    turn.run_with(
      hub.send,
      fn(_) { fake_launcher() },
      hub_client.Turn(..personal_script.claimed, profile: model_profile.Free),
      model_pause_ms: 0,
      stop_limit_ms: 5000,
      steer_policy: agent_loop.skip_batches,
      draining: fn() { False },
    )
  assert end == turn.Answered
  let assert [_, ..batches] = records(hub)
  let actual =
    list.map(batches, fn(call) {
      let assert Ok(replay) =
        json.parse(call.body, decode.at(["replay"], decode.dynamic))
      #(call.key, replay)
    })
  // The metadata contains no copy of a call, its result, or the answer.
  let expected = [
    #(
      "journal-2",
      "{\"kind\":\"completion\",\"number\":1,\"max_output_tokens\":0,\"finish\":\"tool_use\"}",
    ),
    #("journal-3", "{\"kind\":\"record\"}"),
    #(
      "journal-4",
      "{\"kind\":\"completion\",\"number\":2,\"max_output_tokens\":0,\"finish\":\"tool_use\"}",
    ),
    #("journal-5", "{\"kind\":\"record\"}"),
    #(
      "journal-6",
      "{\"kind\":\"reports\",\"reports\":[{\"call_id\":\"call_dup1\",\"outcome\":\"errored\"}]}",
    ),
    #(
      "journal-7",
      "{\"kind\":\"completion\",\"number\":3,\"max_output_tokens\":0,\"finish\":\"tool_use\"}",
    ),
    #("journal-8", "{\"kind\":\"record\"}"),
    #(
      "journal-9",
      "{\"kind\":\"reports\",\"reports\":[{\"call_id\":\"call_dup2\",\"outcome\":\"returned\"}]}",
    ),
    #(
      "journal-10",
      "{\"kind\":\"completion\",\"number\":4,\"max_output_tokens\":0,\"finish\":\"stop\"}",
    ),
  ]
  assert actual
    == list.map(expected, fn(pair) {
      let assert Ok(replay) = json.parse(pair.1, decode.dynamic)
      #(pair.0, replay)
    })
}
