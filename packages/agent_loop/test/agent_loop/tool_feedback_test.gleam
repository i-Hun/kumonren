import agent_loop as loop
import agent_loop/real_shell
import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string

fn read(id: String) -> loop.ToolCall {
  loop.tool_call(id, "read", "{}")
}

fn ask(calls: List(loop.ToolCall)) -> loop.TurnEntry {
  loop.said(loop.assistant_message("", "", calls))
}

fn result(id: String, text: String) -> loop.TurnEntry {
  loop.said(loop.tool_result_message(id, text, None))
}

fn resume(
  entries: List(loop.TurnEntry),
  tools: List(loop.TurnTool),
  execute: fn(loop.ToolCall) -> loop.ToolReport,
) -> List(loop.TurnEntry) {
  request(entries, tools, execute).0
}

fn request(
  entries: List(loop.TurnEntry),
  tools: List(loop.TurnTool),
  execute: fn(loop.ToolCall) -> loop.ToolReport,
) -> #(List(loop.TurnEntry), List(loop.TurnEntry)) {
  let seen = process.new_subject()
  let ports =
    loop.turn_ports(
      complete: fn(request) {
        process.send(seen, list.map(request.messages, loop.said))
        Ok(loop.completion("done", "", [], loop.stopped))
      },
      record: fn(_, _, _) { Ok(Nil) },
      execute: fn(calls) { list.map(calls, execute) |> list.reverse },
      control: loop.continue_turn,
      steering: fn() { Ok([]) },
      steer_policy: loop.skip_batches,
    )
  let turn =
    loop.run_turn(ports, loop.turn_config(tools, 20, 10_000, 1000), entries)
  assert turn.end == loop.TurnFinished("done")
  let assert Ok(messages) = process.receive(seen, 0)
  #(turn.entries, messages)
}

fn content(entries: List(loop.TurnEntry), id: String) -> String {
  let assert Ok(text) =
    list.find_map(entries, fn(entry) {
      loop.read_entry(
        entry,
        said: fn(message) {
          loop.read_message(
            message,
            system: fn(_) { Error(Nil) },
            user: fn(_) { Error(Nil) },
            assistant: fn(_, _, _) { Error(Nil) },
            tool_result: fn(other, text, _) {
              case id == other {
                True -> Ok(text)
                False -> Error(Nil)
              }
            },
          )
        },
        dispatched: fn(_) { Error(Nil) },
        held: fn(_) { Error(Nil) },
      )
    })
  text
}

pub fn repeats_use_dispatches_and_raw_arguments_in_call_order_test() -> Nil {
  let entries = [
    ask([read("past"), read("skipped")]),
    result("past", "earlier conversation"),
    result("skipped", "not run"),
    ask([
      read("a"),
      loop.tool_call("b", "search", "{}"),
      loop.tool_call("c", "read", "{ }"),
      read("d"),
      read("e"),
      read("f"),
    ]),
  ]
  let execute = fn(call: loop.ToolCall) {
    loop.returned(call.id, "fresh " <> call.id)
  }
  let #(journal, shown) = request(entries, loop.sandbox_tools(), execute)
  list.each(["a", "b", "c", "d"], fn(id) {
    assert content(shown, id) == "fresh " <> id
  })
  list.each(["e", "f"], fn(id) {
    assert content(journal, id) == "fresh " <> id
    let text = content(shown, id)
    assert string.starts_with(text, "fresh " <> id <> "\n")
    assert string.contains(text, "repeat")
  })
  assert request(entries, loop.sandbox_tools(), fn(call) {
      loop.returned(call.id, content(journal, call.id))
    })
    == #(journal, shown)
}

fn twice() -> List(loop.TurnEntry) {
  [
    ask([read("a"), read("b")]),
    loop.dispatched("a"),
    loop.dispatched("b"),
    result("a", "one"),
    result("b", "two"),
  ]
}

pub fn restart_preserves_counts_and_images_without_cutting_the_result_test() -> Nil {
  let entries = list.append(twice(), [ask([read("third")])])
  let raw = string.repeat("é", 25_600)
  let #(journal, shown) =
    request(entries, loop.sandbox_tools(), fn(call) {
      loop.showed(call.id, raw, "photo")
    })
  let text = content(shown, "third")
  assert string.starts_with(text, raw)
  assert string.contains(text, "repeat")
  assert list.contains(
    shown,
    loop.said(loop.tool_result_message("third", text, Some("photo"))),
  )
  assert list.contains(
    journal,
    loop.said(loop.tool_result_message("third", raw, Some("photo"))),
  )
}

