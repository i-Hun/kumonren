import mcp_hub

fn vault(secret: String) -> mcp_hub.Vault {
  let assert Ok(vault) =
    mcp_hub.vault(secret <> "-0123456789012345678901234567")
  vault
}

pub fn a_site_password_opens_only_for_its_person_and_origin_test() -> Nil {
  let passwords = mcp_hub.site_passwords
  let ours = vault("ours")
  let assert Ok(sealed) =
    passwords.seal(ours, "ann", "https://a.test", "hunter2")
  assert passwords.open(ours, "ann", "https://a.test", sealed) == Ok("hunter2")
  let assert Error(_) = passwords.open(ours, "bob", "https://a.test", sealed)
  let assert Error(_) = passwords.open(ours, "ann", "https://b.test", sealed)
  let assert Error(_) =
    passwords.open(vault("other"), "ann", "https://a.test", sealed)
  Nil
}

pub fn a_password_of_the_previous_secret_is_not_current_test() -> Nil {
  let passwords = mcp_hub.site_passwords
  let old = vault("old")
  let assert Ok(sealed) = passwords.seal(old, "ann", "https://a.test", "pw")
  let assert Ok(both) =
    mcp_hub.rotation.accepting(vault("new"), "old-0123456789012345678901234567")
  assert passwords.open(both, "ann", "https://a.test", sealed) == Ok("pw")
  assert passwords.is_current(old, "ann", "https://a.test", sealed)
  assert !passwords.is_current(both, "ann", "https://a.test", sealed)
}
