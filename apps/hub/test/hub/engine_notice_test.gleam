import agent_loop
import history
import hub/grounding
import hub/traces/questions

pub fn the_cut_reply_notice_is_the_one_the_planner_knows_test() -> Nil {
  assert agent_loop.cut_reply_text == history.cut_reply_notice
}

pub fn the_empty_reply_notice_is_the_one_the_planner_knows_test() -> Nil {
  assert agent_loop.empty_reply_text == history.empty_reply_notice
}

pub fn a_notice_of_the_engine_is_no_source_of_an_instruction_test() -> Nil {
  let source = [history.User(history.empty_reply_notice)]
  assert !grounding.quoted(source, history.empty_reply_notice, True)
}

pub fn a_notice_of_the_engine_is_a_source_of_a_fact_test() -> Nil {
  let source = [history.User(history.empty_reply_notice)]
  assert grounding.quoted(source, history.empty_reply_notice, False)
}

pub fn a_notice_of_the_engine_is_not_what_the_person_asked_test() -> Nil {
  let recorded = [
    history.Recorded(1, history.Said(history.User("What is the total?"))),
    history.Recorded(2, history.Said(history.User(history.empty_reply_notice))),
  ]
  assert questions.of_turn(recorded) == ["What is the total?"]
}
