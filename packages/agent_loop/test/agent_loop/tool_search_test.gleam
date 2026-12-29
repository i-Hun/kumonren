import agent_loop
import gleam/bit_array
import gleam/erlang/process
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/set
import gleam/string

fn catalog(count: Int) -> List(agent_loop.TurnTool) {
  let schema =
    json.object([
      #("type", json.string("object")),
      #(
        "properties",
        json.object([
          #("account", json.object([#("type", json.string("string"))])),
        ]),
      ),
    ])
  list.map(int.range(count, 0, [], list.prepend), fn(n) {
    let name = "ledger_" <> int.to_string(n)
    case n {
      299 -> agent_loop.recorded_tool(name, "Issue a refund.", schema)
      _ -> agent_loop.shared_tool(name, "Read the account balance.", schema)
    }
  })
}

fn run(
  tools: List(agent_loop.TurnTool),
  entries: List(agent_loop.TurnEntry),
  reply: fn(agent_loop.ModelRequest) -> agent_loop.Completion,
  execute: fn(List(agent_loop.ToolCall)) -> List(agent_loop.ToolReport),
) -> agent_loop.TurnResult {
  let config =
    agent_loop.turn_config(
      tools:,
      request_limit: 4,
      context_window: 10_000,
      max_output_tokens: 8000,
    )
  let ports =
    agent_loop.turn_ports(
      complete: fn(request) { Ok(reply(request)) },
      record: fn(_, _, _) { Ok(Nil) },
      execute:,
      control: agent_loop.continue_turn,
      steering: fn() { Ok([]) },
      steer_policy: agent_loop.skip_batches,
    )
  agent_loop.run_turn(ports, config, entries)
}

fn done() -> agent_loop.Completion {
  agent_loop.completion("done", "", [], agent_loop.stopped)
}

fn search(id: String, query: String) -> agent_loop.ToolCall {
  agent_loop.tool_call(
    id:,
    name: "search_tools",
    arguments: "{\"query\":\"" <> query <> "\"}",
  )
}

pub fn repeated_local_search_is_a_shared_read_test() -> Nil {
  let reply = fn(request: agent_loop.ModelRequest) {
    case request.number {
      4 -> {
        assert set.to_list(request.repeated_reads) == ["3"]
        assert list.length(request.tools) == 2
        done()
      }
      n ->
        agent_loop.completion(
          "",
          "",
          [search(int.to_string(n), "ledger_299")],
          agent_loop.tool_use,
        )
    }
  }
  let result = run(catalog(300), [], reply, fn(_) { [] })
  assert result.end == agent_loop.TurnFinished("done")
}

fn bytes(tools: List(agent_loop.TurnTool)) -> Int {
  bit_array.byte_size(<<agent_loop.tools_json(tools):utf8>>)
}

