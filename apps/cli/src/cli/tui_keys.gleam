//// Input belongs to the scope and question that have been painted.

import cli/chat_screen.{type Input}
import cli/tui_edit.{type Edit}
import gleam/erlang/process.{type Subject}
import gleam/option.{type Option, None, Some}

pub opaque type Keys {
  Keys(
    editor: Edit,
    owner: Owner,
    question: Option(Question),
    pending: Option(Subject(Input)),
  )
}

type Owner {
  Opening
  Unpainted
  Visible
}

type Question {
  Question(prompt: String, answers: Subject(Input))
}

pub type Action {
  Edited
  Notice(String)
  Scroll(Int)
}

pub fn new() -> Keys {
  Keys(tui_edit.new(), Opening, None, None)
}

pub fn preview(keys: Keys) -> String {
  tui_edit.preview(keys.editor)
}

pub fn prompt(keys: Keys) -> String {
  case keys.question {
    Some(question) -> question.prompt
    None -> ""
  }
}

pub fn hide(keys: Keys) -> Keys {
  let owner = case keys.owner {
    Opening -> Opening
    Unpainted | Visible -> Unpainted
  }
  Keys(..keys, owner:, editor: tui_edit.clear(keys.editor))
}

pub fn painted(keys: Keys, usable: Bool) -> Keys {
  case keys.owner, usable {
    Unpainted, True -> Keys(..keys, owner: Visible)
    Opening, _ | Visible, True | Unpainted, False -> keys
    Visible, False -> hide(keys)
  }
}

pub fn scope_settled(keys: Keys) -> Keys {
  hide(Keys(..keys, owner: Unpainted))
}

pub fn question(keys: Keys, prompt: String, answers: Subject(Input)) -> Keys {
  hide(Keys(..keys, question: Some(Question(prompt, answers))))
}

pub fn question_ended(keys: Keys) -> Keys {
  let pending = case keys.question, keys.pending {
    Some(question), Some(pending) if question.answers == pending -> None
    _, pending -> pending
  }
  hide(Keys(..keys, question: None, pending:))
}

pub fn taken(keys: Keys, source: Subject(Input)) -> Keys {
  case keys.pending, keys.question {
    _, Some(question) if question.answers == source -> keys
    Some(pending), _ if pending == source -> Keys(..keys, pending: None)
    _, _ -> keys
  }
}

pub fn key(
  keys: Keys,
  char: String,
  ordinary: Subject(Input),
) -> #(Keys, Action) {
  case keys.owner {
    Opening -> #(
      discard(keys, char),
      Notice("Opening conversation; input ignored."),
    )
    Unpainted -> #(discard(keys, char), Edited)
    Visible ->
      case tui_edit.key(keys.editor, char) {
        tui_edit.Editing(editor) -> #(Keys(..keys, editor:), Edited)
        tui_edit.Rejected(editor) -> #(
          Keys(..keys, editor:),
          Notice("Input too long or contains controls. Not sent."),
        )
        tui_edit.Submit(editor, text) ->
          submit(Keys(..keys, editor:), text, ordinary)
      }
  }
}

fn discard(keys: Keys, char: String) -> Keys {
  Keys(..keys, editor: tui_edit.discard(keys.editor, char))
}

fn submit(
  keys: Keys,
  text: String,
  ordinary: Subject(Input),
) -> #(Keys, Action) {
  // Only key's Visible branch can reach this function.
  case text, keys.pending {
    "/up", _ -> #(keys, Scroll(-1))
    "/down", _ -> #(keys, Scroll(1))
    _, Some(_) -> #(keys, Notice("Previous input is still pending."))
    _, None -> {
      let #(destination, switching) = case keys.question {
        Some(question) -> #(question.answers, False)
        None -> #(ordinary, chat_screen.switches_scope(text))
      }
      process.send(destination, chat_screen.Typed(text))
      let keys = Keys(..keys, pending: Some(destination))
      case switching {
        True -> #(Keys(..keys, owner: Opening), Notice("Opening conversation…"))
        False -> #(keys, Notice(""))
      }
    }
  }
}
