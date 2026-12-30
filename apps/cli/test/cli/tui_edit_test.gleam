import cli/tui_edit
import gleam/list

pub fn a_paste_cannot_submit_a_line_with_its_own_enter_test() -> Nil {
  let paste = [
    "\u{1b}",
    "[",
    "2",
    "0",
    "0",
    "~",
    "y",
    "\r",
    "\u{1b}",
    "[",
    "2",
    "0",
    "1",
    "~",
  ]
  let edit = list.fold(paste, tui_edit.new(), typing)
  let assert tui_edit.Submit(_, "y\n") = tui_edit.key(edit, "\r")
  Nil
}

pub fn an_overflowed_line_cannot_become_an_approval_test() -> Nil {
  let edit = list.fold(["y", ..list.repeat("x", 4096)], tui_edit.new(), typing)
  let assert tui_edit.Rejected(ed) = tui_edit.key(edit, "\r")
  let assert tui_edit.Submit(_, "n") = tui_edit.key(typing(ed, "n"), "\r")
  Nil
}

pub fn a_paste_delimiter_split_across_an_input_boundary_still_rejects_the_paste_test() -> Nil {
  let edit =
    list.fold(["\u{1b}", "[", "2", "0"], tui_edit.new(), typing)
    |> tui_edit.clear
  let edit =
    list.fold(["0", "~", "y", "\u{1b}", "[", "2", "0", "1", "~"], edit, typing)
  let assert tui_edit.Rejected(next) = tui_edit.key(edit, "\r")
  let assert tui_edit.Submit(_, "y") = tui_edit.key(typing(next, "y"), "\r")
  Nil
}

fn typing(edit: tui_edit.Edit, key: String) -> tui_edit.Edit {
  let assert tui_edit.Editing(next) = tui_edit.key(edit, key)
  next
}
