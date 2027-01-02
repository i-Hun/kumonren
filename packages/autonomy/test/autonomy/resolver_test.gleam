//// What a person's agent decides alone, from the installation, the person and
//// the conversation.

import gleam/dict
import gleam/list
import gleam/option.{None, Some}
import person_autonomy.{
  type Aspect, type Value, AgentDecides, Ask, AskAboutAll, AskMe, Chat, Chosen,
  Drop, Final, Full, Grow, Idea, Limited, Machine, Mem, Message, Model, Plan,
  ReadOnly, ReversibleOnly, Review, Sched, Send, Settings, Skill, Stuck, Undo,
  Unlimited, Yolo,
}

fn untouched(mode: person_autonomy.Mode) -> person_autonomy.Settings {
  Settings(mode:, changes: dict.new(), tools: dict.new())
}

fn values(resolved: person_autonomy.Resolved) -> List(#(Aspect, Value)) {
  list.map(resolved.aspects, fn(one) { #(one.aspect, one.value) })
}

fn locked(resolved: person_autonomy.Resolved) -> List(Aspect) {
  list.filter(resolved.aspects, fn(one) { one.locked })
  |> list.map(fn(one) { one.aspect })
}

fn changed(resolved: person_autonomy.Resolved) -> List(Aspect) {
  list.filter(resolved.aspects, fn(one) { one.changed })
  |> list.map(fn(one) { one.aspect })
}

pub fn every_aspect_has_its_value_in_the_limited_mode_test() -> Nil {
  let resolved = person_autonomy.resolve(Unlimited, untouched(Limited), None)
  assert values(resolved)
    == [
      #(Stuck, AskMe),
      #(Ask, AskMe),
      #(Idea, AskMe),
      #(Plan, AskMe),
      #(Grow, AgentDecides),
      #(Model, AskMe),
      #(Drop, AskMe),
      #(Review, AskMe),
      #(Undo, AgentDecides),
      #(Final, AskMe),
      #(Send, AskMe),
      #(Machine, AskMe),
      #(Chat, AskMe),
      #(Message, AskMe),
      #(Sched, AskMe),
      #(Mem, AgentDecides),
      #(Skill, AgentDecides),
    ]
  assert changed(resolved) == []
  assert locked(resolved) == []
}

pub fn full_asks_about_critical_actions_only_and_is_the_default_test() -> Nil {
  let resolved = person_autonomy.resolve(Unlimited, untouched(Full), None)
  let asking =
    list.filter(resolved.aspects, fn(one) { one.value == AskMe })
    |> list.map(fn(one) { one.aspect })
  assert asking == [Final, Machine]
  assert !resolved.careful
  assert person_autonomy.default_mode == Full
}

pub fn yolo_asks_about_nothing_but_what_the_person_set_test() -> Nil {
  let resolved = person_autonomy.resolve(Unlimited, untouched(Yolo), None)
  assert list.length(resolved.aspects) == 17
  assert list.all(resolved.aspects, fn(one) {
    one.value == AgentDecides && !one.changed && !one.locked
  })
  assert !resolved.careful
  list.each(person_autonomy.aspects, fn(aspect) {
    let settings =
      Settings(..untouched(Yolo), changes: dict.from_list([#(aspect, AskMe)]))
    let resolved = person_autonomy.resolve(Unlimited, settings, None)
    assert person_autonomy.value(resolved, aspect) == AskMe
    assert resolved.explicit_asks == [aspect]
  })
}

pub fn every_mode_has_one_word_test() -> Nil {
  list.each([Limited, Full, Yolo], fn(mode) {
    assert person_autonomy.mode(person_autonomy.mode_word(mode)) == Ok(mode)
  })
  assert person_autonomy.mode("normal") == Error(person_autonomy.UnknownMode)
}

pub fn the_company_locks_what_cannot_be_taken_back_test() -> Nil {
  let settings =
    Settings(
      ..untouched(Yolo),
      changes: dict.from_list([#(Final, AgentDecides)]),
    )
  let resolved = person_autonomy.resolve(ReversibleOnly, settings, None)
  assert locked(resolved) == [Final, Send, Machine, Message, Sched]
  assert list.all(resolved.aspects, fn(one) {
    one.locked == { one.value == AskMe }
  })
  assert changed(resolved) == [Final]
  let read = person_autonomy.resolve(ReadOnly, settings, None)
  assert locked(read) == [Undo, Final, Send, Machine, Message, Sched]
}

pub fn a_difference_of_the_person_wins_over_the_mode_test() -> Nil {
  let settings =
    Settings(
      ..untouched(Limited),
      changes: dict.from_list([#(Stuck, AgentDecides), #(Skill, AskMe)]),
      tools: dict.from_list([#("jira/create_issue", AskMe)]),
    )
  let resolved = person_autonomy.resolve(Unlimited, settings, None)
  assert changed(resolved) == [Stuck, Skill]
  assert person_autonomy.value(resolved, Stuck) == AgentDecides
  assert person_autonomy.value(resolved, Skill) == AskMe
  // The same mode in a conversation keeps what the person changed.
  let same = person_autonomy.resolve(Unlimited, settings, Some(Chosen(Limited)))
  assert same.aspects == resolved.aspects
  assert same.tools == resolved.tools
  assert same.explicit_asks == resolved.explicit_asks
  assert same.explicit_asks == [Skill]
  assert list.contains(same.chosen_asks, Final)
  assert !list.contains(resolved.chosen_asks, Final)
}

pub fn another_mode_inherits_personal_questions_not_defaults_test() -> Nil {
  let settings =
    Settings(
      mode: Limited,
      changes: dict.from_list([#(Grow, AskMe), #(Stuck, AgentDecides)]),
      tools: dict.from_list([#("jira/create_issue", AskMe)]),
    )
  let yolo = person_autonomy.resolve(Unlimited, settings, Some(Chosen(Yolo)))
  assert person_autonomy.value(yolo, Grow) == AskMe
  assert changed(yolo) == [Grow]
  assert person_autonomy.value(yolo, Final) == AgentDecides
  assert person_autonomy.tool_value(yolo, "jira/create_issue", Undo) == AskMe

  let limited =
    person_autonomy.resolve(
      Unlimited,
      Settings(..settings, mode: Yolo),
      Some(Chosen(Limited)),
    )
  assert person_autonomy.value(limited, Stuck) == AskMe
}

pub fn restrictive_review_and_final_survive_a_different_conversation_preset_test() -> Nil {
  let settings =
    Settings(
      ..untouched(Limited),
      changes: dict.from_list([#(Review, AskMe), #(Final, AskMe)]),
    )
  let yolo = person_autonomy.resolve(Unlimited, settings, Some(Chosen(Yolo)))
  assert person_autonomy.value(yolo, Review) == AskMe
  assert person_autonomy.value(yolo, Final) == AskMe
  assert list.contains(yolo.explicit_asks, Review)
  assert list.contains(yolo.explicit_asks, Final)
  let settings =
    Settings(
      ..untouched(Yolo),
      changes: dict.from_list([#(Final, AgentDecides)]),
    )
  let limited =
    person_autonomy.resolve(ReversibleOnly, settings, Some(Chosen(Limited)))
  assert person_autonomy.value(limited, Final) == AskMe
  assert !list.contains(limited.explicit_asks, Final)
}

pub fn limited_keeps_every_question_that_the_person_set_test() -> Nil {
  let settings =
    Settings(
      ..untouched(Full),
      changes: dict.from_list([
        #(Review, AskMe),
        #(Final, AskMe),
        #(Grow, AskMe),
        #(Stuck, AgentDecides),
      ]),
    )
  let limited =
    person_autonomy.resolve(Unlimited, settings, Some(Chosen(Limited)))
  assert changed(limited) == [Grow, Review, Final]
  assert person_autonomy.value(limited, Grow) == AskMe
  assert person_autonomy.value(limited, Stuck) == AskMe
  assert limited.careful
}

pub fn a_conversation_that_asks_asks_about_all_test() -> Nil {
  let settings =
    Settings(
      mode: Full,
      changes: dict.new(),
      tools: dict.from_list([#("jira/create_issue", AgentDecides)]),
    )
  let resolved = person_autonomy.resolve(Unlimited, settings, Some(AskAboutAll))
  assert list.all(resolved.aspects, fn(one) {
    one.value == AskMe && !one.changed
  })
  assert resolved.tools == dict.new()
  assert person_autonomy.tool_value(resolved, "jira/create_issue", Undo)
    == AskMe
}

pub fn another_mode_of_a_conversation_keeps_only_the_tool_rules_that_ask_test() -> Nil {
  let settings =
    Settings(
      ..untouched(Full),
      tools: dict.from_list([
        #("crm/find", AskMe),
        #("crm/drop", AgentDecides),
      ]),
    )
  let drops = fn(conversation) {
    person_autonomy.resolve(Unlimited, settings, conversation)
    |> person_autonomy.tool_value("crm/drop", Final)
  }
  assert drops(None) == AgentDecides
  assert drops(Some(Chosen(Full))) == AgentDecides
  assert drops(Some(Chosen(Limited))) == AskMe
  let limited =
    person_autonomy.resolve(Unlimited, settings, Some(Chosen(Limited)))
  assert limited.tools == dict.from_list([#("crm/find", AskMe)])
}

/// The strictest mode never asks less than the person's own rules.
pub fn asking_about_all_keeps_the_rules_that_ask_test() -> Nil {
  let settings =
    Settings(
      ..untouched(Limited),
      tools: dict.from_list([
        #("crm/find", AskMe),
        #("crm/drop", AgentDecides),
      ]),
    )
  let resolved = person_autonomy.resolve(Unlimited, settings, Some(AskAboutAll))
  assert resolved.tools == dict.from_list([#("crm/find", AskMe)])
}

pub fn stricter_means_asking_about_anything_more_test() -> Nil {
  let resolve = fn(settings, conversation) {
    person_autonomy.resolve(Unlimited, settings, conversation)
  }
  let limited = resolve(untouched(Limited), None)
  let full = resolve(untouched(Full), None)
  assert person_autonomy.stricter(limited, than: full)
  assert !person_autonomy.stricter(full, than: limited)
  assert !person_autonomy.stricter(limited, than: limited)
  let asks = fn(value) {
    Settings(..untouched(Full), tools: dict.from_list([#("crm/find", value)]))
  }
  let ruled = resolve(asks(AskMe), None)
  assert person_autonomy.stricter(ruled, than: full)
  assert !person_autonomy.stricter(full, than: ruled)
  // A tool that the agent may use alone does not make the others ask less.
  let yolo = resolve(untouched(Yolo), None)
  let lets = resolve(asks(AgentDecides), None)
  assert person_autonomy.stricter(full, than: lets)
  assert person_autonomy.stricter(lets, than: yolo)
}

pub fn a_rule_of_a_tool_wins_over_the_aspect_but_not_the_ceiling_test() -> Nil {
  let settings =
    Settings(
      ..untouched(Limited),
      tools: dict.from_list([
        #("gitlab/delete_branch", AgentDecides),
        #("jira/create_issue", AskMe),
      ]),
    )
  let free = person_autonomy.resolve(Unlimited, settings, None)
  assert person_autonomy.tool_value(free, "gitlab/delete_branch", Final)
    == AgentDecides
  assert person_autonomy.tool_value(free, "jira/create_issue", Undo) == AskMe
  assert person_autonomy.tool_value(free, "jira/other", Undo) == AgentDecides
  let held = person_autonomy.resolve(ReversibleOnly, settings, None)
  assert person_autonomy.tool_value(held, "gitlab/delete_branch", Final)
    == AskMe
}

pub fn every_aspect_has_one_id_test() -> Nil {
  let resolved = person_autonomy.resolve(Unlimited, untouched(Limited), None)
  let ids =
    list.map(resolved.aspects, fn(one) { person_autonomy.aspect_id(one.aspect) })
  assert ids
    == [
      "stuck", "ask", "idea", "plan", "grow", "model", "drop", "review", "undo",
      "final", "send", "machine", "chat", "message", "sched", "mem", "skill",
    ]
  assert list.all(resolved.aspects, fn(one) {
    person_autonomy.aspect(person_autonomy.aspect_id(one.aspect))
    == Ok(one.aspect)
  })
  assert person_autonomy.aspect("other") == Error(person_autonomy.UnknownAspect)
}

pub fn the_strictest_limit_holds_in_any_order_test() -> Nil {
  let levels = [
    person_autonomy.Unlimited,
    person_autonomy.CriticalOnly,
    person_autonomy.ReversibleOnly,
    person_autonomy.ReadOnly,
  ]
  let settings =
    person_autonomy.Settings(person_autonomy.Yolo, dict.new(), dict.new())
  use #(one, index) <- list.each(list.index_map(levels, fn(a, i) { #(a, i) }))
  assert person_autonomy.level(person_autonomy.level_word(one)) == Ok(one)
  assert person_autonomy.held_to(person_autonomy.resolve(
      one,
      settings,
      option.None,
    ))
    == one
  use #(other, place) <- list.each(list.index_map(levels, fn(a, i) { #(a, i) }))
  let expected = case place > index {
    True -> other
    False -> one
  }
  assert person_autonomy.strictest(one, other) == expected
}
