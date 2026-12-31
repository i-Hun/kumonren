# Emergency account

For when company sign-in does not work: the provider is away, its settings are wrong, or the only administrator is gone. Nobody else can sign in meanwhile, but you can manage people, limits and servers.

## Prepare

- Know who has a shell of the hub ([commands](operator.md#commands-and-settings)) and where `KUMONREN_TOKEN` is: in `deploy/compose/.env` or in the Secret `kumonren`. Keep a copy outside the systems that need company sign-in.
- Try it once, and look at the action log afterwards.

## Use

1. Turn it on:

   ```sh
   hub emergency on
   ```

2. Open `https://HOST/app/?signin=emergency` and enter `KUMONREN_TOKEN`. You are the local user, an administrator beside the others.
3. Turn it off:

   ```sh
   hub emergency off
   ```

   It also ends when an administrator signs in with the company, the one named in the settings too. Its sessions end at once and for good. `on` and `off` need the company sign-in set, working or not.

   First the role is taken away. If that fails, the account stays on and the command says why; an administrator's company sign-in then fails too, so try it again. Then the rows of the old sessions are deleted. If only that fails, the account is off, the command says so, and the rows that stay open nothing.
4. If others saw the token, [change it](operator.md#commands-and-settings) and restart the hub.

Only `emergency on` opens the account. Roles that the local user holds from before the company sign-in, in the company or in teams, go when the hub starts, and before the token or a key of theirs is accepted.

The hub has to run and reach its database. If it does not start, correct the setting that its log names.

If the only administrator is gone, no emergency account is needed: `hub administrator PERSON_ID` names the next one once `hub disable` has shut out the last.

## Operators and auditors

An administrator names either on `/app/people`, or a group of the company directory does (`company:operator`, `company:auditor` in `KUMONREN_SCIM_GROUPS`). A person has one of the two. A role in the company that an administrator gave stays whatever the groups say: take it away first.

An **auditor** reads how the company is managed and changes nothing. An **operator** reads the same and also manages tool servers (a new one is read from its address by an administrator), the wiki switches of the installation and the [quarantine](quarantine.md) of agents. People, roles, teams, rules, limits, outbound hosts and erasure stay with administrators. For both, conversations, memory and boards stay closed, as for an administrator.

An older hub does not know these roles and refuses every request of a person who has one, so take them away before you go back to an older version. Taking them away does not make the earlier records readable: the older hub still cannot list role changes that name `auditor` or `operator`.

## Check

`hub audit` shows `role.changed` by `installation` for `local` when it was turned on and off, and `sign_in` by `person/local` for each sign-in.
