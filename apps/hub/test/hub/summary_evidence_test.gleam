import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import history.{
  CallHeld, CallStarted, ModelReply, Recorded, Said, ToolCall, ToolResult,
}
import hub/summary_evidence

const write_args = "{\"path\":\"private.txt\",\"content\":\"secretΔ\"}"

const receipt = "wrote 8 bytes to private.txt"

fn reports(outcomes: List(#(String, String))) -> Option(String) {
  let rows =
    json.array(outcomes, fn(pair) {
      json.object([
        #("call_id", json.string(pair.0)),
        #("outcome", json.string(pair.1)),
      ])
    })
  Some(
    "v1:"
    <> json.to_string(
      json.object([
        #("kind", json.string("reports")),
        #("reports", rows),
      ]),
    ),
  )
}

pub fn only_completed_changes_through_the_cut_are_evidence_test() -> Nil {
  let events = [
    #(
      Recorded(
        1,
        Said(
          ModelReply("private", "secret", [
            ToolCall("private-id", "write", write_args),
          ]),
        ),
      ),
      None,
    ),
    #(Recorded(2, CallStarted("private-id")), None),
    #(
      Recorded(3, Said(ToolResult("private-id", receipt, None))),
      reports([#("private-id", "returned")]),
    ),
  ]
  assert summary_evidence.render(events, 1) == ""
  let pending = summary_evidence.render(events, 2)
  assert string.contains(pending, "unknown")
  assert !string.contains(pending, "confirmed")
  let evidence = summary_evidence.render(events, 3)
  assert string.contains(evidence, "confirmed file changes")
  assert string.contains(evidence, "write #3")
  assert !string.contains(evidence, "private")
  assert !string.contains(evidence, "secret")
}

pub fn use_the_paired_report_not_the_phrasing_of_the_result_test() -> Nil {
  let calls = [
    ToolCall("one", "private-tool", "private"),
    ToolCall("two", "write", write_args),
    ToolCall("three", "edit", "private"),
    ToolCall("four", "private-tool", "private"),
  ]
  let outcomes =
    reports([
      #("two", "errored"),
      #("one", "returned"),
      #("three", "aborted"),
      #("four", "held"),
    ])
  let events = [
    #(Recorded(1, Said(ModelReply("", "", calls))), None),
    #(Recorded(2, CallStarted("one")), None),
    #(Recorded(3, CallStarted("two")), None),
    #(Recorded(4, CallStarted("three")), None),
    #(Recorded(5, CallStarted("four")), None),
    #(Recorded(6, Said(ToolResult("one", receipt, None))), outcomes),
    #(Recorded(7, Said(ToolResult("two", receipt, None))), outcomes),
    #(Recorded(8, Said(ToolResult("three", "private", None))), outcomes),
    #(Recorded(9, CallHeld("four")), None),
  ]
  let evidence = summary_evidence.render(events, 9)
  assert string.contains(evidence, "1 returned")
  assert string.contains(evidence, "1 failed")
  assert string.contains(evidence, "1 aborted")
  assert string.contains(evidence, "1 held")
  assert !string.contains(evidence, "unknown")
  assert !string.contains(evidence, "confirmed")
  assert !string.contains(evidence, "private")
}

pub fn untrusted_or_missing_dispatches_never_confirm_a_change_test() -> Nil {
  let call = ToolCall("id", "write", write_args)
  let asked = #(Recorded(1, Said(ModelReply("", "", [call]))), None)
  let started = #(Recorded(2, CallStarted("id")), None)
  let held = #(Recorded(3, CallHeld("id")), None)
  let result = Recorded(5, Said(ToolResult("id", receipt, None)))
  let returned = #(result, reports([#("id", "returned")]))
  let missing = [
    None,
    Some("broken"),
    Some("v1:{\"kind\":\"record\"}"),
    reports([#("different", "returned")]),
    reports([#("id", "returned"), #("id", "errored")]),
    reports([#("id", "returned"), #("id", "returned")]),
  ]
  list.each(missing, fn(replay) {
    let evidence =
      summary_evidence.render([asked, started, #(result, replay)], 5)
    assert string.contains(evidence, "unknown")
    assert !string.contains(evidence, "confirmed")
  })
  list.each(
    [[returned], [asked, returned], [asked, started, held, returned]],
    fn(rows) {
      assert !string.contains(summary_evidence.render(rows, 5), "confirmed")
    },
  )
  let resumed = [
    asked,
    started,
    held,
    #(Recorded(4, CallStarted("id")), None),
    returned,
  ]
  assert string.contains(summary_evidence.render(resumed, 5), "write #5")
}

fn reported(
  name: String,
  arguments: String,
  content: String,
  image: Option(String),
  outcome: String,
) -> String {
  let call = ToolCall("id", name, arguments)
  summary_evidence.render(
    [
      #(Recorded(1, Said(ModelReply("", "", [call]))), None),
      #(Recorded(2, CallStarted("id")), None),
      #(
        Recorded(3, Said(ToolResult("id", content, image))),
        reports([#("id", outcome)]),
      ),
    ],
    3,
  )
}

const edit_args =
  "{\"path\":\"private.txt\",\"old_text\":\"old\",\"new_text\":\"\"}"

const edit_receipt = "edited private.txt at line 7"

pub fn file_receipts_must_match_the_exact_builtin_arguments_test() -> Nil {
  let evidence = reported("edit", edit_args, edit_receipt, None, "returned")
  assert string.contains(evidence, "confirmed file changes")
  assert string.contains(evidence, "edit #3")
  assert !string.contains(evidence, "private")
  let spoofed = [
    #("write", write_args, "wrote 7 bytes to private.txt"),
    #("write", write_args, "wrote 8 bytes to other.txt"),
    #("write", write_args, receipt <> "\n[exit code 1]"),
    #("write", "{\"path\":\"private.txt\"}", receipt),
    #("write", "{\"path\":\"\",\"content\":\"\"}", "wrote 0 bytes to "),
    #(
      "write",
      "{\"path\":\"private.txt\",\"content\":\"\\u0000\"}",
      "wrote 1 bytes to private.txt",
    ),
    #(
      "write",
      "{\"path\":\"private.txt\",\"path\":\"private.txt\",\"content\":\"secretΔ\"}",
      receipt,
    ),
    #("edit", edit_args, "edited other.txt at line 7"),
    #("edit", edit_args, "edited private.txt at line 07"),
    #("edit", edit_args, "edited private.txt at line 0"),
    #("edit", edit_args, edit_receipt <> " done"),
    #(
      "edit",
      "{\"path\":\"private.txt\",\"old_text\":\"a\",\"new_text\":\"a\"}",
      edit_receipt,
    ),
    #(
      "edit",
      "{\"path\":\"private.txt\",\"old_text\":\"\",\"new_text\":\"a\"}",
      edit_receipt,
    ),
    #("edit", "not json", edit_receipt),
    #("read", write_args, receipt),
    #("custom.write", write_args, receipt),
  ]
  list.each(spoofed, fn(row) {
    let evidence = reported(row.0, row.1, row.2, None, "returned")
    assert !string.contains(evidence, "confirmed")
  })
  let image = reported("write", write_args, receipt, Some("image"), "returned")
  assert !string.contains(image, "confirmed")
}

pub fn an_errored_dispatch_may_have_run_test() -> Nil {
  let lost =
    "no answer from the sandbox: the call may have run, check before you repeat it"
  let evidence = reported("write", write_args, lost, None, "errored")
  assert string.contains(evidence, "unknown")
  assert !string.contains(evidence, "failed")
  assert !string.contains(evidence, "confirmed")
  let lost = reported("send", "{}", "outcome unknown: secret", None, "errored")
  assert string.contains(lost, "unknown")
  assert !string.contains(lost, "secret")
}

pub fn a_returned_document_cannot_forge_a_dispatch_status_test() -> Nil {
  let text = "outcome unknown: secret"
  let evidence = reported("read_result", "{}", text, None, "returned")
  assert string.contains(evidence, "1 returned")
  assert !string.contains(evidence, "unknown")
  assert !string.contains(evidence, "secret")
}

pub fn many_changes_are_bounded_and_keep_recent_result_numbers_test() -> Nil {
  let events =
    list.repeat(Nil, 100)
    |> list.index_map(fn(_, index) {
      let id = int.to_string(index)
      let call = ToolCall(id, "write", write_args)
      let number = index * 3 + 3
      [
        #(Recorded(number - 2, Said(ModelReply("", "", [call]))), None),
        #(Recorded(number - 1, CallStarted(id)), None),
        #(
          Recorded(number, Said(ToolResult(id, receipt, None))),
          reports([#(id, "returned")]),
        ),
      ]
    })
    |> list.flatten
  let evidence = summary_evidence.render(events, 297)
  assert history.escaped_bytes(evidence) <= 320
  assert string.contains(evidence, "99 returned")
  assert string.contains(evidence, "confirmed file changes: 99")
  assert string.contains(evidence, "write #297")
  assert !string.contains(evidence, "write #300")
}
