//// Which messages of the person stay word for word when the work around them
//// is summarised. Pure.

import gleam/int
import gleam/list
import history/size
import history/working_copy.{type Line}

/// The part of the room after the opening that such messages may take.
const share = 4

pub fn budget(limit: Int, opening: Int) -> Int {
  int.max(0, limit - opening) / share
}

/// The lines that a summary through `cut` covers.
pub fn through(lines: List(Line), cut: Int) -> List(Line) {
  list.take_while(lines, fn(line) { line.sequence <= cut })
}

/// The newest lines that take at most `budget` tokens, in their order. Only
/// the oldest ones are ever left out.
pub fn newest(lines: List(Line), budget: Int) -> List(Line) {
  let #(kept, _) =
    list.reverse(lines)
    |> list.fold_until(#([], budget), fn(state, line) {
      let #(kept, left) = state
      let left = left - size.estimate(line.message)
      case left >= 0 {
        True -> list.Continue(#([line, ..kept], left))
        False -> list.Stop(state)
      }
    })
  kept
}

/// One budget for two runs of lines, `older` before `newer`.
pub fn split(
  older: List(Line),
  newer: List(Line),
  budget: Int,
) -> #(List(Line), List(Line)) {
  let kept = newest(list.append(older, newer), budget)
  let from_newer = int.min(list.length(kept), list.length(newer))
  let from_older = list.length(kept) - from_newer
  #(
    list.drop(older, list.length(older) - from_older),
    list.drop(newer, list.length(newer) - from_newer),
  )
}
