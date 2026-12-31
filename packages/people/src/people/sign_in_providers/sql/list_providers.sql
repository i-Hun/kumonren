select name, label, issuer, client_id, sealed_secret, scopes, params,
  required_claim, admits_everybody, enabled, revision
from people.sign_in_provider order by name;
