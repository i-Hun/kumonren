//// Behaviour of the loop with a scripted model. No network, no database.

import agent_loop
import agent_loop/compare_reports/handler
import agent_loop/compare_reports/prompt
import agent_loop/domain
import agent_loop/ports
import agent_loop/script
import agent_loop/support
import gleam/erlang/process
import gleam/int
import gleam/list
import gleam/string

const first_draft = "Sessions rose in boreal."

pub fn happy_trial_test() {
  let expected = support.expected_answer(first_draft)
  let #(result, events) =
    script.run(script.both_reads(support.answer_text(expected)))
  assert script.answer_or(result) == expected
  assert list.length(script.completed(events)) == 2
  assert script.called(events)
    == [
      ports.ReadRequest(
        call_id: "c1",
        tool: domain.read_tool,
        report: support.report_a_name,
      ),
      ports.ReadRequest(
        call_id: "c2",
        tool: domain.read_tool,
        report: support.report_b_name,
      ),
    ]
  assert script.finished(events) == [ports.Answered(expected)]
}

pub fn one_read_per_request_test() {
  let expected = support.expected_answer(first_draft)
  let read_a = support.read_call("c1", support.report_a_name)
  let read_b = support.read_call("c2", support.report_b_name)
  let #(result, events) =
    script.run([
      Ok(support.reply("Read A.", [read_a])),
      Ok(support.reply("Read B.", [read_b])),
      Ok(support.reply(support.answer_text(expected), [])),
    ])
  assert script.answer_or(result) == expected
  let requests = script.completed(events)
  assert list.length(requests) == 3
  let third = list.last(requests) |> script.result_or_nil
  assert third.messages
    == list.append(prompt.messages(support.task()), [
      ports.Assistant("Read A.", [read_a]),
      ports.ToolResult("c1", support.report_text(support.report_a())),
      ports.Assistant("Read B.", [read_b]),
      ports.ToolResult("c2", support.report_text(support.report_b())),
    ])
}

pub fn prompt_has_no_report_content_test() {
  let expected = support.expected_answer(first_draft)
  let #(_, events) =
    script.run(script.both_reads(support.answer_text(expected)))
  let first = script.completed(events) |> list.first |> script.result_or_nil
  let messages = agent_loop.messages_json(first.messages)
  let tools = agent_loop.tools_json(first.tools)
  assert list.any(first.tools, fn(tool) { tool.name == domain.read_tool })
  assert string.contains(tools, support.report_a_name)
  assert string.contains(tools, support.report_b_name)
  assert string.contains(messages, support.report_a_name)
  assert string.contains(messages, support.report_b_name)
  assert list.all(support.stores(), fn(store) {
    !string.contains(messages, store)
  })
  assert list.all(support.stores(), fn(store) { !string.contains(tools, store) })
  assert list.all(support.values(), fn(value) {
    !string.contains(messages, int.to_string(value))
  })
  assert list.all(support.values(), fn(value) {
    !string.contains(tools, int.to_string(value))
  })
  assert !string.contains(messages, support.report_text(support.report_a()))
  assert !string.contains(tools, support.report_text(support.report_b()))
  let second = list.last(script.completed(events)) |> script.result_or_nil
  assert list.any(second.messages, fn(message) {
    case message {
      ports.ToolResult(_, content) -> string.contains(content, "aurora")
      _ -> False
    }
  })
}

pub fn fenced_output_answer_test() {
  let expected = support.expected_answer(first_draft)
  let text = "```json\n" <> support.answer_text(expected) <> "\n```"
  let #(result, _) = script.run(script.both_reads(text))
  assert script.answer_or(result) == expected
}

pub fn multiline_draft_answer_test() {
  let draft = "Line one\nLine \"two\" with \\ slash."
  let expected = support.expected_answer(draft)
  let #(result, _) =
    script.run(script.both_reads(support.answer_text(expected)))
  assert script.answer_or(result) == expected
}

pub fn extra_tool_call_test() {
  assert script.refused_run([
      Ok(
        support.reply("Both.", [
          support.read_call("c1", support.report_a_name),
          support.read_call("c2", support.report_b_name),
        ]),
      ),
      Ok(
        support.reply("More.", [support.read_call("c3", support.report_a_name)]),
      ),
    ])
    == domain.ExtraToolCall
}

