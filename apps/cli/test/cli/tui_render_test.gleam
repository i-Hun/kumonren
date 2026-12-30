import cli/tui_render
import gleam/list
import gleam/string

pub fn text_cannot_move_the_cursor_or_fake_another_field_test() -> Nil {
  let label = "a\u{1b}[2J\u{9b}9;9H\r\n\t\u{7f}\u{202e}b"
  assert tui_render.clip(label, 30) == "a[2J9;9Hb"
  assert tui_render.clip("猫猫xyz", 5) == "猫…"
}

pub fn a_clipped_approval_row_cannot_swallow_the_next_line_test() -> Nil {
  let buffer =
    tui_render.empty()
    |> tui_render.append("Arguments: " <> string.repeat("x", 6000) <> "\n")
    |> tui_render.append("Not sent.\n")
  let assert ["Not sent.", arguments] = tui_render.rows(buffer)
  assert string.starts_with(arguments, "Arguments: ")
}

pub fn a_live_reply_keeps_its_chunks_together_and_has_a_bounded_viewport_test() -> Nil {
  let buffer =
    list.repeat("old\n", 500)
    |> list.fold(tui_render.empty(), tui_render.append)
    |> tui_render.append("old reply\nlive")
    |> tui_render.append(" reply")
  let rows = tui_render.rows(buffer)
  assert list.take(rows, 2) == ["live reply", "old reply"]
  assert list.length(rows) < 500
  let packet =
    tui_render.frame(
      tui_render.size(8, 40),
      "Transcript",
      rows,
      0,
      "Allow this once? [y/n]",
      "y",
    )
  assert string.contains(packet, "\u{1b}[7;1HAllow this once? [y/n]")
  assert string.contains(packet, "\u{1b}[8;1H> y")
  assert !string.contains(packet, "\u{1b}[9;1H")
}
