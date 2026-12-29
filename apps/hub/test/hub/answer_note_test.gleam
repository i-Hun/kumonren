//// The lines that the hub puts before an answer.

import gleam/json
import gleam/option.{None, Some}
import gleam/string
import hub/answer
import hub/answer_note
import hub/openapi
import hub/plan_reason
import hub/send_reply
import questions

const line =
  "No answer to \"Which month?\" came in time, so I went on with: November."

pub fn a_personal_answer_starts_with_the_lines_test() -> Nil {
  let stored = "{\"text\":\"Done.\"}"
  let plan = "The plan was carried out: 2 of 2 calls."
  let noted = answer_note.add(stored, [line, plan])
  assert answer.personal(noted) == Ok(line <> "\n" <> plan <> "\n\nDone.")
  assert answer_note.remove(noted, [line, plan]) == stored
}

pub fn a_comparison_keeps_its_fields_and_gets_a_note_test() -> Nil {
  let stored = "{\"aggregates\":[],\"deltas\":[]}"
  let noted = answer_note.add(stored, [line])
  assert noted
    == "{\"aggregates\":[],\"deltas\":[],\"note\":\"No answer to \\\"Which month?\\\" came in time, so I went on with: November.\"}"
  assert answer_note.remove(noted, [line]) == stored
}

pub fn a_replay_drops_only_the_note_that_the_hub_added_test() -> Nil {
  let stored =
    "{\"text\":\"" <> string.replace(line, "\"", "\\\"") <> "\\n\\nDone.\"}"
  let noted = answer_note.add(stored, [line])
  assert answer_note.remove(noted, [line]) == stored
}

pub fn without_a_line_the_answer_stays_as_it_is_test() -> Nil {
  let stored = "{\"text\":\"Done.\"}"
  assert answer_note.add(stored, []) == stored
  assert answer_note.remove(stored, []) == stored
}

pub fn the_web_can_render_each_stored_plan_stop_reason_test() -> Nil {
  let doc = openapi.document()
  let schema = openapi.at(doc, ["components", "schemas", "PlanStopReason"])
  let check = fn(text, code) {
    let reason = plan_reason.read(text) |> plan_reason.to_json |> json.to_string
    assert string.contains(reason, "\"code\":\"" <> code <> "\"")
    assert openapi.errors(doc, schema, openapi.parse(reason)) == []
  }
  check("nobody knows whether it was made", "outcome_unknown")
  check("the tool failed: reserved by Ada", "tool_error")
  check("the tool failed, without a text", "tool_silent")
  check("the tool needs input that we cannot give", "tool_needs_input")
  check(
    "the tool failed. Its message is not shown: it is not what the tool is allowed to show",
    "hidden_error",
  )
  check(
    "done. The answer is not shown: it is not what the tool is allowed to show",
    "hidden_answer",
  )
  check(
    "done. The answer is not here: it has 300000 bytes, the limit is 262144",
    "too_large",
  )
  check("not sent: the gateway failed", "gateway_failed")
  check("not sent: the gateway gave no clear answer", "gateway_unclear")
  check("not sent: the hub refused it: no_key", "refused")
  check(send_reply.rejected(429), "rejected")
  check("there was no answer after 2 minutes", "no_answer")
  check("/build status was still \"waiting\" after 2 minutes", "unchanged")
  check("the answer is not there or no simple value. Expected 3", "missing")
  check("the answer is true and not false", "mismatch")
  check("raw text", "other")
}

pub fn only_verified_notes_are_separated_for_the_web_test() -> Nil {
  let original = "{\"text\":\"Answered by local (spare model).\"}"
  let model = "Answered by local (spare model)."
  let details = [
    answer_note.Unanswered(questions.Lapse("Which month?", "November")),
  ]
  let stored = answer_note.store(original, [model], [line])
  let #(body, lines) = answer_note.read(stored)
  let display = answer_note.separate(body, lines, details)
  assert display.original == original
  let assert Some(view) = answer_note.presentation(display)
  assert json.to_string(view)
    == json.to_string(
      json.object([
        #("original", json.string(original)),
        #(
          "notes",
          json.array(
            [
              json.object([
                #("kind", json.string("spare")),
                #("model", json.string("local")),
              ]),
              json.object([
                #("kind", json.string("unanswered")),
                #("question", json.string("Which month?")),
                #("fallback", json.string("November")),
              ]),
            ],
            fn(note) { note },
          ),
        ),
      ]),
    )
  assert answer.personal(answer_note.present(stored))
    == Ok(model <> "\n" <> line <> "\n\n" <> model)
  assert answer_note.presentation(answer_note.separate(original, [], []))
    == None
  let unrelated =
    answer_note.add(original, ["No answer to a different question."])
  let unchanged = answer_note.separate(unrelated, [], details)
  assert unchanged.original == unrelated
  assert answer_note.presentation(unchanged) == None
}

pub fn a_comparison_and_a_personal_answer_both_keep_their_original_test() -> Nil {
  let detail =
    answer_note.Unanswered(questions.Lapse("Which month?", "November"))
  let check = fn(original) {
    let stored = answer_note.store(original, [], [line])
    let separated = answer_note.separate(stored, [], [detail])
    assert separated.original == original
    assert separated.notes == [detail]
  }
  check("{\"aggregates\":[],\"deltas\":[]}")
  check("{\"text\":\"The plan ended.\\n\\nMy answer\"}")
}