pub fn unknown_tool_test() {
  assert script.refused_run([
      Ok(
        support.reply("Hmm.", [
          ports.ToolCall(id: "c1", name: "other.tool", arguments: "{}"),
        ]),
      ),
    ])
    == domain.UnknownTool
}

pub fn invalid_tool_arguments_test() {
  let arguments = [
    "not json",
    "{\"report\":1}",
    "{\"another\":\"report-a\"}",
    "{\"report\":\"report-a\",\"extra\":1}",
  ]
  list.each(arguments, fn(argument) {
    let #(result, events) =
      script.run([
        Ok(
          support.reply("Hmm.", [
            ports.ToolCall(
              id: "c1",
              name: domain.read_tool,
              arguments: argument,
            ),
          ]),
        ),
      ])
    assert script.refusal(result) == domain.InvalidToolArguments
    script.assert_finish_failed(events, domain.InvalidToolArguments)
  })
}

pub fn repeated_read_later_test() {
  assert script.refused_run([
      Ok(
        support.reply("Read.", [support.read_call("c1", support.report_a_name)]),
      ),
      Ok(
        support.reply("Again.", [support.read_call("c2", support.report_a_name)]),
      ),
    ])
    == domain.RepeatedRead
}

pub fn repeated_read_in_one_reply_test() {
  assert script.refused_run([
      Ok(
        support.reply("Read twice.", [
          support.read_call("c1", support.report_a_name),
          support.read_call("c2", support.report_a_name),
        ]),
      ),
    ])
    == domain.RepeatedRead
}

pub fn unknown_report_test() {
  assert script.refused_run([
      Ok(support.reply("Hmm.", [support.read_call("c1", "nowhere")])),
    ])
    == domain.UnknownReport
}

pub fn reports_not_read_test() {
  let expected = support.expected_answer(first_draft)
  assert script.refused_run([
      Ok(support.reply(support.answer_text(expected), [])),
    ])
    == domain.ReportsNotRead
}

pub fn request_limit_test() {
  let expected = support.expected_answer(first_draft)
  let #(result, events) =
    script.run_with_limit(
      [
        Ok(
          support.reply("Read.", [
            support.read_call("c1", support.report_a_name),
          ]),
        ),
        Ok(
          support.reply("Read.", [
            support.read_call("c2", support.report_b_name),
          ]),
        ),
        Ok(support.reply(support.answer_text(expected), [])),
      ],
      2,
    )
  assert script.refusal(result) == domain.TooManyRequests
  assert list.length(script.completed(events)) == 2
  assert script.called(events)
    == [
      ports.ReadRequest(
        call_id: "c1",
        tool: domain.read_tool,
        report: support.report_a_name,
      ),
    ]
  script.assert_finish_failed(events, domain.TooManyRequests)
}

pub fn wrong_difference_test() {
  let expected = support.expected_answer(first_draft)
  let mutated = script.wrong_difference(expected)
  let #(result, events) =
    script.run(script.both_reads(support.answer_text(mutated)))
  assert script.refusal(result) == domain.WrongArithmetic
  script.assert_finish_failed(events, domain.WrongArithmetic)
}

pub fn wrong_percent_test() {
  let expected = support.expected_answer(first_draft)
  let mutated = script.wrong_percent(expected)
  let #(result, events) =
    script.run(script.both_reads(support.answer_text(mutated)))
  assert script.refusal(result) == domain.WrongArithmetic
  script.assert_finish_failed(events, domain.WrongArithmetic)
}

pub fn wrong_aggregate_difference_test() {
  let expected = support.expected_answer(first_draft)
  let mutated = script.wrong_aggregate_difference(expected)
  let #(result, events) =
    script.run(script.both_reads(support.answer_text(mutated)))
  assert script.refusal(result) == domain.WrongArithmetic
  script.assert_finish_failed(events, domain.WrongArithmetic)
}

pub fn wrong_aggregate_percent_test() {
  let expected = support.expected_answer(first_draft)
  let mutated = script.wrong_aggregate_percent(expected)
  let #(result, events) =
    script.run(script.both_reads(support.answer_text(mutated)))
  assert script.refusal(result) == domain.WrongArithmetic
  script.assert_finish_failed(events, domain.WrongArithmetic)
}

