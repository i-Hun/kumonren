# Sign-in in the web

An administrator opens **Sign-in** in the menu (`/app/sign-in`). Company sign-in must already work with [the provider of the environment](operator.md#sign-in): it stays the main one and does not change in the web. Changes hold from the next request on, without a restart, and are in the action log.

## More providers

1. Register a confidential OpenID Connect client at the provider, with the redirect URI that the page shows. All providers share it.
2. Add the provider: a short name, its issuer (HTTPS), client ID and client secret, and the text of its button. The addresses that the issuer names for signing in, tokens and keys need HTTPS too, also for the provider of `KUMONREN_OIDC_ISSUER` when it uses HTTPS.
3. Sign in with it in another browser before you tell people.

The secret is sealed with `KUMONREN_MCP_SECRET`, which has to be set, and is not shown again. [Change that secret](secrets.md#change-the-sealing-secret) in steps, so that it still opens.

- **Who somebody is.** A person is the issuer together with the subject. The same email, name or subject at two providers is two people, and nothing joins them. So the issuer of a provider cannot be changed: add another provider instead.
- **Who may come in.** A new person waits for an administrator unless you let new people in at once. Set a **required claim** for a provider that also serves others, such as `hd=example.com` for Google. The first administrator is named only at the provider of the environment.
- **Turning off or removing** a provider signs its people out, and their program keys stop. They stay on the page People with what is theirs, and come back when a provider with the same issuer is on.
- You cannot turn off the provider with which you are signed in.

Work without an open browser needs a refresh token: most providers want the scope `offline_access`, Google the parameters `access_type=offline prompt=consent`.

In a terminal, `kumonren login` opens a page that asks which provider to use.

## The directory

The company directory sends people and groups over SCIM 2.0 to `https://HOST/scim/v2`. It knows people of the provider in the environment only.

- **Keys.** Save the claim first: until then the hub takes `externalId` for the subject, and if it is another ID, each person of the directory appears a second time on the page People. Then make a key and enter it in the directory. It is shown once. To change it, make a second key, enter that one, then remove the first. Keys from `KUMONREN_SCIM_TOKEN` and `KUMONREN_SCIM_TOKEN_OTHER` keep working and do not change here.
- **Settings.** The claim, the roles from groups and the [groups that may work here](directory-groups.md) can be set here. What you save stands in place of all three settings of the environment until you choose **Use the operator's settings**. It is applied at once to everybody in the directory; with thousands of people that takes some seconds, and the hub finishes it by itself after a stop.
- **Claim.** It holds what the directory sends as `externalId`. Choose an ID that people cannot change: `sub`, or with Microsoft Entra ID `oid`, with `externalId` mapped to `objectId`. Whoever can write the value themselves takes the place and the roles of the person whom the directory knows by it, so a user name is no good choice.
- **The claim `email`** counts only when the ID token also says `email_verified: true`. Entra ID usually does not say it. Without it people sign in as usual, but the directory does not find a new one: they get no roles from groups, and wait if only some groups may work here. Whom the directory has already found stays found. Use another claim there.
- A change that would make you wait yourself is refused.

## If nobody can sign in

The [emergency account](emergency.md) needs neither these providers nor the directory. Turn it on, sign in with it, and correct the settings on the same page.
