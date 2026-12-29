//// The first messages of the turn, and the tool that reads its reports.

import agent_loop/domain
import agent_loop/ports.{type Message, type Tool, System, Tool, User}
import gleam/json

/// The system message with the rules of the answer, then the task.
pub fn messages(task: domain.Task) -> List(Message) {
  [System(system_text()), User(user_text(task))]
}

/// Its schema allows only the two reports of the task.
pub fn tool(task: domain.Task) -> Tool {
  Tool(
    name: domain.read_tool,
    description: "Read one report of the task by its name.",
    parameters: json.object([
      #("type", json.string("object")),
      #(
        "properties",
        json.object([
          #(
            "report",
            json.object([
              #("type", json.string("string")),
              #(
                "enum",
                json.array(
                  from: [task.report_a, task.report_b],
                  of: json.string,
                ),
              ),
            ]),
          ),
        ]),
      ),
      #("required", json.array(from: ["report"], of: json.string)),
      #("additionalProperties", json.bool(False)),
    ]),
  )
}

fn system_text() -> String {
  "You compare two store reports. "
  <> "Rows are keyed by \"store\". Compare only integer fields.\n"
  <> "\"changed\": the field is in both rows and the values differ.\n"
  <> "\"added\": the field is in the B row only.\n"
  <> "\"removed\": the field is in the A row only.\n"
  <> "Every difference is exactly one delta.\n"
  <> "A pointer names the row in the report that holds the value: "
  <> "\"/rows/<zero-based index of the row in that report>/<field>\".\n"
  <> "delta = value_b - value_a.\n"
  <> "delta_pct = round(delta / value_a * 100, 2); it is 0 when value_a is 0.\n"
  <> "Give exactly one aggregate named \"total_sessions_delta\" with unit "
  <> "\"sessions\": the sums of \"sessions\" over all rows of A and of B.\n"
  <> "\"draft\" is a short private summary.\n"
  <> "Answer with one JSON object and nothing else, in this shape:\n"
  <> "{\"deltas\":[{\"kind\":\"changed\",\"store\":\"<store>\","
  <> "\"field\":\"<field>\",\"path_a\":\"<pointer in A>\","
  <> "\"path_b\":\"<pointer in B>\",\"value_a\":<int>,\"value_b\":<int>,"
  <> "\"delta\":<int>,\"delta_pct\":<number>}, "
  <> "{\"kind\":\"added\",\"store\":\"<store>\",\"field\":\"<field>\","
  <> "\"path_b\":\"<pointer in B>\",\"value_b\":<int>}, "
  <> "{\"kind\":\"removed\",\"store\":\"<store>\",\"field\":\"<field>\","
  <> "\"path_a\":\"<pointer in A>\",\"value_a\":<int>}], "
  <> "\"aggregates\":[{\"name\":\"total_sessions_delta\",\"unit\":\"sessions\","
  <> "\"value_a\":<int>,\"value_b\":<int>,\"value\":<int>,"
  <> "\"delta_pct\":<number>}],\"draft\":\"<short summary>\"}"
}

fn user_text(task: domain.Task) -> String {
  "Read report A ("
  <> task.report_a
  <> ") and report B ("
  <> task.report_b
  <> ") each once through the tool. Never guess their content."
}
