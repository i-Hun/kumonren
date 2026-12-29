//// Rank small windows of the numbered text returned by read, never raw
//// command output. Only the exact edit command can change a file.

import agent_loop/text
import gleam/int
import gleam/list
import gleam/result
import gleam/set
import gleam/string

const fragment_bytes = 256

const max_lines = 8

/// Compare adjacent character pairs (Dice similarity), ignoring case and
/// outer whitespace for ranking only. Ties stay in file order.
pub fn closest(old: String, numbered: String) -> String {
  let sample =
    text.start(old, fragment_bytes)
    |> string.replace("\r\n", "\n")
    |> string.trim_end
    |> string.split("\n")
    |> list.take(max_lines)
  let target = pairs(string.join(sample, "\n"))
  let best =
    string.split(numbered, "\n")
    |> list.filter_map(fn(line) {
      // Continuation notes and the empty-file notice have no line number.
      use #(_, body) <- result.map(string.split_once(line, "|"))
      #(line, body)
    })
    |> list.window(list.length(sample))
    |> list.filter_map(fn(lines) {
      let candidate =
        list.map(lines, fn(line) { line.1 }) |> string.join("\n") |> pairs
      let common = set.size(set.intersection(target, candidate))
      let total = set.size(target) + set.size(candidate)
      case common > 0 && 8 * common >= total {
        True -> Ok(#(common, total, lines))
        False -> Error(Nil)
      }
    })
    |> list.sort(fn(a, b) { int.compare(b.0 * a.1, a.0 * b.1) })
    |> list.take(3)
  case best {
    [] -> ""
    _ -> {
      let fragments =
        list.map(best, fn(match) {
          let shown =
            list.map(match.2, fn(line) { line.0 }) |> string.join("\n")
          case string.code_unit_size(shown) > fragment_bytes {
            True -> text.start(shown, fragment_bytes) <> "…"
            False -> shown
          }
        })
      "\nClosest fragments from read:\n" <> string.join(fragments, "\n---\n")
    }
  }
}

fn pairs(value: String) -> set.Set(#(UtfCodepoint, UtfCodepoint)) {
  let points =
    text.start(value, fragment_bytes)
    |> string.trim
    |> string.lowercase
    |> string.to_utf_codepoints
  case points {
    [one] -> set.from_list([#(one, one)])
    _ -> list.window_by_2(points) |> set.from_list
  }
}
