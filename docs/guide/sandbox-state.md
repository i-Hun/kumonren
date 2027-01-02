# How your sandbox runs or ended

Open one of your own conversations and choose **Sandbox**. An administrator finds the same button beside each admitted person on the people page. It shows the state of the sandbox and what Docker or Kubernetes says about it: the phase, a reason such as `OOMKilled`, the exit code and, on Kubernetes, how often its container restarted.

No output, command, file or message of a program is shown. A reason that Kumonren does not know is shown as `Other`.

**Last known end** is what a sandbox that had ended was like when Kumonren removed it, for example to start a broken one again. The launcher keeps it in memory: it is gone after the launcher restarts, and a container or pod that somebody else removed leaves nothing. So an empty field does not mean that all went well.

A command that used too much memory may be stopped on its own while the sandbox keeps running. Nothing shows here then.

When the launcher dies during a command, nobody knows whether that still runs, and new messages for this sandbox wait. About 15 minutes after the command began Kumonren stops the sandbox and goes on: the files stay, programs that ran there end. The audit log has it as `sandbox.stop`.

A sandbox on a host over SSH records no details. The sandboxes that a team agent makes for one turn are not shown. Nor is the one that your own turn gets when it runs beside another turn of yours: only one of them at a time works in the sandbox shown here.

Programs use `GET /api/v1/sandbox` with a person's sign-in, and `GET /api/v1/people/{id}/sandbox` with an administrator's. Each reading, your own too, is in the audit log as `sandbox.diagnostics`, a refused one as well, without what was read.
