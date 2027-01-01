//// This module contains the code to run the sql queries defined in
//// `./src/people/sign_in_providers/sql`.
//// > 🐿️ This module was generated automatically using v4.7.0 of
//// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
////

import gleam/dynamic/decode
import pog

/// A row you get from running the `add_provider` query
/// defined in `./src/people/sign_in_providers/sql/add_provider.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type AddProviderRow {
  AddProviderRow(revision: Int)
}

/// No row when the name or the issuer is taken.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn add_provider(
  db: pog.Connection,
  arg_1: String,
  arg_2: String,
  arg_3: String,
  arg_4: String,
  arg_5: BitArray,
  arg_6: String,
  arg_7: String,
  arg_8: String,
  arg_9: Bool,
  arg_10: Bool,
) -> Result(pog.Returned(AddProviderRow), pog.QueryError) {
  let decoder = {
    use revision <- decode.field(0, decode.int)
    decode.success(AddProviderRow(revision:))
  }

  "-- No row when the name or the issuer is taken.
insert into people.sign_in_provider (
  name, label, issuer, client_id, sealed_secret, scopes, params, required_claim,
  admits_everybody, enabled
)
values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
on conflict do nothing
returning revision;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.parameter(pog.text(arg_2))
  |> pog.parameter(pog.text(arg_3))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.bytea(arg_5))
  |> pog.parameter(pog.text(arg_6))
  |> pog.parameter(pog.text(arg_7))
  |> pog.parameter(pog.text(arg_8))
  |> pog.parameter(pog.bool(arg_9))
  |> pog.parameter(pog.bool(arg_10))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `change_provider` query
/// defined in `./src/people/sign_in_providers/sql/change_provider.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ChangeProviderRow {
  ChangeProviderRow(revision: Int)
}

/// No row when somebody else changed or removed the provider, or when the issuer
/// is another one: its people would become others.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn change_provider(
  db: pog.Connection,
  name: String,
  issuer: String,
  revision: Int,
  arg_4: String,
  arg_5: String,
  arg_6: BitArray,
  arg_7: String,
  arg_8: String,
  arg_9: String,
  arg_10: Bool,
  arg_11: Bool,
) -> Result(pog.Returned(ChangeProviderRow), pog.QueryError) {
  let decoder = {
    use revision <- decode.field(0, decode.int)
    decode.success(ChangeProviderRow(revision:))
  }

  "-- No row when somebody else changed or removed the provider, or when the issuer
-- is another one: its people would become others.
update people.sign_in_provider set
  label = $4, client_id = $5, sealed_secret = $6, scopes = $7, params = $8,
  required_claim = $9, admits_everybody = $10, enabled = $11,
  revision = nextval('people.provider_revision'), changed_at = clock_timestamp()
where name = $1 and issuer = $2 and revision = $3
returning revision;
"
  |> pog.query
  |> pog.parameter(pog.text(name))
  |> pog.parameter(pog.text(issuer))
  |> pog.parameter(pog.int(revision))
  |> pog.parameter(pog.text(arg_4))
  |> pog.parameter(pog.text(arg_5))
  |> pog.parameter(pog.bytea(arg_6))
  |> pog.parameter(pog.text(arg_7))
  |> pog.parameter(pog.text(arg_8))
  |> pog.parameter(pog.text(arg_9))
  |> pog.parameter(pog.bool(arg_10))
  |> pog.parameter(pog.bool(arg_11))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `end_sessions_at` query
/// defined in `./src/people/sign_in_providers/sql/end_sessions_at.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn end_sessions_at(
  db: pog.Connection,
  arg_1: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "delete from people.browser_session s
using people.person p
where p.id = s.person_id and p.issuer = $1;
"
  |> pog.query
  |> pog.parameter(pog.text(arg_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// That somebody withdrew theirs stays.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn forget_grants_at(
  db: pog.Connection,
  p_issuer: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "-- That somebody withdrew theirs stays.
delete from people.background_grant g
using people.person p
where p.id = g.person_id and p.issuer = $1 and g.sealed is not null;
"
  |> pog.query
  |> pog.parameter(pog.text(p_issuer))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `hold_provider` query
/// defined in `./src/people/sign_in_providers/sql/hold_provider.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type HoldProviderRow {
  HoldProviderRow(name: String)
}

/// Nobody turns the provider off until the transaction ends.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn hold_provider(
  db: pog.Connection,
  issuer: String,
) -> Result(pog.Returned(HoldProviderRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    decode.success(HoldProviderRow(name:))
  }

  "-- Nobody turns the provider off until the transaction ends.
select name from people.sign_in_provider
where issuer = $1 and enabled
for share;
"
  |> pog.query
  |> pog.parameter(pog.text(issuer))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `list_providers` query
/// defined in `./src/people/sign_in_providers/sql/list_providers.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ListProvidersRow {
  ListProvidersRow(
    name: String,
    label: String,
    issuer: String,
    client_id: String,
    sealed_secret: BitArray,
    scopes: String,
    params: String,
    required_claim: String,
    admits_everybody: Bool,
    enabled: Bool,
    revision: Int,
  )
}

/// Runs the `list_providers` query
/// defined in `./src/people/sign_in_providers/sql/list_providers.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn list_providers(
  db: pog.Connection,
) -> Result(pog.Returned(ListProvidersRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    use label <- decode.field(1, decode.string)
    use issuer <- decode.field(2, decode.string)
    use client_id <- decode.field(3, decode.string)
    use sealed_secret <- decode.field(4, decode.bit_array)
    use scopes <- decode.field(5, decode.string)
    use params <- decode.field(6, decode.string)
    use required_claim <- decode.field(7, decode.string)
    use admits_everybody <- decode.field(8, decode.bool)
    use enabled <- decode.field(9, decode.bool)
    use revision <- decode.field(10, decode.int)
    decode.success(ListProvidersRow(
      name:,
      label:,
      issuer:,
      client_id:,
      sealed_secret:,
      scopes:,
      params:,
      required_claim:,
      admits_everybody:,
      enabled:,
      revision:,
    ))
  }

  "select name, label, issuer, client_id, sealed_secret, scopes, params,
  required_claim, admits_everybody, enabled, revision
from people.sign_in_provider order by name;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `lock_people` query
/// defined in `./src/people/sign_in_providers/sql/lock_people.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type LockPeopleRow {
  LockPeopleRow(id: String)
}

