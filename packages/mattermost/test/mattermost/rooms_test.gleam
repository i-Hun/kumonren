import gleam/dict
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import mattermost
import mattermost/database
import mattermost/push
import mattermost/rooms/http
import mattermost_rooms as rooms
import mattermost_threads

pub fn a_mention_is_the_exact_username_test() -> Nil {
  let says = rooms.mentions(_, "kumonren")
  assert says("@kumonren make a card")
  assert says("please, @Kumonren: summarise")
  assert says("thanks @kumonren.")
  assert !says("@kumonrenbot hi")
  assert !says("@kumonren.dev hi")
  assert !says("@kumonren-2 hi")
  assert !says("mail@kumonren.io")
  assert !says("kumonren, hi")
  assert rooms.without_mention("@kumonren  stop ", "kumonren") == "stop"
  assert rooms.without_mention("a @Kumonren b @kumonrenbot", "kumonren")
    == "a  b @kumonrenbot"
}

pub fn a_room_is_read_only_while_sharing_is_on_and_it_is_allowed_test() -> Nil {
  use _, db <- database.with_store
  let id = database.fresh()
  let here = rooms.Listed(id:, name: "dev", private: False)
  assert rooms.see(db, mattermost.on_mattermost, [here]) == Ok(Nil)
  assert rooms.set_sharing(db, False) == Ok(Nil)
  assert rooms.allow(db, id, None) == Ok(True)
  assert rooms.open(db, id) == Ok(None)
  assert rooms.set_sharing(db, True) == Ok(Nil)
  let assert Ok(Some(open)) = rooms.open(db, id)
  assert open.team == None && open.since_ms > 0
  assert rooms.allow(db, id, Some("t")) == Ok(True)
  assert rooms.open(db, id)
    == Ok(Some(rooms.Open(open.since_ms, Some("t"), False, False)))
  assert rooms.disallow(db, id) == Ok(True)
  assert rooms.open(db, id) == Ok(None)
  assert rooms.allow(db, database.fresh(), None) == Ok(False)
}

pub fn a_room_that_the_bot_left_loses_its_yes_test() -> Nil {
  use _, db <- database.with_store
  let id = database.fresh()
  let here = rooms.Listed(id:, name: "dev", private: True)
  assert rooms.see(db, mattermost.on_mattermost, [here]) == Ok(Nil)
  assert rooms.allow(db, id, None) == Ok(True)
  assert rooms.see(db, mattermost.on_mattermost, []) == Ok(Nil)
  let assert Ok(listed) = rooms.list(db)
  assert !list.any(listed, fn(room) { room.id == id })
  assert rooms.see(db, mattermost.on_mattermost, [here]) == Ok(Nil)
  let assert Ok(listed) = rooms.list(db)
  let assert Ok(room) = list.find(listed, fn(room) { room.id == id })
  assert !room.allowed
}

pub fn one_thread_and_sender_have_one_conversation_test() -> Nil {
  use _, db <- database.with_store
  let #(room, root, first) = #(
    database.fresh(),
    database.fresh(),
    database.fresh(),
  )
  let person = database.fresh()
  let other = database.fresh()
  assert rooms.thread(db, room, root, person, first) == Ok(first)
  assert rooms.thread(db, room, root, person, database.fresh()) == Ok(first)
  assert rooms.thread(db, room, root, other, other) == Ok(other)
  assert rooms.find_thread(db, room, root, person) == Ok(Some(first))
  let assert Ok(Some(mark)) = rooms.mark_of(db, first)
  assert mark.room == room && mark.root == root && mark.person == person
  assert !mark.linked
  assert rooms.mark_of(db, database.fresh()) == Ok(None)
}

pub fn a_room_that_is_gone_forgets_its_settings_test() -> Nil {
  use _, db <- database.with_store
  let id = database.fresh()
  let here = rooms.Listed(id:, name: "dev", private: True)
  assert rooms.set_sharing(db, True) == Ok(Nil)
  use leave <- list.each([
    fn() { rooms.see(db, mattermost.on_mattermost, []) },
    fn() { push.leave_group(db, id) },
  ])
  assert rooms.see(db, mattermost.on_mattermost, [here]) == Ok(Nil)
  assert rooms.allow(db, id, None) == Ok(True)
  assert rooms.set_files(db, id, True) == Ok(True)
  assert rooms.set_approval(db, id, True) == Ok(True)
  assert leave() == Ok(Nil)
  assert rooms.see(db, mattermost.on_mattermost, [here]) == Ok(Nil)
  assert rooms.allow(db, id, None) == Ok(True)
  let assert Ok(Some(open)) = rooms.open(db, id)
  assert !open.files
  assert !open.approval
}

pub fn a_post_says_whether_it_has_files_test() -> Nil {
  let one = fn(id, more) {
    "\""
    <> id
    <> "\":{\"id\":\""
    <> id
    <> "\",\"user_id\":\"u\","
    <> "\"message\":\"m\",\"type\":\"\",\"create_at\":1,\"delete_at\":0"
    <> more
    <> "}"
  }
  let body =
    "{\"order\":[\"a\",\"b\",\"c\"],\"posts\":{"
    <> one("a", "")
    <> ","
    <> one("b", ",\"file_ids\":null")
    <> ","
    <> one("c", ",\"file_ids\":[\"f\"]")
    <> "}}"
  let build = fn(_, _, _, _, _, _, _, _, has_files) { has_files }
  assert json.parse(body, http.posts(build)) == Ok([False, False, True])
}

pub fn only_a_shared_conversation_has_a_channel_test() -> Nil {
  use _, connection <- database.with_store
  let room = database.fresh()
  let session = database.fresh()
  let assert Ok(Nil) =
    rooms.see(connection, mattermost.on_mattermost, [
      rooms.Listed(room, "offers", False),
    ])
  let assert Ok(_) = rooms.thread(connection, room, "root", "ann", session)
  assert mattermost_threads.channels(connection, [session, database.fresh()])
    == Ok(dict.from_list([#(session, "offers")]))
}
