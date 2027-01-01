//// Whose conversations the list shows, and that a name or a removal reaches
//// only one's own.

import audit
import gleam/bit_array
import gleam/float
import gleam/http.{Delete, Put}
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/order
import gleam/string
import gleam/time/duration
import gleam/time/timestamp
import hub/action_log_support as log
import hub/company_people
import hub/context.{type Context}
import hub/conversation_list_support.{Shown} as lists
import hub/openapi
import hub/openapi_broken
import hub/record
import hub/support
import people.{type Person}
import pog
import rights
import storage
import wisp/simulate

fn with_two(run: fn(Context, Person, Person) -> Nil) -> Nil {
  use database <- support.with_database
  let ann = company_people.someone(database, "Ann")
  let bob = company_people.someone(database, "Bob")
  run(support.hub(database, None), ann, bob)
}

fn numbers(count: Int) -> List(Int) {
  int.range(from: 1, to: count + 1, with: [], run: list.prepend)
  |> list.reverse
}

pub fn one_name_of_two_people_is_two_entries_test() -> Nil {
  use context, ann, bob <- with_two
  let name = support.fresh("s")
  let first = lists.say(context, ann, None, name, "Private of Ann")
  let second = lists.say(context, bob, None, name, "Private of Bob")
  let of_ann = lists.page(context, ann, None)
  let of_bob = lists.page(context, bob, None)
  assert of_ann.shown == [Shown(name, None, "Private of Ann")]
  assert of_bob.shown == [Shown(name, None, "Private of Bob")]
  use id <- list.each([first, second])
  assert !string.contains(of_ann.body <> of_bob.body, id)
}

pub fn somebody_without_conversations_gets_an_empty_list_test() -> Nil {
  use context, ann, _ <- with_two
  assert lists.listed(context, ann, None)
    == #(200, "{\"sessions\":[],\"active\":[],\"next_cursor\":null}")
}

pub fn a_conversation_of_another_person_cannot_be_changed_test() -> Nil {
  use context, ann, bob <- with_two
  let #(name, absent) = #(support.fresh("s"), support.fresh("s"))
  let id = lists.say(context, ann, None, name, "Private of Ann")
  use name <- list.each([name, id, absent])
  assert lists.rename(context, bob, name, "Mine") == lists.unknown
  assert lists.remove(context, bob, name) == lists.unknown
  assert lists.rename(context, people.local_user, name, "Mine") == lists.unknown
  assert lists.remove(context, people.local_user, name) == lists.unknown
  assert list.map(lists.page(context, ann, None).shown, fn(shown) {
      shown.title
    })
    == ["Private of Ann"]
}

pub fn a_person_renames_and_removes_their_own_test() -> Nil {
  use context, ann, _ <- with_two
  let #(name, other) = #(support.fresh("s"), support.fresh("s"))
  let id = lists.say(context, ann, None, name, "Hello")
  lists.say(context, ann, None, other, "Other")
  assert lists.rename(context, ann, name, "  Plan \"A\" ")
    == #(200, "{\"title\":\"Plan \\\"A\\\"\"}")
  assert lists.page(context, ann, None).shown
    == [Shown(other, None, "Other"), Shown(name, None, "Plan \"A\"")]
  assert lists.remove(context, ann, name) == #(204, "")
  assert lists.remove(context, ann, name) == #(204, "")
  assert lists.page(context, ann, None).shown == [Shown(other, None, "Other")]
  lists.message(context, id, "Again")
  assert lists.page(context, ann, None).shown
    == [Shown(name, None, "Plan \"A\""), Shown(other, None, "Other")]
}

pub fn a_wrong_title_changes_nothing_test() -> Nil {
  use context, ann, _ <- with_two
  let name = support.fresh("s")
  lists.say(context, ann, None, name, "Hello")
  assert lists.rename(context, ann, name, "a\nb")
    == #(422, "{\"error\":\"invalid_title\"}")
  assert lists.page(context, ann, None).shown == [Shown(name, None, "Hello")]
}

pub fn the_time_of_the_last_message_is_shown_test() -> Nil {
  use context, ann, _ <- with_two
  let name = support.fresh("s")
  let id = lists.say(context, ann, None, name, "Hello")
  let shown = fn() {
    let answer = openapi.parse(lists.page(context, ann, None).body)
    let assert Some([entry]) = openapi.items(openapi.at(answer, ["sessions"]))
    let assert openapi.Text(time) = openapi.at(entry, ["last_message_at"])
    assert string.ends_with(time, "Z")
    let assert Ok(time) = timestamp.parse_rfc3339(time)
    time
  }
  let first = shown()
  let age = timestamp.difference(first, timestamp.system_time())
  assert float.absolute_value(duration.to_seconds(age)) <. 60.0
  lists.message(context, id, "Again")
  assert timestamp.compare(shown(), first) == order.Gt
}

