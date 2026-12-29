//// One pass may answer people with different language preferences. The link
//// chooses the person; the language of a conversation never does.

import gleam/erlang/process
import gleam/list
import gleam/string
import hub/company_people
import hub/mattermost/poller
import hub/mattermost_support.{type Hub, type Person, Sent} as mm
import hub/send_support
import hub/support
import mattermost
import people
import sessions

fn pass(hub: Hub, people: List(Person), text: String) -> List(mm.Sent) {
  let context =
    mm.with_mattermost(
      hub,
      list.map(people, fn(person) { mm.newer(person.channel) }),
      list.map(people, fn(person) {
        #(person.channel.id, mm.post(person, text))
      }),
      fn(channel, reply) {
        process.send(hub.sent, Sent(channel, reply))
        Ok(Nil)
      },
    )
  poller.pass(context)
  mm.drain(hub.sent)
}

pub fn one_pass_answers_each_link_in_its_own_language_test() -> Nil {
  use hub <- mm.hub
  let russian = mm.linked_to(hub, company_people.someone(hub.database, "A").id)
  let english = mm.linked_to(hub, company_people.someone(hub.database, "Б").id)
  let unset = mm.linked(hub)
  let assert Ok(Nil) =
    people.set_language(hub.database, russian.id, people.Russian)
  let assert Ok(Nil) =
    people.set_language(hub.database, english.id, people.English)
  let replies = pass(hub, [russian, unset, english], "stop")
  assert list.contains(
    replies,
    Sent(russian.channel.id, "Сейчас ничего не выполняется."),
  )
  assert list.contains(replies, Sent(english.channel.id, "Nothing is running."))
  assert list.contains(replies, Sent(unset.channel.id, "Nothing is running."))
}

pub fn relinking_uses_the_new_owner_even_for_the_link_reply_test() -> Nil {
  use hub <- mm.hub
  let old = mm.linked(hub)
  let new = company_people.someone(hub.database, "Anna")
  let assert Ok(Nil) = people.set_language(hub.database, new.id, people.Russian)
  let assert Ok(code) = mattermost.issue_code(hub.store, new.id)
  mm.pass(hub, old, [mm.post(old, "link " <> code)])
  let assert [linked] = mm.said(hub, old)
  assert string.contains(linked, "Аккаунт привязан")
  mm.pass(hub, old, [mm.post(old, "link " <> code)])
  let assert [expired] = mm.said(hub, old)
  assert string.contains(expired, "срок его действия истёк")
}

pub fn delayed_results_use_the_delivery_language_without_editing_agent_text_test() -> Nil {
  use hub <- mm.hub
  let person = mm.linked_to(hub, company_people.someone(hub.database, "A").id)
  let text = support.fresh("question")
  mm.pass(hub, person, [mm.post(person, text)])
  mm.finish(hub, mm.claim(hub, text))
  let assert Ok(Nil) =
    people.set_language(hub.database, person.id, people.Russian)
  mm.pass(hub, person, [])
  assert mm.said(hub, person)
    == ["```\nthe answer\n```\nЛичный черновик:\n```\nthe draft\n```"]
  let next = support.fresh("question")
  mm.pass(hub, person, [mm.post(person, next)])
  let turn = mm.claim(hub, next)
  let assert Ok(_) =
    sessions.fail_turn(
      hub.context.turns,
      turn_id: turn.id,
      claim_number: 1,
      code: "model_down",
    )
  mm.pass(hub, person, [])
  assert mm.said(hub, person) == ["Ошибка: model_down"]
}

pub fn approval_commands_and_arguments_are_not_translated_test() -> Nil {
  use hub <- mm.hub
  let person = mm.linked_to(hub, company_people.someone(hub.database, "A").id)
  let assert Ok(Nil) =
    people.set_language(hub.database, person.id, people.Russian)
  let text = support.fresh("question")
  mm.pass(hub, person, [mm.post(person, text)])
  let turn = mm.claim(hub, text)
  let assert #(200, _) =
    send_support.send(hub.context, turn, "c1", send_support.arguments)
  let assert #(200, _) = send_support.wait(hub.context, turn)
  mm.pass(hub, person, [])
  let assert [card] = mm.said(hub, person)
  assert string.starts_with(card, "Разрешить ")
  assert string.contains(card, send_support.arguments)
  let assert Ok(#(_, rest)) = string.split_once(card, "`approve ")
  let assert Ok(#(code, _)) = string.split_once(rest, "`")
  assert string.contains(card, "`deny " <> code <> "`")
  mm.pass(hub, person, [mm.post(person, "deny " <> code)])
  assert mm.said(hub, person) == ["Отклонено."]
}
