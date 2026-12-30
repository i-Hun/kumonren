import mcp_hub
import mcp_vault

fn vault(secret: String) -> mcp_hub.Vault {
  let assert Ok(vault) =
    mcp_hub.vault(secret <> "-0123456789012345678901234567")
  vault
}

pub fn a_site_password_opens_only_for_its_person_and_origin_test() -> Nil {
  let ours = vault("ours")
  let assert Ok(sealed) =
    mcp_vault.seal_site_password(ours, "ann", "https://a.test", "hunter2")
  assert mcp_vault.open_site_password(ours, "ann", "https://a.test", sealed)
    == Ok("hunter2")
  let assert Error(_) =
    mcp_vault.open_site_password(ours, "bob", "https://a.test", sealed)
  let assert Error(_) =
    mcp_vault.open_site_password(ours, "ann", "https://b.test", sealed)
  let assert Error(_) =
    mcp_vault.open_site_password(
      vault("other"),
      "ann",
      "https://a.test",
      sealed,
    )
  Nil
}

pub fn a_password_of_the_previous_secret_is_not_current_test() -> Nil {
  let old = vault("old")
  let assert Ok(sealed) =
    mcp_vault.seal_site_password(old, "ann", "https://a.test", "pw")
  let assert Ok(both) =
    mcp_vault.accept_previous_secret(
      vault("new"),
      "old-0123456789012345678901234567",
    )
  assert mcp_vault.open_site_password(both, "ann", "https://a.test", sealed)
    == Ok("pw")
  assert mcp_vault.site_password_is_current(
    old,
    "ann",
    "https://a.test",
    sealed,
  )
  assert !mcp_vault.site_password_is_current(
    both,
    "ann",
    "https://a.test",
    sealed,
  )
}
