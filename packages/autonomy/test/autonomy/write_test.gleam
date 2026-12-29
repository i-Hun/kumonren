//// The changes of a person's settings, against a fake store.

import autonomy/write/handler.{
  ChooseMode, Lower, Reset, SetAspect, SetTool, Store, TooManyTools,
}
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{type Option, None, Some}
import person_autonomy.{
  type Aspect, type Mode, type Value, AgentDecides, AskMe, Full, Limited, Sched,
  Yolo,
}

const rules = handler.Rules(Full, follows)

fn follows(mode: Mode, aspect: Aspect, value: Value) -> Bool {
  person_autonomy.mode_value(mode, aspect) == value
}

fn store(
  chosen: Option(Mode),
  tools: Int,
) -> #(handler.Store(Mode, Aspect, Value), Subject(String)) {
  let written = process.new_subject()
  let note = fn(what) {
    process.send(written, what)
    Ok(Nil)
  }
  let store =
    Store(
      lock: fn(_) { Ok(chosen) },
      set_mode: fn(_, _) { note("mode") },
      drop_differences: fn(_) { note("drop differences") },
      drop_tools: fn(_) { note("drop tools") },
      put_difference: fn(_, _, _) { note("put difference") },
      drop_difference: fn(_, _) { note("drop difference") },
      put_tool: fn(_, _, _) { note("put tool") },
      drop_tool: fn(_, _) { note("drop tool") },
      other_tools: fn(_, _) { Ok(tools) },
    )
  #(store, written)
}

fn written(subject: Subject(String)) -> List(String) {
  case process.receive(subject, 0) {
    Ok(what) -> [what, ..written(subject)]
    Error(Nil) -> []
  }
}

fn done(
  chosen: Option(Mode),
  command: handler.Command(Mode, Aspect, Value),
) -> List(String) {
  let #(store, log) = store(chosen, 0)
  assert handler.handle(store, rules, command) == Ok(Nil)
  written(log)
}

pub fn another_mode_drops_what_was_changed_test() -> Nil {
  let all = ["mode", "drop differences", "drop tools"]
  assert done(Some(Limited), ChooseMode("p", Full)) == all
  assert done(Some(Full), ChooseMode("p", Yolo)) == all
  assert done(None, ChooseMode("p", Limited)) == all
}

pub fn the_same_mode_keeps_it_test() -> Nil {
  assert done(Some(Full), ChooseMode("p", Full)) == []
  // Nobody chose it yet, but it held already.
  assert done(None, ChooseMode("p", Full)) == ["mode"]
}

pub fn a_lower_mode_keeps_what_was_changed_test() -> Nil {
  assert done(Some(Yolo), Lower("p", Full)) == ["mode"]
}

pub fn only_a_difference_is_kept_test() -> Nil {
  let set = fn(chosen, aspect, value) {
    done(chosen, SetAspect("p", aspect, value))
  }
  assert set(Some(Limited), Sched, AgentDecides) == ["put difference"]
  assert set(Some(Limited), Sched, AskMe) == ["drop difference"]
  assert set(None, Sched, AgentDecides) == ["drop difference"]
  assert set(None, Sched, AskMe) == ["put difference"]
}

pub fn the_changes_are_undone_without_the_tools_test() -> Nil {
  assert done(None, Reset("p")) == ["drop differences"]
}

pub fn a_person_has_a_bounded_number_of_tool_rules_test() -> Nil {
  assert done(None, SetTool("p", "a/b", Some(AskMe))) == ["put tool"]
  assert done(None, SetTool("p", "a/b", None)) == ["drop tool"]
  let #(full_up, log) = store(None, handler.max_tools)
  assert handler.handle(full_up, rules, SetTool("p", "a/b", Some(AskMe)))
    == Error(TooManyTools)
  assert list.is_empty(written(log))
}
