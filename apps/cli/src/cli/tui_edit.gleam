//// The append/backspace editor of the full-screen input row. A line over the
//// limit is refused whole, never shortened to a command or approval choice.

import cli/tui_render
import gleam/list
import gleam/string

pub opaque type Edit {
  Edit(reversed: List(String), length: Int, rejected: Bool, mode: Mode)
}

type Mode {
  Typing
  Escape
  Ss3
  Csi(prefix: String)
  Paste
  PasteEscape
  PasteCsi(prefix: String)
}

pub type Action {
  Editing(Edit)
  Submit(Edit, String)
  Rejected(Edit)
}

pub fn new() -> Edit {
  Edit([], 0, False, Typing)
}

/// A half-typed line belongs to the old prompt, not a new question. Discard
/// the rest of any paste that started there, including a partial delimiter.
pub fn clear(edit: Edit) -> Edit {
  case edit.mode {
    Escape
    | Csi("")
    | Csi("2")
    | Csi("20")
    | Csi("200")
    | Paste
    | PasteEscape
    | PasteCsi(_) -> Edit(..new(), rejected: True, mode: edit.mode)
    Typing | Ss3 | Csi(_) -> Edit(..new(), mode: edit.mode)
  }
}

pub fn preview(edit: Edit) -> String {
  edit.reversed |> list.take(116) |> list.reverse |> string.concat
}

/// Track escape delimiters while input is blocked, without retaining any text.
pub fn discard(edit: Edit, char: String) -> Edit {
  case key(clear(edit), char) {
    Editing(next) -> clear(next)
    Submit(next, _) | Rejected(next) -> next
  }
}

pub fn key(edit: Edit, char: String) -> Action {
  case edit.mode, char {
    Typing, "\r" | Typing, "\n" ->
      case edit.rejected {
        True -> Rejected(new())
        False -> Submit(new(), edit.reversed |> list.reverse |> string.concat)
      }
    Typing, "\u{8}" | Typing, "\u{7f}" ->
      case edit.reversed {
        [] -> Editing(edit)
        [_, ..rest] ->
          Editing(Edit(..edit, reversed: rest, length: edit.length - 1))
      }
    Typing, "\u{15}" -> Editing(new())
    Typing, "\u{1b}" -> Editing(Edit(..edit, mode: Escape))
    Escape, "[" -> Editing(Edit(..edit, mode: Csi("")))
    Escape, "O" -> Editing(Edit(..edit, mode: Ss3))
    Escape, _ | Ss3, _ -> Editing(Edit(..edit, mode: Typing))
    Csi(prefix), _ -> sequence(edit, prefix, char, False)
    Paste, "\u{1b}" -> Editing(Edit(..edit, mode: PasteEscape))
    Paste, "\r" | Paste, "\n" -> add(edit, "\n")
    Paste, "\t" -> add(edit, " ")
    PasteEscape, "[" -> Editing(Edit(..edit, mode: PasteCsi("")))
    PasteEscape, _ -> Editing(Edit(..edit, rejected: True, mode: Paste))
    PasteCsi(prefix), _ -> sequence(edit, prefix, char, True)
    Typing, _ | Paste, _ ->
      case <<char:utf8>> {
        <<code:utf8_codepoint>> ->
          case tui_render.visible(string.utf_codepoint_to_int(code)) {
            True -> add(edit, char)
            False -> Editing(Edit(..edit, rejected: True))
          }
        _ -> Editing(Edit(..edit, rejected: True))
      }
  }
}

fn sequence(edit: Edit, prefix: String, char: String, pasted: Bool) -> Action {
  case pasted, prefix, char {
    False, "200", "~" -> Editing(Edit(..edit, mode: Paste))
    True, "201", "~" -> Editing(Edit(..edit, mode: Typing))
    _, _, _ -> {
      let done = case <<char:utf8>> {
        <<code:utf8_codepoint>> -> {
          let value = string.utf_codepoint_to_int(code)
          value >= 0x40 && value <= 0x7E
        }
        _ -> True
      }
      let prefix = case string.code_unit_size(prefix) >= 3 {
        True -> "!"
        False -> prefix <> char
      }
      let mode = case pasted, done {
        False, True -> Typing
        False, False -> Csi(prefix)
        True, True -> Paste
        True, False -> PasteCsi(prefix)
      }
      Editing(Edit(..edit, mode:))
    }
  }
}

fn add(edit: Edit, char: String) -> Action {
  case edit.rejected || edit.length == 4096 {
    True -> Editing(Edit(..edit, rejected: True))
    False ->
      Editing(
        Edit(..edit, reversed: [char, ..edit.reversed], length: edit.length + 1),
      )
  }
}
