//// Explicit golden update. No test calls this entry point.

import gleam/list
import hub/replay_examples as examples
import simplifile

pub fn main() -> Nil {
  let cases = [examples.Success, examples.ToolError, examples.Interrupted]
  use example <- list.each(cases)
  let assert Ok(Nil) =
    simplifile.write(examples.path(example), examples.trace(example))
}
