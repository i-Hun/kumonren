//// A store for handler tests: it has the users and groups given to it, and
//// tells what was written.

import directory/domain.{type Group, type User}
import directory/ports
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{type Option, None, Some}

pub type Wrote {
  WroteUser(User, String)
  WroteGroup(Group)
}

pub fn store(
  users: List(User),
  groups: List(Group),
  found: Option(ports.Found),
  wrote: Subject(Wrote),
) -> ports.Store {
  let unused = Error(ports.StoreDefect("the store must not be called"))
  let asked = fn(asked, value) { asked == "" || asked == value }
  ports.Store(
    lock: fn() { Ok(Nil) },
    users: fn(search) {
      Ok(
        list.filter(users, fn(user) {
          asked(search.id, user.id) && asked(search.name, user.user_name)
        }),
      )
    },
    by_lookup: fn(_) { Ok(found) },
    save_user: fn(user, lookup) {
      process.send(wrote, WroteUser(user, lookup))
      Ok(Nil)
    },
    remove_user: fn(_) { unused },
    set_shut: fn(_, _) { unused },
    learn_subject: fn(_, _) { Ok(None) },
    groups: fn(search) {
      Ok(
        list.filter(groups, fn(group) {
          asked(search.id, group.id) && asked(search.name, group.name)
        }),
      )
    },
    save_group: fn(group) {
      process.send(wrote, WroteGroup(group))
      Ok(Nil)
    },
    remove_group: fn(_) { unused },
    group_names: fn(_) { Ok([]) },
  )
}

pub fn ann() -> User {
  domain.User(
    id: "u1",
    user_name: "ann",
    external_id: Some("x-ann"),
    subject: Some("x-ann"),
    name: "Ann",
    active: False,
    shut: True,
  )
}