/// The person comes first, as everywhere: two orders of locks could meet.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn lock_people(
  db: pog.Connection,
  issuer: String,
) -> Result(pog.Returned(LockPeopleRow), pog.QueryError) {
  let decoder = {
    use id <- decode.field(0, decode.string)
    decode.success(LockPeopleRow(id:))
  }

  "-- The person comes first, as everywhere: two orders of locks could meet.
select id from people.person where issuer = $1 order by id for update;
"
  |> pog.query
  |> pog.parameter(pog.text(issuer))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `remove_provider` query
/// defined in `./src/people/sign_in_providers/sql/remove_provider.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type RemoveProviderRow {
  RemoveProviderRow(name: String)
}

/// Runs the `remove_provider` query
/// defined in `./src/people/sign_in_providers/sql/remove_provider.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn remove_provider(
  db: pog.Connection,
  name: String,
) -> Result(pog.Returned(RemoveProviderRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    decode.success(RemoveProviderRow(name:))
  }

  "delete from people.sign_in_provider where name = $1 returning name;
"
  |> pog.query
  |> pog.parameter(pog.text(name))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `replace_secret` query
/// defined in `./src/people/sign_in_providers/sql/replace_secret.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type ReplaceSecretRow {
  ReplaceSecretRow(name: String)
}

/// The same secret, sealed again. The settings stay as they are.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn replace_secret(
  db: pog.Connection,
  name: String,
  sealed_secret: BitArray,
  sealed_secret_1: BitArray,
) -> Result(pog.Returned(ReplaceSecretRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    decode.success(ReplaceSecretRow(name:))
  }

  "-- The same secret, sealed again. The settings stay as they are.
update people.sign_in_provider set sealed_secret = $3
where name = $1 and sealed_secret = $2
returning name;
"
  |> pog.query
  |> pog.parameter(pog.text(name))
  |> pog.parameter(pog.bytea(sealed_secret))
  |> pog.parameter(pog.bytea(sealed_secret_1))
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// A row you get from running the `switch_all_off` query
/// defined in `./src/people/sign_in_providers/sql/switch_all_off.sql`.
///
/// > 🐿️ This type definition was generated automatically using v4.7.0 of the
/// > [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub type SwitchAllOffRow {
  SwitchAllOffRow(name: String)
}

/// One that was turned off or removed after the backup must not let anybody in.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn switch_all_off(
  db: pog.Connection,
) -> Result(pog.Returned(SwitchAllOffRow), pog.QueryError) {
  let decoder = {
    use name <- decode.field(0, decode.string)
    decode.success(SwitchAllOffRow(name:))
  }

  "-- One that was turned off or removed after the backup must not let anybody in.
update people.sign_in_provider set
  enabled = false, revision = nextval('people.provider_revision'),
  changed_at = clock_timestamp()
where enabled
returning name;
"
  |> pog.query
  |> pog.returning(decoder)
  |> pog.execute(db)
}

/// Runs the `withdraw_words_at` query
/// defined in `./src/people/sign_in_providers/sql/withdraw_words_at.sql`.
///
/// > 🐿️ This function was generated automatically using v4.7.0 of
/// > the [squirrel package](https://github.com/giacomocavalieri/squirrel).
///
pub fn withdraw_words_at(
  db: pog.Connection,
  issuer: String,
) -> Result(pog.Returned(Nil), pog.QueryError) {
  let decoder = decode.map(decode.dynamic, fn(_) { Nil })

  "update people.person set confirmed_at = null
where issuer = $1 and confirmed_at is not null;
"
  |> pog.query
  |> pog.parameter(pog.text(issuer))
  |> pog.returning(decoder)
  |> pog.execute(db)
}
