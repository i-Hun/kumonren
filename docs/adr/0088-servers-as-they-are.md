# ADR-0088: A server is taken as it is

Status: proposed 2026-12-25, together with its code. Needed by [#291](https://github.com/i-Hun/kumonren/issues/291): the MCP server of GitHub as GitLab's in #247. Builds on [ADR-0060](0060-calls-from-a-file.md) and [ADR-0063](0063-keys-of-persons.md).

## Context
GitHub and its MCP server differ from GitLab in four ways. Its provider gives no client without a secret. It reports a refusal with status 200. Its server wants the owner and the repository of a call repeated in headers in the revision 2026-07-28. And it returns a file inside its answer, not as a text.

## Decision
Nothing knows about one product.

- A client may have a secret: `server key PERSON SCOPE NAME client_secret FILE`. It is kept like a shared key, bound to the token endpoint of the text, and goes only there. With it a sign-in and a renewal are those of ADR-0063.
- An answer of a token endpoint with an error and no token is a refusal, whatever its status.
- `server read` proposes the revision 2025-11-25 for a server that wants an argument in a header.
- A text file inside an answer is a text of the answer.

## What the operator writes for GitHub
- An OAuth app or a GitHub App with the callback `https://HUB/connections/callback/NAME`, and its secret as above.
- In the text: `authorization_endpoint` `https://HOST/login/oauth/authorize`, `token_endpoint` `https://HOST/login/oauth/access_token`, and `scope` `repo` for an OAuth app.
- github.com: `url` `https://api.githubcopilot.com/mcp/`. An own server: run [github-mcp-server](https://github.com/github/github-mcp-server) with `http --gh-host https://HOST`.
- Take out the tools that merge. A tool that is not in the text does not exist. Protected branches are refused by GitHub, and the server pushes without force.

Tried: the server 2.4.2 with a stand-in for the interface of GitHub, in Compose. Not tried: github.com and its sign-in.

## Alternatives
- **Repeat the arguments in headers.** The newer revision asks for it. It needs the schema at each call and headers through the gateway, for one server so far.
- **The secret in the text of the server.** The text is read by people and kept in every version.

## Consequences
- A server that speaks only the newer revision and wants such headers cannot be connected.
- Whoever may publish a server may also keep the secret of its client.
