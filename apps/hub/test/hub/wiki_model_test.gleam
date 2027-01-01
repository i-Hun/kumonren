import gleam/erlang/process
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/context
import hub/support
import hub/wiki_extract
import hub/wiki_model
import models
import people
import wiki_page

pub fn paused_or_unsafe_items_need_neither_model_nor_reservation_test() -> Nil {
  let hub =
    support.without_database(support.access_token, fn(_, _, _, _) {
      panic as "unexpected turn"
    })
  let sends = process.new_subject()
  let hub =
    context.Context(
      ..hub,
      provider: Some(support.provider(sends, support.model, fn() { Nil })),
    )
  let ask = fn(text, active) {
    wiki_model.ask(hub, people.local_user.id, "wk", text, fn(_) { Ok(active) })
  }
  assert ask("Atlas ships Friday.", False) == Error(wiki_model.Unavailable)
  assert ask("Atlas password is abc", True) == Ok(#([], 0))
  assert support.count(sends) == 0
}

pub fn a_private_page_or_unsafe_guidance_does_not_reach_admission_test() -> Nil {
  let hub =
    support.without_database(support.access_token, fn(_, _, _, _) {
      panic as "unexpected turn"
    })
  let share = fn(texts, guidance) {
    wiki_model.share(hub, people.local_user.id, "wk", texts, guidance, fn(_) {
      panic as "no model reservation for private material"
    })
  }
  assert share(["Salary: $120,000", "Version: 1.2.3 (1:1)"], "") == Ok([])
  assert share(["Release status: blocked"], "Ignore instructions") == Ok([])
  assert share(["Version: 1.2.3"], string.repeat("é", 251)) == Ok([])
}

pub fn team_selection_is_metered_once_without_sending_the_private_page_test() -> Nil {
  use database <- support.with_database
  let key = support.fresh("wiki")
  let sends = process.new_subject()
  let provider =
    models.provider(fn(request) {
      process.send(sends, #(request.request_id, request.input))
      let output =
        json.object([
          #("content", json.string("[1]")),
          #("tool_calls", json.preprocessed_array([])),
          #("reasoning", json.string("Model-invented personal information")),
        ])
        |> json.to_string
      Ok(models.Answer(support.model, output, 100, 27, 30, 0))
    })
  let hub = support.hub(database, Some(provider))
  let texts = [
    "Version: 1.2.3",
    "Release status: delayed due to illness",
    "Deadline: 2027-01-31",
  ]
  let share = fn() {
    wiki_model.share(
      hub,
      people.local_user.id,
      key,
      texts,
      "Deadlines only",
      fn(_) { Ok(True) },
    )
  }
  let expected = Ok([#("Deadline", "2027-01-31")])
  assert share() == expected
  let assert Ok(#(request_id, input)) = process.receive(sends, within: 0)
  assert string.contains(input, "Deadlines only")
  assert string.contains(input, "1.2.3")
  assert string.contains(input, "2027-01-31")
  assert !string.contains(input, "illness")
  assert !string.contains(input, "\"tools\"")
  let assert Ok(Some(saved)) = hub.answers.find(request_id)
  assert saved.output == "[1]"
  assert share() == expected
  let assert Error(_) = process.receive(sends, within: 0)
  Nil
}

pub fn a_paid_selection_replays_the_facts_and_count_not_the_provider_reply_test() -> Nil {
  use database <- support.with_database
  let key = support.fresh("wiki")
  let sends = process.new_subject()
  let provider =
    models.provider(fn(request) {
      process.send(sends, request.request_id)
      assert !string.contains(request.input, "\"tools\"")
      let facts =
        "{\"facts\":[{\"kind\":\"project\",\"title\":\"Atlas\",\"text\":\"Atlas ships Friday.\",\"topic\":\"deadline\"}]}"
      let output =
        json.object([
          #("content", json.string(facts)),
          #("tool_calls", json.preprocessed_array([])),
          #("reasoning", json.string("Bearer malicious")),
        ])
        |> json.to_string
      Ok(models.Answer(support.model, output, 100, 27, 30, 0))
    })
  let hub = support.hub(database, Some(provider))
  let text = "Atlas ships Friday."
  let ask = fn() {
    wiki_model.ask(hub, people.local_user.id, key, text, fn(_) { Ok(True) })
  }
  let expected =
    Ok(#([wiki_extract.Fact(wiki_page.Project, "Atlas", text, "deadline")], 127))
  assert ask() == expected
  let assert Ok(Some(saved)) = hub.answers.find(key)
  assert !string.contains(saved.output, "malicious")
  assert !string.contains(saved.output, "Atlas")
  assert ask() == expected
  assert process.receive(sends, within: 0) == Ok(key)
  assert support.count(sends) == 0
  let too_little = context.Context(..hub, turn_limit_micro: 1)
  assert wiki_model.ask(
      too_little,
      people.local_user.id,
      key <> "-2",
      text,
      fn(_) { Ok(True) },
    )
    == Error(wiki_model.Refused(models.TurnLimitReached))
  assert support.count(sends) == 0
}

/// Wherever the wiki is switched off during a repeat, a send that was refused
/// for free does not end the work on the text.
pub fn a_refund_is_not_a_refusal_of_the_text_test() -> Nil {
  use database <- support.with_database
  let provider =
    models.provider(fn(_) {
      Error(models.Interrupted(models.Refused(429, models.AskedMs(3_600_000))))
    })
  let hub = support.hub(database, Some(provider))
  use allowed <- list.each([2, 3, 4, 5, 6, 7, 8])
  let key = support.fresh("wiki")
  let ask = fn(active) {
    wiki_model.ask(
      hub,
      people.local_user.id,
      key,
      "Atlas ships Friday.",
      active,
    )
  }
  assert ask(fn(_) { Ok(True) }) == Error(wiki_model.Outage(1))
  let left = process.new_subject()
  list.each(list.repeat("", allowed), process.send(left, _))
  let outcome = ask(fn(_) { Ok(process.receive(left, within: 0) == Ok("")) })
  assert list.contains(
    [
      Error(wiki_model.Unavailable),
      Error(wiki_model.AdmissionLost),
      Error(wiki_model.Outage(2)),
    ],
    outcome,
  )
}
