//// The question of an agent on the page of a conversation (ADR-0062).

import gleam/list
import lustre/attribute as a
import lustre/element.{type Element}
import lustre/element/html as h
import people.{type Visit}
import questions

/// A question of the agent: a button for each option, and own words.
pub fn choice(
  question: questions.Question,
  visit: Visit,
  name: String,
) -> Element(Nil) {
  let path =
    "/session/"
    <> name
    <> "/turns/"
    <> question.turn_id
    <> "/questions/"
    <> question.id
  let form = fn(fields) {
    h.form([a.method("post"), a.action(path)], [
      hidden("csrf", visit.form_key),
      ..fields
    ])
  }
  let button = fn(option) {
    form([hidden("answer", option), h.button([], [h.text(option)])])
  }
  let deadline =
    "Without an answer before "
    <> question.expires_at
    <> " the agent goes on with: "
    <> question.fallback
  h.section([], [
    h.h3([], [h.text("The agent asks")]),
    h.pre([], [h.text(question.text)]),
    element.fragment(list.map(question.options, button)),
    form([
      h.label([], [
        h.text("Your own answer "),
        h.input([a.name("answer"), a.required(True)]),
      ]),
      h.button([], [h.text("Answer")]),
    ]),
    h.p([], [h.text(deadline)]),
  ])
}

fn hidden(name: String, value: String) -> Element(Nil) {
  h.input([a.type_("hidden"), a.name(name), a.value(value)])
}
