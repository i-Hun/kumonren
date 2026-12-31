# Use your ChatGPT plan

The agent on your computer can ask models through your own ChatGPT plan instead of an API key.

## Who may

You may, if you run Kumonren with Docker Compose on your own computer, are its one local user, and only you give it work. Your plan has to be one with which OpenAI offers "Sign in with ChatGPT"; the [terms](https://openai.com/policies/sign-in-with-chatgpt-terms/) apply.

## Steps

1. [Install on one computer](install.md) and sign the terminal in with `gleam run -- login http://127.0.0.1:4000`, run in `apps/cli`.
2. In `apps/cli`, run `gleam run -- chatgpt DIR`, where `DIR` is the full path of a directory for the tokens.
3. Type `yes`, open the printed address in a browser on this computer and sign in.
4. Keep the command running, because it renews the token.
5. In `deploy/compose`, add the `chatgpt` entry that [model-list.example.yaml](../../deploy/compose/models/model-list.example.yaml) has commented out to `model-list.yaml`, and make `provider-keys.env`, which may be empty, readable by you only (`chmod 600`).
6. Set these lines in `deploy/compose/.env`, with what `id -u` and `id -g` print for `uid:gid`:

```sh
COMPOSE_FILE=compose.yaml:models.yaml:models/chatgpt.yaml
KUMONREN_CHATGPT_DIR=DIR
KUMONREN_CHATGPT_USER=uid:gid
KUMONREN_MODEL=chatgpt
KUMONREN_INPUT_PRICE=1
KUMONREN_OUTPUT_PRICE=1
```

7. Set the context and output limits as for any [model](operator.md#models), give `KUMONREN_PRICE_VERSION` a new name, and run `./up.sh`.

The prices are 1 because the hub needs a positive price and the plan is not billed by token. The output limit is not enforced by OpenAI on this route.

## Disconnect

Run `gleam run -- chatgpt logout DIR` in `apps/cli`, or disconnect Kumonren in the settings of ChatGPT. Then take the lines out of `.env`.

## What does not work

- Other people may not use your plan.
- The hub does not start with a plan model and company sign-in or a chat bot.
- Do not use a plan with an event trigger that other people feed, such as a GitHub trigger on pull requests of strangers: the terms of OpenAI forbid another person's activity to use your plan, and the hub does not check this.
- Kubernetes is not supported.
- A browser on another computer cannot finish the sign-in.
- This has been checked against stand-ins only, not with a real ChatGPT account.