pub fn repeated_page_keeps_every_byte_and_offset_across_restart_test() -> Nil {
  let calls =
    list.map(["a", "b", "c"], fn(id) {
      loop.tool_call(id, "read_result", "{\"result\":7,\"offset\":0}")
    })
  let tools = [loop.shared_tool("read_result", "Read a page", json.object([]))]
  let part = string.repeat("x", 30_000)
  let page =
    part <> "MARKER" <> part <> "\n[from byte 0 of 90000; next offset 60006]"
  let #(journal, shown) =
    request([ask(calls)], tools, fn(call) { loop.returned(call.id, page) })
  assert content(journal, "c") == page
  let third = content(shown, "c")
  assert string.starts_with(third, page <> "\n")
  assert list.length(string.split(third, "repeat")) == 2
  // Restart after the results were saved, before the next model reply.
  let saved = list.take(journal, list.length(journal) - 1)
  assert request(saved, tools, fn(_) { panic as "already dispatched" })
    == #(journal, shown)
}

pub fn even_a_failed_or_interrupted_change_resets_the_count_test() -> Nil {
  let tools = [
    loop.recorded_tool("send", "Send", json.object([])),
    ..loop.sandbox_tools()
  ]
  use name <- list.each(["write", "send"])
  let change = loop.tool_call("change", name, "{}")
  let entries =
    list.append(twice(), [
      ask([change, read("skipped")]),
      loop.dispatched("change"),
      result("change", "failed"),
      result("skipped", "not run"),
      ask([read("first"), read("second"), read("third")]),
    ])
  let #(_, shown) =
    request(entries, tools, fn(call) { loop.returned(call.id, "new") })
  assert content(shown, "first") == "new"
  assert content(shown, "second") == "new"
  assert string.contains(content(shown, "third"), "repeat")
}

pub fn a_change_in_the_same_reply_resets_all_reads_test() -> Nil {
  let entries =
    list.append(twice(), [
      ask([loop.tool_call("change", "bash", "{}"), read("next")]),
    ])
  let #(_, shown) =
    request(entries, loop.sandbox_tools(), fn(call) {
      loop.returned(call.id, "new")
    })
  assert content(shown, "next") == "new"
}

fn edit(old: String) -> loop.ToolCall {
  loop.tool_call(
    "edit",
    "edit",
    json.to_string(
      json.object([
        #("path", json.string("f")),
        #("old_text", json.string(old)),
        #("new_text", json.string("changed")),
      ]),
    ),
  )
}

pub fn edit_miss_shows_nearest_numbered_multiline_text_without_writing_test() -> Nil {
  use directory <- real_shell.in_directory
  let run = fn(command, seconds) {
    Ok(real_shell.shell(directory, command, seconds))
  }
  let original = "unrelated\nname = gold\nsize = 30\nname = blue\nsize = 21\n"
  assert real_shell.shell(directory, "printf %s '" <> original <> "' > f", 5).exit_code
    == 0
  let call = edit("name = bleu\nsize = 21\n")
  let journal =
    resume([ask([call])], loop.sandbox_tools(), loop.run_sandbox_tool(run, _))
  let text = content(journal, "edit")
  assert string.contains(text, "old_text not found")
  assert string.contains(text, "4|name = blue\n5|size = 21")
  assert string.contains(text, "exactly")
  assert real_shell.shell(directory, "cat f", 5).text == original
}

pub fn edit_hints_are_ranked_and_bounded_test() -> Nil {
  use directory <- real_shell.in_directory
  let run = fn(command, seconds) {
    Ok(real_shell.shell(directory, command, seconds))
  }
  let lines =
    "alpha zero\nalpha one\nalpha two\nalpha three\nalpha four\nalpha five"
  let _ = real_shell.shell(directory, "printf %s '" <> lines <> "' > f", 5)
  let journal =
    resume(
      [ask([edit("alpha fife")])],
      loop.sandbox_tools(),
      loop.run_sandbox_tool(run, _),
    )
  let text = content(journal, "edit")
  assert string.contains(text, "old_text not found")
  let numbered =
    string.split(text, "\n") |> list.filter(string.contains(_, "|"))
  let assert [first, ..] = numbered
  assert first == "6|alpha five"
  assert list.length(numbered) <= 3
  assert string.code_unit_size(text) <= 1024
}

