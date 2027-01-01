import cli/tui_render
import gleam/int
import gleam/list
import gleam/string

pub fn text_cannot_move_the_cursor_or_fake_another_field_test() -> Nil {
  let label = "a\u{1b}[2J\u{9b}9;9H\r\n\t\u{7f}\u{202e}b"
  assert tui_render.clip(label, 30) == "a[2J9;9Hb"
  assert tui_render.clip("猫猫xyz", 5) == "猫…"
}

pub fn a_long_request_is_shown_to_its_end_at_every_width_test() -> Nil {
  let arguments =
    "Arguments: " <> string.repeat("harmless ", 700) <> "to: a@example.com"
  let buffer =
    tui_render.empty(tui_render.size(24, 80))
    |> tui_render.append("Tool: send_mail\n" <> arguments <> "\n")
    |> tui_render.append("Not sent.\n")
  list.each([80, 30, 120, 24, 80], fn(columns) {
    let size = tui_render.size(24, columns)
    let rows = tui_render.rows(tui_render.resize(buffer, size))
    let assert ["Not sent.", ..request] = rows
    let assert ["Tool: send_mail", ..shown] = list.reverse(request)
    assert string.concat(shown) == arguments
    assert list.all(rows, fn(row) { string.length(row) < columns })
    // Scrolling from the last row to the first puts every one on the screen.
    list.index_map(rows, fn(row, offset) {
      let packet = tui_render.frame(size, "", rows, offset, "", "")
      assert string.contains(packet, "H" <> row <> "\u{1b}[K")
    })
  })
}

pub fn resizing_back_and_forth_gives_the_rows_of_a_new_buffer_test() -> Nil {
  let text = "one\n\n" <> string.repeat("два 猫 e\u{301} ", 40) <> "\nopen"
  let wide = tui_render.size(24, 80)
  let narrow = tui_render.size(24, 30)
  let in_parts =
    string.to_utf_codepoints(text)
    |> list.map(fn(point) { string.from_utf_codepoints([point]) })
    |> list.fold(tui_render.empty(wide), tui_render.append)
  let whole = tui_render.append(tui_render.empty(wide), text)
  assert in_parts == whole
  let resized = tui_render.resize(whole, narrow)
  assert resized == tui_render.append(tui_render.empty(narrow), text)
  assert tui_render.resize(resized, wide) == whole
}

pub fn wide_letters_and_marks_fit_their_row_and_stay_whole_test() -> Nil {
  let size = tui_render.size(24, 24)
  let rows = fn(text) {
    tui_render.empty(size)
    |> tui_render.append(text)
    |> tui_render.rows
    |> list.reverse
  }
  assert rows(string.repeat("猫", 12)) == [string.repeat("猫", 11), "猫"]
  let letters = string.repeat("x", 21)
  assert rows(letters <> "e\u{301}!") == [letters <> "e\u{301}", "!"]
  let russian = string.repeat("ж", 23)
  assert rows(russian) == [russian]
  // More marks than a row reserves space for are still all there.
  let marks = "e" <> string.repeat("\u{301}", 30)
  assert string.concat(rows(marks)) == marks
  assert rows("a\u{1b}[2J\u{202e}b") == ["a[2Jb"]
}

pub fn a_question_that_fits_the_page_opens_with_all_its_rows_test() -> Nil {
  // A page of 20 rows, with two earlier rows of context.
  let size = tui_render.size(24, 80)
  let offset = fn(rows) { int.max(0, tui_render.question_offset(size, rows)) }
  assert offset(17) == 0
  assert offset(19) == 0
  assert offset(20) == 0
  // A longer one is read from its first row, below the context.
  assert offset(21) == 3
}

pub fn a_frame_says_where_in_a_long_text_it_is_test() -> Nil {
  let size = tui_render.size(8, 60)
  let frame = fn(count, offset) {
    tui_render.frame(size, "", list.repeat("row", count), offset, "", "")
  }
  assert string.contains(frame(10, 3), "Rows 4-7 of 10 | /list")
  assert string.contains(frame(4, 0), "H/list")
}

pub fn a_live_reply_keeps_its_chunks_together_and_has_a_bounded_viewport_test() -> Nil {
  let buffer =
    list.repeat("old\n", 3000)
    |> list.fold(tui_render.empty(tui_render.size(8, 40)), tui_render.append)
    |> tui_render.append("old reply\nlive")
    |> tui_render.append(" reply")
  let rows = tui_render.rows(buffer)
  assert list.take(rows, 2) == ["live reply", "old reply"]
  assert list.length(rows) < 3000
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
