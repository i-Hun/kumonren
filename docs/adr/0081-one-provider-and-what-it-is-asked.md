# ADR-0081: One provider, and what it is asked

Status: proposed 2026-12-25, together with its code. The owner asked to support other ways to sign in; this page says how. Builds on [ADR-0022](0022-background-start-check-and-revocation.md).

## Context
Companies sign in with Keycloak, Microsoft Entra ID, Okta, Google, GitLab and others. Some have only Active Directory or a SAML server.

## Decision
- The hub speaks OpenID Connect to **one** provider, and nothing else: no SAML, no LDAP, no passwords of its own. A broker in front, such as Keycloak, speaks those.
- Two settings cover what differs between providers. Nothing in the code knows about one product.
  - `KUMONREN_OIDC_PARAMS` (Helm `hub.signIn.params`): more parameters of the request with which a person leaves for the provider. Those that protect the sign-in are refused. A silent request keeps its own `prompt`.
  - `KUMONREN_OIDC_REQUIRED_CLAIM` (`hub.signIn.requiredClaim`): a claim that the ID token of each person must carry, such as `hd=acme.example`. It is checked at the sign-in and at every later question, so a session ends when it is gone.

## Settings by provider
"Tried" means run against the real server. Scopes are `KUMONREN_OIDC_SCOPES`.

| Provider | Settings beside issuer and client | Tried |
|---|---|---|
| Keycloak | none | 26.8, in CI |
| Microsoft Entra ID, issuer `https://login.microsoftonline.com/<tenant id>/v2.0` | scopes `offline_access` | no |
| Okta | scopes `offline_access`, refresh tokens allowed for the client | no |
| Google, issuer `https://accounts.google.com` | params `access_type=offline prompt=consent`, required claim `hd=<domain>` | no |
| GitLab, issuer `https://<your GitLab>` | none; the application needs the scopes `openid profile` | CE 19.7, by hand |
| Dex | scopes `offline_access` | 2.44, by hand |

Without a refresh token people sign in again every 15 minutes. With Google, work without a browser needs the link on `/app/background`, and each sign-in shows Google's consent page. Without the required claim any Google account may get in, unless the client is internal to the company.

## Active Directory, LDAP and SAML
Put Keycloak in front. Tried by hand with Keycloak 26.8:

- **Active Directory** (Samba as the domain controller), as user federation: set the cache policy of the federation to `NO_CACHE`. With the default cache a person who is disabled or deleted in the directory stayed signed in here.
- **SAML**, as an identity provider of the realm (the SAML server was a second Keycloak realm): `kc_idp_hint=<alias>` in the params skips the page of Keycloak. Keycloak asks a SAML server nothing later. Disabling a person there stopped new sign-ins only: the open session and work without a browser went on. Disable them in Keycloak too.

## When a provider does not say no
GitLab for a blocked person, and Dex for one disabled in its directory, answer the question with an error and not with a refusal. The person gets no page, but the session and running work are not ended: that is what `disable` of the hub does.

## Alternatives
- **SAML and LDAP in the hub.** SAML means checking signed XML ourselves, LDAP means the hub sees passwords. Keycloak does both and is maintained.
- **Several providers at once.** A person is an issuer and a subject, so one person would become two. No company asked.
- **A preset for each product.** It would hide two lines of settings and age with the product.

## Consequences
- A change of the required claim ends the sessions that lack it within 15 minutes.
- Entra ID, Okta and Google are untested: their rows follow their documentation and our code.