/// A team conversation goes from the list with the role, and so does the right
/// to change it.
pub fn a_team_conversation_is_listed_while_its_person_is_a_member_test() -> Nil {
  use context, ann, _ <- with_two
  use admin <- company_people.with_administrator(context.database)
  use person <- list.each([ann, people.local_user])
  let team = company_people.team_of(context.database, admin, person.id)
  let name = support.fresh("s")
  let id = lists.say(context, person, Some(team), name, "For the team")
  let change = fn(method, path) {
    let request = simulate.request(method, "/") |> lists.titled("Of the team")
    let path = "teams/{team}/sessions/{name}" <> path
    lists.call(context, person, method, path, [team, name], request)
  }
  assert change(Put, "/title") == #(200, "{\"title\":\"Of the team\"}")
  let page = lists.page(context, person, None)
  assert list.first(page.shown) == Ok(Shown(name, Some(team), "Of the team"))
  assert !string.contains(page.body, id)
  // The personal route does not know it.
  assert lists.remove(context, person, name) == lists.unknown
  leave(context.database, admin, team, person.id)
  let page = lists.page(context, person, None)
  assert !string.contains(page.body, name)
  assert !string.contains(page.body, id)
  assert change(Put, "/title") == lists.unknown
  assert change(Delete, "") == lists.unknown
}

fn leave(
  database: pog.Connection,
  admin: String,
  team: String,
  member: String,
) -> Nil {
  let assert Ok(_) =
    rights.change_role(
      rights.postgres(database),
      scope: "team/" <> team,
      member:,
      role: None,
      seen: 1,
      person: admin,
    )
  Nil
}

pub fn the_local_user_sees_what_belongs_to_nobody_else_test() -> Nil {
  use context, ann, _ <- with_two
  let #(mine, theirs) = #(support.fresh("s"), support.fresh("s"))
  lists.say(context, people.local_user, None, mine, "Of the local user")
  let id = lists.say(context, ann, None, theirs, "Private of Ann")
  let page = lists.page(context, people.local_user, None)
  assert list.first(page.shown) == Ok(Shown(mine, None, "Of the local user"))
  use private <- list.each([id, theirs, "Private of Ann"])
  assert !string.contains(page.body, private)
}

/// The first message of a colleague comes after the hub has read whose the
/// conversations are, and before it reads the page.
pub fn a_conversation_that_starts_meanwhile_stays_private_test() -> Nil {
  use context, ann, _ <- with_two
  let #(mine, theirs) = #(support.fresh("s"), support.fresh("s"))
  lists.say(context, people.local_user, None, mine, "Of the local user")
  let raced = {
    use <- lists.after_owners(context)
    lists.say(context, ann, None, theirs, "Private of Ann")
    Nil
  }
  let page = lists.page(raced, people.local_user, None)
  assert list.first(page.shown) == Ok(Shown(mine, None, "Of the local user"))
  assert !string.contains(page.body, "Private of Ann")
  // The conversation was there: its person sees it.
  assert lists.page(context, ann, None).shown
    == [Shown(theirs, None, "Private of Ann")]
}

/// Their own that starts meanwhile has its name and its team at once.
pub fn a_team_conversation_that_starts_meanwhile_has_its_name_test() -> Nil {
  use context, _, _ <- with_two
  use admin <- company_people.with_administrator(context.database)
  let team =
    company_people.team_of(context.database, admin, people.local_user.id)
  let name = support.fresh("s")
  let raced = {
    use <- lists.after_owners(context)
    lists.say(context, people.local_user, Some(team), name, "For the team")
    Nil
  }
  let page = lists.page(raced, people.local_user, None)
  assert list.first(page.shown) == Ok(Shown(name, Some(team), "For the team"))
}

/// A shorter page would tell the local user that somebody has just started a
/// conversation, so it is read again.
pub fn a_page_is_full_also_when_a_colleague_came_in_between_test() -> Nil {
  use context, ann, _ <- with_two
  let local = people.local_user
  let theirs = support.fresh("theirs")
  let mine = list.map(numbers(51), fn(_) { support.fresh("s") })
  list.each(mine, lists.say(context, local, None, _, "Mine"))
  let raced = {
    use <- lists.after_owners(context)
    lists.say(context, ann, None, theirs, "Private of Ann")
    Nil
  }
  let page = lists.page(raced, local, None)
  assert list.map(page.shown, fn(shown) { shown.name })
    == list.reverse(mine) |> list.take(50)
  assert page == lists.page(context, local, None)
}