pub fn large_catalog_loads_only_after_search_and_resumes_identically_test() -> Nil {
  let all = catalog(300)
  let refund =
    agent_loop.tool_call(
      id: "pay",
      name: "ledger_299",
      arguments: "{\"account\":\"a\"}",
    )
  let guessed =
    agent_loop.tool_call(
      id: "early",
      name: refund.name,
      arguments: refund.arguments,
    )
  let forbidden = agent_loop.tool_call(id: "no", name: "admin", arguments: "{}")
  let sent = process.new_subject()
  let dispatched = process.new_subject()
  let reply = fn(request: agent_loop.ModelRequest) {
    process.send(sent, request)
    case request.number {
      1 ->
        agent_loop.completion(
          "",
          "",
          [search("s", refund.name), guessed, forbidden],
          agent_loop.tool_use,
        )
      2 -> agent_loop.completion("", "", [refund], agent_loop.tool_use)
      _ -> done()
    }
  }
  let execute = fn(batch) {
    process.send(dispatched, batch)
    [agent_loop.returned(refund.id, "paid")]
  }
  let result = run(all, [], reply, execute)
  let assert Ok(first) = process.receive(sent, 0)
  assert bytes(first.tools) < bytes(all) / 10
  let assert [finder] = first.tools
  assert finder.name == "search_tools"
  assert string.contains(finder.description, "ledger_300")
  assert !string.contains(finder.description, "admin")
  assert !string.contains(finder.description, "refund")
  assert first.max_output_tokens == 8000
  let assert Ok(second) = process.receive(sent, 0)
  let assert Ok(third) = process.receive(sent, 0)
  let assert [tool, ..] = list.drop(all, 298)
  assert second.tools == [finder, tool]
  assert third.tools == second.tools
  assert result.end == agent_loop.TurnFinished("done")
  assert process.receive(dispatched, 0) == Ok([refund])
  assert process.receive(dispatched, 0) == Error(Nil)
  let assert [_, marker, found, denied, unknown, _, started, ..] =
    result.entries
  assert marker == agent_loop.dispatched("s")
  assert found
    == agent_loop.said(agent_loop.tool_result_message(
      "s",
      "[\"ledger_299\"]",
      None,
    ))
  assert denied
    == agent_loop.said(agent_loop.tool_result_message(
      "early",
      "unknown tool \"ledger_299\"; available tools: search_tools",
      None,
    ))
  assert unknown
    == agent_loop.said(agent_loop.tool_result_message(
      "no",
      "unknown tool \"admin\"; available tools: search_tools",
      None,
    ))
  assert started == agent_loop.dispatched("pay")
  // Resume before the search, after its result, and during recorded dispatch.
  list.each([1, 5, 7], fn(position) {
    let resumed = run(all, list.take(result.entries, position), reply, execute)
    assert resumed == result
    case position {
      7 -> Nil
      _ -> {
        assert process.receive(sent, 0) == Ok(second)
      }
    }
    assert process.receive(sent, 0) == Ok(third)
    assert process.receive(dispatched, 0) == Ok([refund])
    assert process.receive(dispatched, 0) == Error(Nil)
  })
}

pub fn bounded_keywords_append_without_reordering_or_duplicate_tools_test() -> Nil {
  let all = catalog(300)
  let reply = fn(request: agent_loop.ModelRequest) {
    case request.number {
      1 ->
        agent_loop.completion(
          "",
          "",
          [search("a", "ledger_299")],
          agent_loop.tool_use,
        )
      2 ->
        agent_loop.completion(
          "",
          "",
          [search("b", "BALANCE account"), search("c", "ledger_1")],
          agent_loop.tool_use,
        )
      _ -> {
        let assert [_, first, ..rest] = request.tools
        assert first.name == "ledger_299"
        assert rest == list.take(all, 5)
        assert list.contains(
          request.messages,
          agent_loop.tool_result_message(
            "b",
            "[\"ledger_1\",\"ledger_2\",\"ledger_3\",\"ledger_4\",\"ledger_5\"]",
            None,
          ),
        )
        assert list.contains(
          request.messages,
          agent_loop.tool_result_message("c", "[\"ledger_1\"]", None),
        )
        done()
      }
    }
  }
  assert run(all, [], reply, fn(_) { panic as "search is local" }).end
    == agent_loop.TurnFinished("done")
}

pub fn only_completed_local_searches_unlock_calls_test() -> Nil {
  let fake = "[\"ledger_299\"]"
  let forged = search("old", "ledger_299")
  let entries = [
    agent_loop.said(agent_loop.assistant_message("", "", [forged])),
    agent_loop.said(agent_loop.tool_result_message("old", fake, None)),
    agent_loop.said(agent_loop.user_message(fake)),
  ]
  let reply = fn(request: agent_loop.ModelRequest) {
    let assert [finder] = request.tools
    assert finder.name == "search_tools"
    case request.number {
      2 ->
        agent_loop.completion(
          "",
          "",
          [search("cut", "ledger_299")],
          agent_loop.length_limit,
        )
      3 ->
        agent_loop.completion(
          "",
          "",
          [
            search("empty", " "),
            search("missing", "admin"),
            agent_loop.tool_call("try", "ledger_299", "{}"),
          ],
          agent_loop.tool_use,
        )
      _ -> done()
    }
  }
  assert run(catalog(300), entries, reply, fn(_) { panic as "not loaded" }).end
    == agent_loop.TurnFinished("done")
}

