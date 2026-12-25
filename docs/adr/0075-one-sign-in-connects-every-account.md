# ADR-0075: One sign-in connects every account

Status: accepted by the owner 2026-12-25.

## Context
With [ADR-0063](0063-keys-of-persons.md) a person presses "Connect" once for each MCP server. In a company they sign in at one provider, such as Keycloak, and GitLab and the rest trust it. One sign-in has to be enough, and a person still decides about each server.

## Decision
- After the sign-in the hub leads the browser to the provider of each server that wants a key of this person, one after another. It is the flow of ADR-0063 with nobody pressing anything. A provider that trusts the company knows the browser already and sends it back at once.
- This is the default. `"connect_at_sign_in": false` in the `key` of a server leaves it to the button.
- Each server keeps its buttons. What a person disconnected stays so at later sign-ins until they connect it themselves.
- A key that still holds needs no browser: the hub renews it during the sign-in. When its provider refuses, as after the end of the last session there, the browser goes once more.
- Each step is a page that leads on by itself, because browsers stop after some twenty redirects in a row. It has a link to go on without the server. A refusal leads to the next one, and the session begins before the first step, so no provider keeps a person out. One that did not send the browser back has no turn at the next sign-in.
- Only a sign-in to the hub starts it.
- Nothing knows about one product. A server whose own provider is the company's names it in its text, and gets a token of the company for this person and this client.

## What a provider needs
- **GitLab:** `omniauth_auto_sign_in_with_provider` with the company's provider, and the application marked as trusted. Without the mark GitLab asks each person. Tried with GitLab CE 19.7 and Keycloak 26.8: one password, and `get_user` answers with the name of the person.
- **A server that takes tokens of Keycloak:** a public client with S256 and the address of ADR-0063, and a mapper that puts the server into the audience. With `offline_access` in `scope` the key outlives the browser session.
- **Airflow** 2 and 3 take no token of Keycloak by themselves. [`company_token.py`](../../deploy/airflow/company_token.py) goes into Airflow's plugins folder and makes it such a server. The MCP server in front of it only has to pass the `Authorization` of a call on. Tried with Airflow 2.7.3, 2.11.2, 3.0.6 and 3.4.1: a person with the role `Viewer` cannot start a run through their agent.
- **An authority of the company's own:** the hub and the MCP gateway both need its certificate.
- **A provider that does not know the company** shows its own page, at each sign-in until the person allows it or leaves the server out. `"connect_at_sign_in": false` spares them that.

## Alternatives
- **Token exchange at the company's provider** (RFC 8693): no browser needed, but only servers that take its tokens gain from it. GitLab does not.
- **Enterprise-managed authorization of MCP** (a signed assertion that the provider of the server exchanges): made for this. Keycloak 26.8 does not issue one, and GitLab 19.7 does not take one. It can replace the browser for a server that does.
- **Hidden frames:** sign-in pages refuse to be framed, and browsers keep cookies of other sites out.

## Consequences
- The key is that of whoever is signed in at the provider in this browser. Somebody who has the page of a GitLab administrator open gives the agent the key of that administrator, and nobody asks. So administrators keep such a session in another browser. GitLab tells us no name to compare: its key for MCP opens nothing else.
- The first sign-in takes a moment longer with each server, a later one only when a key has ended.
- A server published later is connected at the next sign-in, or with the button.
