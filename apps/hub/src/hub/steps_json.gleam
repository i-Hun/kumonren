//// The steps and the models of a turn for the public API. Long texts are cut as
//// on the pages.

import gleam/json.{type Json}
import gleam/option.{type Option, None, Some}
import hub/steps.{type Step, type Trace}
import hub/steps_view

pub fn fields(trace: Trace) -> List(#(String, Json)) {
  [
    #("models", json.array(trace.models, json.string)),
    #("steps", json.array(trace.steps, step)),
  ]
}

fn step(step: Step) -> Json {
  let fields = case step {
    steps.ModelCall(outcome) -> model_call(outcome)
    steps.ToolCall(name:, arguments:, outcome:) -> {
      let #(outcome, result) = tool_outcome(outcome)
      [
        #("kind", json.string("tool_call")),
        #("name", json.string(steps_view.cut(name))),
        #("arguments", json.string(steps_view.cut(arguments))),
        #("outcome", json.string(outcome)),
        #("result", json.nullable(result, json.string)),
      ]
    }
    steps.DocumentRead(name:) -> [
      #("kind", json.string("document_read")),
      #("name", json.string(steps_view.cut(name))),
    ]
    steps.Approval(kind:, tool:, person:) -> [
      #("kind", json.string("approval")),
      #("event", json.string(approval(kind))),
      #("tool", json.string(steps_view.cut(tool))),
      #("person", json.nullable(person, json.string)),
    ]
  }
  json.object(fields)
}

/// The model that answered, or the one that was asked.
fn model_call(outcome: steps.ModelOutcome) -> List(#(String, Json)) {
  let #(model, outcome) = case outcome {
    steps.Answered(model:) -> #(model, "answered")
    steps.NoAnswerYet(asked:) -> #(asked, "not_yet")
    steps.AnswerUnknown(asked:) -> #(asked, "unknown")
    steps.NotSent(asked:) -> #(asked, "not_sent")
  }
  [
    #("kind", json.string("model_call")),
    #("model", json.string(model)),
    #("outcome", json.string(outcome)),
  ]
}

fn tool_outcome(outcome: steps.ToolOutcome) -> #(String, Option(String)) {
  case outcome {
    steps.Returned(content:) -> #("returned", Some(steps_view.cut(content)))
    steps.StartedNoResult -> #("started", None)
    steps.NoResultYet -> #("not_yet", None)
    steps.Held -> #("held", None)
    steps.OutcomeUnknown -> #("unknown", None)
    steps.NoResult -> #("none", None)
  }
}

fn approval(kind: steps.ApprovalKind) -> String {
  case kind {
    steps.Asked -> "asked"
    steps.Approved -> "approved"
    steps.Denied -> "denied"
    steps.Used -> "used"
    steps.Cancelled -> "cancelled"
  }
}