/// Every reading of the page finds one more conversation of a colleague.
pub fn a_page_that_never_settles_is_not_given_test() -> Nil {
  use context, ann, _ <- with_two
  let raced = {
    use <- lists.after_owners(context)
    lists.say(context, ann, None, support.fresh("s"), "Private of Ann")
    Nil
  }
  assert lists.listed(raced, people.local_user, None)
    == #(503, "{\"error\":\"try_again\"}")
}

/// The body is checked first: a wrong one must not tell a session of somebody
/// else from an absent one.
pub fn a_wrong_title_tells_nothing_about_a_conversation_test() -> Nil {
  use context, ann, bob <- with_two
  let name = support.fresh("s")
  let id = lists.say(context, ann, None, name, "Private of Ann")
  use person <- list.each([people.local_user, bob])
  use name <- list.each([id, name, support.fresh("s")])
  assert lists.rename(context, person, name, "a\nb")
    == #(422, "{\"error\":\"invalid_title\"}")
}

pub fn fifty_one_conversations_are_two_pages_test() -> Nil {
  use context, ann, _ <- with_two
  let names = list.map(numbers(51), fn(n) { "s-" <> int.to_string(n) })
  list.each(names, lists.say(context, ann, None, _, "Hello"))
  let first = lists.page(context, ann, None)
  assert list.length(first.shown) == 50
  assert first.next != None
  let second = lists.page(context, ann, first.next)
  assert second.next == None
  assert list.append(first.shown, second.shown)
    |> list.map(fn(shown) { shown.name })
    == list.reverse(names)
}

fn cursor(text: String) -> String {
  bit_array.base64_url_encode(<<text:utf8>>, False)
}

pub fn a_cursor_made_by_hand_shows_only_ones_own_test() -> Nil {
  use context, ann, bob <- with_two
  let name = support.fresh("s")
  lists.say(context, bob, None, name, "Private of Bob")
  let id = lists.say(context, ann, None, support.fresh("s"), "Private of Ann")
  let late = Some(cursor("9223372036854775807." <> id))
  assert lists.page(context, bob, late).shown
    == [Shown(name, None, "Private of Bob")]
  let page = lists.page(context, people.local_user, late)
  assert !string.contains(page.body, "Private of")
  use wrong <- list.each([
    "",
    "?",
    "a",
    cursor(""),
    cursor("1"),
    cursor("x." <> id),
    cursor("1."),
    cursor("-1." <> id),
    cursor("9223372036854775808." <> id),
    cursor("1.a\u{0000}"),
    cursor("1." <> id <> ".b"),
    bit_array.base64_url_encode(<<255>>, False),
  ])
  assert lists.listed(context, ann, Some(wrong))
    == #(422, "{\"error\":\"invalid_cursor\"}")
}

pub fn a_change_is_in_the_action_log_without_its_text_test() -> Nil {
  use context, ann, _ <- with_two
  use person <- list.each([ann, people.local_user])
  let name = support.fresh("secret-name")
  let start = log.mark(context.database)
  let id = lists.say(context, person, None, name, "Hello")
  let title = support.fresh("secret title ")
  let assert #(200, _) = lists.rename(context, person, name, title)
  let assert #(204, _) = lists.remove(context, person, name)
  lists.page(context, person, None)
  let actor = audit.Person(person.id)
  let entries = log.after(context.database, start)
  // The list leaves no entry, and both changes were allowed before.
  assert log.who(log.targeting(entries, record.session_target(person.id, id)))
    == [
      #("conversation.access", actor, None, audit.Allowed),
      #("conversation.renamed", actor, None, audit.Done),
      #("conversation.access", actor, None, audit.Allowed),
      #("conversation.removed", actor, None, audit.Done),
    ]
  assert list.length(entries) == 4
  assert !string.contains(string.inspect(entries), "secret")
}

pub fn a_change_that_cannot_be_recorded_is_not_made_test() -> Nil {
  use context, ann, _ <- with_two
  let name = support.fresh("s")
  lists.say(context, ann, None, name, "Hello")
  let silent = openapi_broken.change_fails(context, storage.Unavailable)
  let away = #(503, "{\"error\":\"try_again\"}")
  assert lists.rename(silent, ann, name, "Mine") == away
  assert lists.remove(silent, ann, name) == away
  assert lists.page(context, ann, None).shown == [Shown(name, None, "Hello")]
}

/// `rights` gives the name with the first request, also when its message is
/// refused.
pub fn a_name_without_a_message_is_no_conversation_test() -> Nil {
  use context, ann, _ <- with_two
  let name = support.fresh("s")
  let assert Ok(_) =
    context.conversations.open(ann.id, name, support.fresh("id"))
  assert lists.page(context, ann, None).shown == []
  assert lists.rename(context, ann, name, "Mine") == lists.unknown
  assert lists.remove(context, ann, name) == lists.unknown
}