pub fn aggregate_disagrees_with_deltas_test() {
  let expected = support.expected_answer(first_draft)
  let mutated = script.disagreeing_delta(expected)
  let #(result, events) =
    script.run(script.both_reads(support.answer_text(mutated)))
  assert script.refusal(result) == domain.WrongArithmetic
  script.assert_finish_failed(events, domain.WrongArithmetic)
}

pub fn refused_batch_executes_no_call_test() {
  let #(result, events) =
    script.run([
      Ok(
        support.reply("Read one.", [
          support.read_call("c1", support.report_a_name),
          ports.ToolCall(id: "c2", name: "other.tool", arguments: "{}"),
        ]),
      ),
    ])
  assert script.refusal(result) == domain.UnknownTool
  assert script.called(events) == []
  script.assert_finish_failed(events, domain.UnknownTool)
}

pub fn model_unavailable_test() {
  let #(result, events) = script.run([Error(ports.Unavailable)])
  assert script.refusal(result) == domain.ModelUnavailable
  script.assert_finish_failed(events, domain.ModelUnavailable)
}

pub fn model_denied_test() {
  let #(result, events) = script.run([Error(ports.Denied("model-403"))])
  assert script.refusal(result) == domain.ModelDenied("model-403")
  script.assert_finish_failed(events, domain.ModelDenied("model-403"))
}

/// The turn ends with the reason that the hub gave.
pub fn a_denied_model_keeps_the_code_of_the_hub_test() {
  assert domain.refusal_code(domain.ModelDenied("turn_limit_reached"))
    == "turn_limit_reached"
  assert domain.refusal_code(domain.ToolDenied("tool_denied_by_hub"))
    == "tool_denied"
}

pub fn tool_unavailable_test() {
  let events = process.new_subject()
  let model = script.tool_error_ports(events, ports.Unavailable)
  let result = handler.handle(model, support.task(), domain.request_limit)
  assert script.refusal(result) == domain.ToolUnavailable
  script.assert_finish_failed(
    script.drain_events(events),
    domain.ToolUnavailable,
  )
}

pub fn tool_denied_test() {
  let events = process.new_subject()
  let model = script.tool_error_ports(events, ports.Denied("hub-403"))
  let result = handler.handle(model, support.task(), domain.request_limit)
  assert script.refusal(result) == domain.ToolDenied("hub-403")
  script.assert_finish_failed(
    script.drain_events(events),
    domain.ToolDenied("hub-403"),
  )
}

pub fn finish_error_on_success_test() {
  let expected = support.expected_answer(first_draft)
  let events = process.new_subject()
  let replies = script.both_reads(support.answer_text(expected))
  let model = script.finish_error_ports(events, replies, ports.Unavailable)
  let result = handler.handle(model, support.task(), domain.request_limit)
  assert result == Error(handler.NotFinished(ports.Unavailable))
  assert script.finished(script.drain_events(events))
    == [ports.Answered(expected)]
}

pub fn finish_error_on_refusal_test() {
  let events = process.new_subject()
  let replies = [
    Ok(
      support.reply("Hmm.", [
        ports.ToolCall(id: "c1", name: "other.tool", arguments: "{}"),
      ]),
    ),
  ]
  let model =
    script.finish_error_ports(events, replies, ports.Denied("hub-403"))
  let result = handler.handle(model, support.task(), domain.request_limit)
  assert result == Error(handler.NotFinished(ports.Denied("hub-403")))
  assert script.finished(script.drain_events(events))
    == [ports.Failed(domain.UnknownTool)]
}

pub fn public_compare_reports_test() {
  let expected = support.expected_answer(first_draft)
  let events = process.new_subject()
  let model =
    script.scripted_model(
      events,
      script.both_reads(support.answer_text(expected)),
    )
  assert agent_loop.compare_reports(model, support.task()) == Ok(expected)
  assert domain.request_limit == 4
}

pub fn public_failure_test() {
  let events = process.new_subject()
  let replies = [Error(ports.Unavailable)]
  assert agent_loop.compare_reports(
      script.scripted_model(events, replies),
      support.task(),
    )
    == Error(agent_loop.Refused(domain.ModelUnavailable))
  assert agent_loop.compare_reports(
      script.finish_error_ports(events, replies, ports.Unavailable),
      support.task(),
    )
    == Error(agent_loop.NotFinished(ports.Unavailable))
}
