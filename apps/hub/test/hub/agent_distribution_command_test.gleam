import gleam/list
import gleam/result
import hub/operator

pub fn operator_accepts_distribution_preview_test() -> Nil {
  let preview = [
    "agent-distribution", "preview", "person-a", "https://git.example.test/a/b",
    "0123456789012345678901234567890123456789",
  ]
  assert result.is_error(operator.parse(preview))
  let reviewed =
    "bc02705545ddc0bfc94c2125a86670855b662a89e992798a03155d8d1cedb5af"
  assert result.is_ok(
    operator.parse(list.append(preview, ["--reviewed", reviewed])),
  )
}