pub fn lost_preview_leaves_an_unknown_sandbox_outcome_test() -> Nil {
  let first = process.new_subject()
  process.send(first, Nil)
  let run = fn(_, _) {
    case process.receive(first, 0) {
      Ok(_) -> Ok(loop.sandbox_output("", 82, loop.exited, loop.whole))
      Error(_) -> Error(loop.sandbox_unavailable)
    }
  }
  let journal =
    resume([ask([edit("old")])], loop.sandbox_tools(), loop.run_sandbox_tool(
      run,
      _,
    ))
  assert loop.sandbox_outcome_unknown(content(journal, "edit"))
}

pub fn known_preview_failures_keep_the_edit_error_and_hide_output_test() -> Nil {
  use preview <- list.each([
    Error(loop.sandbox_refused("secret")),
    Error(loop.sandbox_not_running),
    Ok(loop.sandbox_output("secret", 81, loop.exited, loop.whole)),
    Ok(loop.sandbox_output("secret", 0, loop.timed_out, loop.whole)),
    Ok(loop.sandbox_output("secret", 0, loop.exited, loop.cut)),
  ])
  let first = process.new_subject()
  process.send(first, Nil)
  let run = fn(_, _) {
    case process.receive(first, 0) {
      Ok(_) -> Ok(loop.sandbox_output("", 82, loop.exited, loop.whole))
      Error(_) -> preview
    }
  }
  assert loop.run_sandbox_tool(run, edit("secrett"))
    == loop.errored(
      "edit",
      "old_text not found in f: it must match exactly, with spaces and line ends",
    )
}

pub fn long_unicode_fragments_fit_without_splitting_characters_test() -> Nil {
  let first = process.new_subject()
  process.send(first, Nil)
  let line = string.repeat("界", 500)
  let run = fn(_, _) {
    case process.receive(first, 0) {
      Ok(_) -> Ok(loop.sandbox_output("", 82, loop.exited, loop.whole))
      Error(_) ->
        Ok(loop.sandbox_output(
          string.repeat(line <> "\n", 4),
          0,
          loop.exited,
          loop.whole,
        ))
    }
  }
  let journal =
    resume(
      [ask([edit(line <> "!")])],
      loop.sandbox_tools(),
      loop.run_sandbox_tool(run, _),
    )
  let text = content(journal, "edit")
  assert string.contains(text, "1|界")
  assert !string.contains(text, "4|")
  assert !string.contains(text, "\u{FFFD}")
  assert string.code_unit_size(text) <= 1024
}

pub fn edit_cannot_read_when_only_edit_is_offered_test() -> Nil {
  let commands = process.new_subject()
  let run = fn(command, _) {
    process.send(commands, command)
    Ok(loop.sandbox_output("secret", 82, loop.exited, loop.whole))
  }
  let tools =
    list.filter(loop.sandbox_tools(), fn(tool) { tool.name == "edit" })
  let journal =
    resume([ask([edit("secrett")])], tools, loop.run_sandbox_tool(run, _))
  assert string.contains(content(journal, "edit"), "not found")
  assert !string.contains(content(journal, "edit"), "secret")
  let assert Ok(_) = process.receive(commands, 0)
  assert process.receive(commands, 0) == Error(Nil)
}

pub fn edit_miss_never_shows_binary_or_invalid_utf8_test() -> Nil {
  use directory <- real_shell.in_directory
  let run = fn(command, seconds) {
    Ok(real_shell.shell(directory, command, seconds))
  }
  use byte <- list.each(["\\0", "\\xff"])
  let _ = real_shell.shell(directory, "printf 'secret\\n" <> byte <> "' > f", 5)
  let journal =
    resume(
      [ask([edit("secrett")])],
      loop.sandbox_tools(),
      loop.run_sandbox_tool(run, _),
    )
  let text = content(journal, "edit")
  assert string.contains(text, "not found")
  assert !string.contains(text, "secret")
}
