//// The steps, the model and the cost of a turn as HTML. All untrusted strings
//// are text nodes, and long ones are cut.

import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/steps.{type Step, type Trace}
import lustre/element.{type Element}
import lustre/element/html as h
import usage

const shown_characters = 500

/// What the conversation page shows besides the messages.
pub type Shown {
  Shown(configured: String, traces: Dict(String, Trace))
}

/// Dollars with every microdollar.
pub fn dollars(micro: Int) -> String {
  let parts = string.pad_start(int.to_string(micro % 1_000_000), 6, "0")
  "$" <> int.to_string(micro / 1_000_000) <> "." <> parts
}

/// Settled and held money stay apart: the second is an upper bound.
pub fn cost(label: String, spent: usage.TurnCost) -> Element(Nil) {
  h.p([], [
    h.text(
      label
      <> ": settled "
      <> dollars(spent.settled_micro)
      <> ", held "
      <> dollars(spent.held_micro),
    ),
  ])
}

/// The models and the steps of one turn. `person_id` is who looks at the page.
pub fn turn(shown: Shown, turn_id: String, person_id: String) -> Element(Nil) {
  let trace = case dict.get(shown.traces, turn_id) {
    Ok(trace) -> trace
    Error(Nil) -> steps.Trace([], [])
  }
  let models = case trace.models {
    [] -> "Model: none recorded yet. " <> shown.configured
    models -> "Model: " <> string.join(models, ", ")
  }
  element.fragment([
    h.p([], [h.text(models)]),
    case trace.steps {
      [] -> element.none()
      steps -> h.ol([], list.map(steps, step(_, person_id)))
    },
  ])
}

fn step(step: Step, person_id: String) -> Element(Nil) {
  h.li([], case step {
    steps.ModelCall(outcome) -> [h.text(model_call(outcome))]
    steps.ToolCall(name, arguments, outcome) -> [
      h.text("Tool call: " <> cut(name)),
      h.pre([], [h.text(cut(arguments))]),
      ..tool_outcome(outcome)
    ]
    steps.DocumentRead(name) -> [h.text("Document read: " <> cut(name))]
    steps.Approval(kind, tool, person) -> {
      let by = case person {
        Some(id) if id == person_id -> " by you"
        Some(id) -> " by " <> id
        None -> ""
      }
      let what = case kind {
        steps.Asked -> "Approval asked"
        steps.Approved -> "Approved" <> by
        steps.Denied -> "Denied" <> by
        steps.Used -> "Approval used"
        steps.Cancelled -> "Approval cancelled"
      }
      [h.text(what <> ": " <> cut(tool))]
    }
  })
}

fn model_call(outcome: steps.ModelOutcome) -> String {
  case outcome {
    steps.Answered(model) -> "Model call: " <> model
    steps.NoAnswerYet(asked) ->
      "Model call to " <> asked <> ": no answer recorded yet."
    steps.AnswerUnknown(asked) ->
      "Model call to " <> asked <> ": the outcome is unknown."
    steps.NotSent(asked) -> "Model call to " <> asked <> ": not sent."
  }
}

fn tool_outcome(outcome: steps.ToolOutcome) -> List(Element(Nil)) {
  let note = fn(text) { [h.p([], [h.text(text)])] }
  case outcome {
    steps.Returned(content) -> [h.pre([], [h.text("Result: " <> cut(content))])]
    steps.StartedNoResult -> note("Started; the result is not there yet.")
    steps.NoResultYet -> note("The result is not there yet.")
    steps.Held -> note("Held for a person: it has not run.")
    steps.OutcomeUnknown -> note("No result: the outcome is unknown.")
    steps.NoResult -> note("No result was recorded.")
  }
}

/// A long text is cut, and says so.
pub fn cut(text: String) -> String {
  let length = string.length(text)
  case length > shown_characters {
    False -> text
    True ->
      string.slice(text, 0, shown_characters)
      <> "… (cut: "
      <> int.to_string(shown_characters)
      <> " of "
      <> int.to_string(length)
      <> " characters shown)"
  }
}