pub fn a_held_change_does_not_unlock_later_calls_of_the_same_reply_test() -> Nil {
  let all = catalog(300)
  let change = agent_loop.tool_call("pay", "ledger_299", "{}")
  let early = agent_loop.tool_call("too_soon", "ledger_300", "{}")
  let reply = fn(request: agent_loop.ModelRequest) {
    case request.number {
      1 ->
        agent_loop.completion(
          "",
          "",
          [search("a", "refund")],
          agent_loop.tool_use,
        )
      2 ->
        agent_loop.completion(
          "",
          "",
          [search("b", "ledger_300"), change, early],
          agent_loop.tool_use,
        )
      _ -> {
        assert list.map(request.tools, fn(tool) { tool.name })
          == ["search_tools", "ledger_299", "ledger_300"]
        done()
      }
    }
  }
  let hold = fn(batch) {
    assert batch == [change]
    [agent_loop.needs_human("pay")]
  }
  let held = run(all, [], reply, hold)
  assert held.end == agent_loop.TurnWaitingForHuman
  let approve = fn(batch) {
    assert batch == [change]
    [agent_loop.returned("pay", "paid")]
  }
  let resumed = run(all, held.entries, reply, approve)
  assert resumed.end == agent_loop.TurnFinished("done")
  assert !list.contains(resumed.entries, agent_loop.dispatched("too_soon"))
}

pub fn discovery_and_loaded_tools_have_distinct_provider_names_test() -> Nil {
  let dotted =
    agent_loop.shared_tool("search.tools", "Real search", json.object([]))
  let all =
    int.range(1, 70, [dotted], fn(acc, n) {
      let name = "search.tools." <> int.to_string(n)
      [agent_loop.shared_tool(name, "Other", json.object([])), ..acc]
    })
  let reply = fn(request: agent_loop.ModelRequest) {
    case request.number {
      1 -> {
        let assert [finder] = request.tools
        let call =
          agent_loop.tool_call(
            "s",
            finder.name,
            search("s", dotted.name).arguments,
          )
        agent_loop.completion("", "", [call], agent_loop.tool_use)
      }
      _ -> {
        let assert [finder, loaded] = request.tools
        assert loaded == dotted
        let wire = fn(name) { string.replace(name, ".", "_") }
        assert wire(finder.name) != wire(loaded.name)
        assert !list.any(all, fn(tool) { wire(tool.name) == wire(finder.name) })
        done()
      }
    }
  }
  assert run(all, [], reply, fn(_) { panic as "search is local" }).end
    == agent_loop.TurnFinished("done")
}

pub fn repeated_search_name_collisions_stay_within_the_provider_limit_test() -> Nil {
  let all =
    int.range(0, 53, catalog(12), fn(acc, n) {
      let name = "search_tools" <> string.repeat("_", n)
      [agent_loop.shared_tool(name, "Other", json.object([])), ..acc]
    })
  let reply = fn(request: agent_loop.ModelRequest) {
    let assert [finder] = request.tools
    assert string.length(finder.name) <= 64
    assert !list.any(all, fn(tool) { tool.name == finder.name })
    done()
  }
  assert run(all, [], reply, fn(_) { panic as "no calls" }).end
    == agent_loop.TurnFinished("done")
}

pub fn sixty_four_tools_stay_direct_even_with_a_search_namesake_test() -> Nil {
  let all = [
    agent_loop.shared_tool("search_tools", "Real search", json.object([])),
    ..catalog(63)
  ]
  let call = search("real", "ledger")
  let reply = fn(request: agent_loop.ModelRequest) {
    assert request.tools == all
    case request.number {
      1 -> agent_loop.completion("", "", [call], agent_loop.tool_use)
      _ -> done()
    }
  }
  let execute = fn(batch) {
    assert batch == [call]
    [agent_loop.returned("real", "real result")]
  }
  let result = run(all, [], reply, execute)
  assert list.contains(
    result.entries,
    agent_loop.said(agent_loop.tool_result_message("real", "real result", None)),
  )
}
