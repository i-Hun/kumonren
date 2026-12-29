import gleam/dynamic/decode
import gleam/json
import gleam/list
import hub/wiki_selection as selection

pub fn only_complete_project_statements_can_cross_the_privacy_boundary_test() -> Nil {
  let private = [
    "Salary: $85,000",
    "Our 1:1 is Friday",
    "Jo has been underperforming",
    "Kim is on sick leave",
    "Release status: shipped; salary: $85,000",
    "Version: 1.2.3\n1:1 with Pat",
    "Deadline: 2027-01-31 (Pat is unreliable)",
    "Release status: blocked by Jo's diagnosis",
    "Salary review.\nDeadline: 2027-01-31",
    "1:1 — Release status: delayed",
    "Jo is doing well: Version: 1.2.3",
    "Sick leave ends on Deadline: 2027-01-31",
  ]
  let rejected =
    list.count(private, fn(text) { selection.candidates([text]) == [] })
  assert rejected == 12
  let public = [
    "Release status: shipped",
    "Version: 1.2.3",
    "Deadline: 2027-01-31",
    "Version: 1.2.3",
  ]
  assert selection.candidates(list.append(private, public))
    == [
      #("Release status", "shipped"),
      #("Version", "1.2.3"),
      #("Deadline", "2027-01-31"),
    ]
}

pub fn values_have_a_closed_unambiguous_grammar_test() -> Nil {
  list.each(["planned", "blocked", "delayed"], fn(value) {
    assert selection.candidates(["Release status: " <> value])
      == [#("Release status", value)]
  })
  // An unresolved disagreement on one source page is not a team conflict.
  assert selection.candidates([
      "Release status: planned",
      "Release status: blocked",
      "Version: 0.999.1",
      "Deadline: 2028-02-29",
    ])
    == [#("Version", "0.999.1"), #("Deadline", "2028-02-29")]
  assert selection.candidates([
      "Not true: Release status: shipped",
      "Release status: shipped?",
      "Release status: uncertain",
      "Release status: planned\nonly if approved",
      "Release status: shipped\u{200b}",
      "[Superseded 2026-01-01] Version: 1.2.3",
      "Version: 001.2.3",
      "Version: 1.2.1000",
      "Version: 1.2.3-jo",
      "Version: 1.2.3\n",
      "Version: 1.2",
      "Version: 1.2.+3",
      "Deadline: 0000-01-01",
      "Deadline: 2027-02-29",
      "Deadline: 2027-13-01",
      "Deadline: 2027-1-1",
      "Deadline: 2027-01-01\n",
    ])
    == []
}

fn reply(content: String, calls: List(String), cut: Bool) -> String {
  json.object([
    #("content", json.string(content)),
    #("tool_calls", json.array(calls, json.string)),
    #("cut", json.bool(cut)),
    #("reasoning", json.string("Private words from a model")),
  ])
  |> json.to_string
}

pub fn only_indices_survive_and_replay_against_the_screened_page_test() -> Nil {
  let facts =
    selection.candidates([
      "Salary: $95,000",
      "Deadline: 2028-02-29",
      "Version: 1.2.3",
      "Release status: planned",
    ])
  let saved = selection.select(facts, reply("[0, 2]", [], False))
  assert json.parse(saved, decode.list(decode.int)) == Ok([0, 2])
  assert selection.replay(facts, saved)
    == [#("Deadline", "2028-02-29"), #("Release status", "planned")]
}

pub fn a_bad_index_or_extra_text_invalidates_the_whole_answer_test() -> Nil {
  let facts = selection.candidates(["Release status: shipped"])
  list.each(
    [
      "[0,0]",
      "[0,1]",
      "[0,-1]",
      "[0.0]",
      "[\"0\"]",
      "[false]",
      "[0,{\"value\":\"secret\"}]",
      "{\"indices\":[0]}",
      "[0] and more",
      "not JSON",
    ],
    fn(content) {
      let saved = selection.select(facts, reply(content, [], False))
      assert saved == "[]" as content
      assert selection.replay(facts, content) == [] as content
    },
  )
  assert selection.select(facts, reply("[0]", ["action"], False)) == "[]"
  assert selection.select(facts, reply("[0]", [], True)) == "[]"
  assert selection.select(facts, "[0]") == "[]"
}
