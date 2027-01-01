# Let in only some directory groups

`KUMONREN_SCIM_ALLOWED_GROUPS` names groups of the company directory, with `;` between. Only their members may work here, administrators included. An administrator can set the same list [in the web](sign-in-settings.md#the-directory); there it holds at once for everybody in the directory.

The list is about people of the provider in the environment. New people of [another provider](sign-in-settings.md) wait for an administrator while there is a list.

Everybody else waits, also a person whom the directory does not hold. Nothing of theirs is removed: joining a named group brings back their keys, machines and roles given by hand. Roles from directory groups keep following the groups. Letting one of them in by hand lasts only until the next check. A schedule that fires meanwhile is paused until somebody resumes it; a one-time wake-up and a loop of a conversation end.

The list is applied when the directory changes a person or a group, and whenever the sign-in provider vouches for somebody again. After you set it on a running hub, a signed-in person is checked within 15 minutes, and the program keys of somebody who does not come back stop within 10 hours.

A mistyped name keeps everybody out. The [emergency account](emergency.md) still works.

Without the list, those who wait come in as `KUMONREN_ADMISSION` says.
