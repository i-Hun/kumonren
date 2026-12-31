# Propose a command on your machine

`bash` still runs in the sandbox. Only `machine_command` proposes a foreground command on your computer. You select the machine for one private conversation with your personal agent. By default you decide **on that machine for every command**. No selection means no tool. Teams, named agents, programs, scheduled work and delegated parts cannot use it.

**This is not a sandbox.** Use a separate low-privilege POSIX account and a trusted checkout. Commands can read that account's files, change them, use the network and start other processes. The command and its result go to the hub and may appear in history and model requests. Don't approve commands that expose secrets.

## Install the connector

The package holds `kumonren-cli` and its own Erlang. It runs on Linux with the same architecture as the computer that built it and the same or a newer glibc, and needs OpenSSL 3. Build it from a trusted checkout with the [pinned tools](../../CONTRIBUTING.md#set-up), then copy the archive to the machine:

```sh
deploy/cli/bundle.sh /tmp/kumonren-cli      # on a computer with the tools
tar -xzf kumonren-cli-linux-x86_64.tar.gz   # on the machine, without root
kumonren-cli/install.sh                     # installs or updates ~/.local/bin/kumonren-cli
```

In the hub, open **Machines**, give the machine a name and register it. Copy the credential into a private file on the machine. Then one command installs and starts the service of this account (it needs systemd):

```sh
kumonren-cli machine install https://hub.example < credential && rm credential
```

The command waits until the hub takes the credential. If that fails, it says why and restores the previous service or switches it off. The service keeps a private copy of the credential in `~/.config/kumonren/machine`, or beside `KUMONREN_CONFIG`. It starts with your session. `loginctl enable-linger` keeps it running while you are signed out. Follow it with `journalctl --user -u kumonren-machine`, which shows every command that ran without a question. `kumonren-cli machine uninstall` removes the service and the credential, and keeps the policy.

[Choose the machine](#register-and-select) for a conversation. The service cannot ask by itself, so keep this open in a terminal of the same account to answer it:

```sh
kumonren-cli machine review
```

An unanswered command is refused after about two minutes.

## Policy of the machine

`~/.config/kumonren/machine/policy` lists the commands that may run without a question. Any other command waits for you. Lines are read again for every command:

```
# Exactly this command.
git status
# This command, alone or with plain arguments: no quotes and no shell characters.
git log *
```

A line `*` allows any command. `machine install` starts with it, so that at first the hub alone decides. Replace it to be stricter than the hub. The policy never removes a question of the hub: a listed command runs without one only if **Autonomy** in the hub also lets it, as [below](#run-and-decide). Without a policy file the hub decides alone. A file that cannot be read asks about everything. The hub's record says that its settings did not ask, also where the policy then did.

The account that runs the commands can change its own policy, and an allowed command may have options that write files or start others. Root can write `/etc/kumonren/machine-policy`, which replaces the policy of the account. **That protects the list, not its enforcement:** the client, the service file and `machine review` still belong to the account. A command that runs could change them, or leave a process that answers for you.

## Register and select

Registering and revoking also work on the page **Machines** of the hub. This does the same from a terminal and chooses the machine.

Use a hub with a trusted HTTPS certificate. On the owner's computer, from the repository root, use a shell with tracing off, Gleam, curl and jq. Keep this shell for revocation. Sign in as a person, not with a program key.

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

The list shows IDs and names. Registration returns the credential **once**. Transfer only `credential` securely to the machine account, into a private file readable only by that account. A copy lets someone intercept commands and forge results. Never paste it into chat, pass it as an argument or put it in an environment variable. Revoke and register again if lost.

## Run and decide

Without the service, run it in the foreground: in a second terminal on that machine, from a trusted checkout, with the same HTTPS origin and the path to the credential. No inbound port or login is needed.

```sh
cd apps/cli
gleam run -- machine https://hub.example < /path/to/credential
```

In the owner shell, ask for a test:

```sh
gleam run -- send workshop 'Propose pwd on my selected machine with machine_command. Do not use bash.'
```

Read the full command. The terminal shows UTF-8 bytes with `\xHH` escapes for quotes, backslashes, control and non-ASCII bytes. To run it once, type the fresh code shown after the command and press Enter, then type exactly `yes` and press Enter. A bare `yes`, a previous code, silence or a closed terminal grants nothing. The deadline includes time the computer spends asleep.

**Without confirmation, the terminal shows the command and runs it at once.** This happens with **Yolo** or when you set **Commands on your computer** to **Agent decides** under **Autonomy**, unless the company or the [policy of the machine](#policy-of-the-machine) requires confirmation. A hostile page or email the agent reads can lead to a command that deletes files. The hub checks the setting when the machine takes the command and records that it ran without asking. To require confirmation again, set **Commands on your computer** to **Ask me**.

A command runs through `/bin/sh -c` in the client's working directory with `PATH=/usr/bin:/bin`, no inherited login environment and standard input from `/dev/null`. Output is bounded; check the reported exit status and any truncation notice.

## Disconnect or revoke

To revoke, open **Machines** in the hub, press **Revoke** and confirm. The hub refuses the credential from then on. The connector stops at its next request, usually within seconds, and stays off.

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

Unclaimed commands expire after 30 seconds. The hub accepts results for up to two minutes after delivery. Neither Stop nor revocation recalls a delivered command. After Stop the hub drops its result, and the connector goes on. If the command times out or the worker dies, the client disconnects without a result. When the delivery expires, the hub reports an unknown outcome. The engine skips later calls in that reply and never redelivers the command. Inspect the machine and any remaining processes before asking again.
