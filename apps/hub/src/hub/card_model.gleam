//// A card never inherits the operator's first route, even when it is the only one.

import gleam/list
import gleam/option.{type Option, None, Some}
import hub/context.{type Context}
import hub/model_setting
import sessions
import tasks

pub fn names(context: Context) -> List(String) {
  model_setting.names(context.model, context.additional_models)
}

/// Null removes an override; a retired name may be read but not selected.
pub fn validate(
  context: Context,
  model: Option(String),
) -> Result(Nil, tasks.Refusal) {
  case model {
    None -> Ok(Nil)
    Some(name) ->
      case list.contains(names(context), name) {
        True -> Ok(Nil)
        False -> Error(tasks.Invalid("model"))
      }
  }
}

pub fn note(model: Option(String)) -> String {
  case model {
    None -> "Choose a model for this card before starting it."
    Some(_) ->
      "The model for this card is no longer available. Choose another model."
  }
}

pub fn notice(model: Option(String)) -> tasks.SystemNotice {
  case model {
    None -> tasks.ModelNotSelected
    Some(_) -> tasks.ModelUnavailable
  }
}

/// The split of a part was over before the part was done.
pub fn split_over() -> #(String, Option(tasks.SystemNotice)) {
  #(
    "The task that split off this part ended or ran out of time before the part was done. Unblock the card to run it again.",
    Some(tasks.HubNotice("part_stopped")),
  )
}

pub fn agent_gone() -> #(String, Option(tasks.SystemNotice)) {
  #(
    "The agent that this part was given to is not available.",
    Some(tasks.HubNotice("agent_gone")),
  )
}

/// Blocks the attempt of a failed turn. A failure of the model is a notice, and
/// so is one after the turn `acted`: whoever starts it again has to look first.
pub fn block_failed(
  store: tasks.Store,
  board: String,
  task: String,
  claim: Int,
  code: String,
  model: Option(String),
  acted acted: Bool,
) -> Result(tasks.Outcome, tasks.Refusal) {
  let #(reason, words, notice) = case code {
    "model_unavailable" | "model_not_selected" -> #(
      tasks.NeedsInput,
      note(model),
      Some(notice(model)),
    )
    "model_no_answer" -> #(
      tasks.Transient,
      "The model provider did not answer, also after repeated requests. The failure is temporary: run the card again later.",
      Some(tasks.ModelNoAnswer),
    )
    // Seen only when an engine asked for the turn of the part.
    "split_over" -> {
      let #(words, notice) = split_over()
      #(tasks.NeedsInput, words, notice)
    }
    _ -> #(tasks.Transient, code, None)
  }
  let #(words, notice) = case acted {
    True -> #(code, Some(tasks.FailedAfterActions))
    False -> #(words, notice)
  }
  tasks.block_noticed(store, board, task, claim, reason, words, notice)
}

pub fn require(
  context: Context,
  model: Option(String),
) -> Result(String, sessions.Refusal) {
  case model {
    None -> Error(sessions.ModelNotSelected)
    Some(name) ->
      case validate(context, model) {
        Ok(Nil) -> Ok(name)
        Error(_) -> Error(sessions.ModelUnavailable)
      }
  }
}
