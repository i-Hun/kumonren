# Propose a command on your machine

`bash` still runs in the sandbox. Only `machine_command` proposes a foreground command on your computer. You select the machine for one private conversation with your personal agent. By default you decide **at the terminal for every command**. No selection means no tool. Teams, named agents, programs, scheduled work and delegated parts cannot use it.

**This is not a sandbox.** Use a separate low-privilege POSIX account and a trusted checkout. Commands can read that account's files, change them, use the network and start other processes. The command and its result go to the hub and may appear in history and model requests. Don't approve commands that expose secrets.

## Register and select

Use a hub with a trusted HTTPS certificate. On the owner's computer, from the repository root, use a shell with tracing off, Gleam, curl and jq. Replace the example origin. Keep this shell for revocation. Sign in as a person, not with a program key.

```sh
cd apps/cli
umask 077
private=$(mktemp -d) || exit 1
unset KUMONREN_URL KUMONREN_TOKEN
export KUMONREN_CONFIG="$private/login"
hub=https://hub.example
gleam run -- login "$hub" || exit 1
gleam run -- send workshop 'We will work on my machine later.' || exit 1
jq -er 'if .token then "Authorization: Bearer " + .token
        else "Cookie: __Host-kumonren=" + .cookie + "\nx-form-key: " + .form_key end' \
  "$private/login" > "$private/headers" || exit 1
api() {
  path=$1
  shift
  curl -q --proto '=https' --silent --show-error --fail \
    -H @"$private/headers" -H 'Content-Type: application/json' \
    "$hub/api/v1/$path" "$@"
}
api machines -d '{}' > "$private/registration" || exit 1
id=$(jq -er .id "$private/registration") || exit 1
jq -er .credential "$private/registration" > "$private/credential" || exit 1
rm "$private/registration"
api machines | jq .
api sessions/workshop/machine -X PUT -d "{\"id\":\"$id\"}"
```

The list shows only IDs. Registration returns the credential **once**. Transfer only `credential` securely to the machine account, into a private file readable only by that account. A copy lets someone intercept commands and forge results. Never paste it into chat, pass it as an argument or put it in an environment variable. Revoke and register again if lost.

## Run and decide

In a second terminal on that machine, from a trusted checkout, use the same HTTPS origin and the actual path to the one-line credential. No inbound port or regular login is needed.

```sh
cd apps/cli
gleam run -- machine https://hub.example < /path/to/credential
```

In the owner shell, ask for a harmless test:

```sh
gleam run -- send workshop 'Propose pwd on my selected machine with machine_command. Do not use bash.'
```

Read the full command. The terminal shows UTF-8 bytes with `\xHH` escapes for quotes, backslashes, control and non-ASCII bytes. To run it once, type the fresh code shown after the command and press Enter, then type exactly `yes` and press Enter. A bare `yes`, a previous code, silence or a closed terminal grants nothing. The deadline includes time the computer spends asleep.

**Without confirmation, the terminal shows the command and runs it at once.** This happens with **Yolo** or when you set **Commands on your computer** to **Agent decides** under **Autonomy**, unless the company requires confirmation. A hostile page or email the agent reads can lead to a command that deletes files. The hub checks the setting when the machine takes the command and records that it ran without asking. To require confirmation again, set **Commands on your computer** to **Ask me**.

A command runs through `/bin/sh -c` in the client's working directory with `PATH=/usr/bin:/bin`, no inherited login environment and standard input from `/dev/null`. Output is bounded; check the reported exit status and any truncation notice.

## Disconnect or revoke

Stop the polling client with Ctrl-C. In the owner shell, clear the choice to keep the registration, or delete the registration to invalidate the credential and all its selections:

```sh
api sessions/workshop/machine -X PUT -d '{"id":""}'
api "machines/$id" -X DELETE
api machines | jq .
gleam run -- logout
rm -f "$private/headers" "$private/credential"
rmdir "$private"
```

Remove the machine's copy too. If your account is disabled or its content erased, all your registrations and selections end. A restore ends them for everyone. Register and select again before using the machine.

Unclaimed commands expire after 30 seconds. The hub accepts results for up to two minutes after delivery. Neither Stop nor revocation recalls a delivered command. If the command times out or the worker dies, the client disconnects without sending a result. When the delivery expires, the hub reports an unknown outcome. The engine skips later calls in that reply and never redelivers the command. Inspect the machine and any remaining processes before asking again.
