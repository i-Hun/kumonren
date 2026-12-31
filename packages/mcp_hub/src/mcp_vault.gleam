//// Seal website passwords, read keys from a secret store, and rotate the vault secret.

import mcp_hub/rotation
import mcp_hub/site_password
import mcp_hub/store_keys
import mcp_hub/vault

/// Seal and open website passwords bound to a person and origin.
pub const seal_site_password = site_password.seal

pub const open_site_password = site_password.open

pub const site_password_is_current = site_password.is_current

/// Extend the vault to read keys from a secret store and keep references to them.
pub const with_secret_store = store_keys.reading

pub const keep_store_key = store_keys.keep

/// Open keys sealed with the previous secret and reseal them with the current one.
pub const accept_previous_secret = vault.accepting

pub const reseal_keys = rotation.reseal_for_operator
