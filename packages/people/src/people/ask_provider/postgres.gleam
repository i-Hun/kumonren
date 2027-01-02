//// The provider check uses the same PostgreSQL operations as the session and
//// grant stores, with the caller's original transaction scope.

import people/database
import people/grant_store
import people/session_store

pub type Scope =
  database.Scope

pub const read_person = session_store.read_person

pub const read_grant = grant_store.read

pub const take_turn = grant_store.take_turn

pub const release = grant_store.release

pub const renew = grant_store.renew

pub const keep_token = grant_store.keep_token

pub const refuse = grant_store.refuse

pub const silent = grant_store.silent
