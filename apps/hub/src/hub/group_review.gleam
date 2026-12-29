//// The durable list receipt binds an approval card to the ordered calls that
//// created it. Card text is only a presentation, never a source of tools.

import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/result
import gleam/string
import hub/approval_target

pub type ProofMissing {
  ProofMissing
}

pub type Coverage {
  Coverage(asking: List(String), covered: List(String), together: Bool)
}

type Binding {
  Binding(plan: Bool, rows: List(#(Int, String)), digest: String)
}

pub fn receipt(
  routes: String,
  plan: Bool,
  rows: List(#(Int, String)),
  asking: List(Int),
  question: String,
) -> String {
  let numbers = list.map(asking, int.to_string) |> string.join(",")
  let binding =
    json.object([
      #("plan", json.bool(plan)),
      #(
        "rows",
        json.array(rows, fn(row) {
          json.object([
            #("number", json.int(row.0)),
            #("tool", json.string(row.1)),
          ])
        }),
      ),
      #("question", json.string(approval_target.fingerprint(question))),
    ])
  numbers <> "\n" <> routes <> "\n" <> json.to_string(binding)
}

pub fn confirmation(
  receipt: String,
) -> Result(#(String, String), ProofMissing) {
  use #(numbers, rest) <- result.map(
    string.split_once(receipt, "\n") |> result.replace_error(ProofMissing),
  )
  let routes = case string.split_once(rest, "\n") {
    Error(Nil) -> rest
    Ok(#(routes, _)) -> routes
  }
  #(numbers, routes)
}

pub fn member(receipt: String, number: Int, tool: String) -> Bool {
  case binding(receipt) {
    Ok(#(binding, asking)) ->
      list.contains(binding.rows, #(number, tool))
      && { binding.plan || list.contains(asking, int.to_string(number)) }
    Error(ProofMissing) -> False
  }
}

pub fn coverage(
  receipt: String,
  question: String,
) -> Result(Coverage, ProofMissing) {
  use #(binding, asking) <- result.try(binding(receipt))
  case binding.digest == approval_target.fingerprint(question), asking {
    True, [_, ..] -> {
      let selected =
        list.filter_map(binding.rows, fn(row) {
          case list.contains(asking, int.to_string(row.0)) {
            True -> Ok(row.1)
            False -> Error(Nil)
          }
        })
      let references = list.map(binding.rows, fn(row) { row.1 }) |> list.unique
      let selected_tools = list.unique(selected)
      let covered = case binding.plan {
        True -> references
        False -> selected_tools
      }
      case list.length(selected) == list.length(asking) {
        True ->
          Ok(Coverage(
            selected_tools,
            covered,
            binding.plan || list.length(references) > 1,
          ))
        False -> Error(ProofMissing)
      }
    }
    False, _ | _, [] -> Error(ProofMissing)
  }
}

fn binding(receipt: String) -> Result(#(Binding, List(String)), ProofMissing) {
  use #(numbers, rest) <- result.try(
    string.split_once(receipt, "\n") |> result.replace_error(ProofMissing),
  )
  use #(_, binding) <- result.try(
    string.split_once(rest, "\n") |> result.replace_error(ProofMissing),
  )
  let row = {
    use number <- decode.field("number", decode.int)
    use tool <- decode.field("tool", decode.string)
    decode.success(#(number, tool))
  }
  let decoder = {
    use plan <- decode.field("plan", decode.bool)
    use rows <- decode.field("rows", decode.list(row))
    use digest <- decode.field("question", decode.string)
    decode.success(Binding(plan:, rows:, digest:))
  }
  use binding <- result.map(
    json.parse(binding, decoder) |> result.replace_error(ProofMissing),
  )
  #(binding, string.split(numbers, ","))
}
