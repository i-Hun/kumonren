import gleam/list
import gleam/option.{None, Some}
import mattermost
import mattermost/database
import mattermost_rooms as rooms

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
