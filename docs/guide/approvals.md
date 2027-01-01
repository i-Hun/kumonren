# What a tool approval permits

A card answers one question for one turn and call ID. It is not a grant to an agent, a server or a conversation. The hub authenticates the answer, checks the stored approvers and action digest, and takes the first valid decision before the deadline. The deadline is `KUMONREN_APPROVAL_SECONDS`, an hour by default. Nobody sits in the conversation of a card, so its question waits at least a day, and its person is told in their linked chat. A named approver does not lend the agent their account. The caller is still the person of the conversation.

[Autonomy](operator.md#autonomy) and named approvers decide when to ask. A call that needs no card still needs a live turn, permission and budget. A change to a less restrictive policy does not erase an existing question.

A rule can also name an automatic approver. One model call reads the exact arguments and may say yes; anything else waits for the named people. The action log keeps its verdict and, for a yes, the approval by `automatic:review`.

Before a change, an administrator can preview what it would decide, on the Approvals page or with `POST /api/v1/policy-preview`. Nothing is saved.

## Where a call can leave the hub

- **`send`** posts one text to the operator's `KUMONREN_SEND_URL`, not through MCP. The hub checks the turn token, tool grant, claim, current rights and budget. For a held call it checks the receiver and exact arguments, locks the claim and consumes the approval with the send record. Only after commit may it POST. A change of path counts as a change of receiver.
- **`call_tool`** names `server/tool`. The hub restricts the catalog to the person's scopes and the agent's tools and checks the key. The gateway asks the hub again before forwarding. The hub checks the caller, current catalog, gateway route and key. The route (URL and shared or personal key ownership) must also match the approved connection. Republishing the same name at another address and reloading the gateway does not move a yes. The hub consumes the yes against the tool and canonical arguments from the gateway. A free call instead needs an unused start record for the same route and arguments.
- **`call_tools`** reads a file, not a new source of authority. The engine submits the file and then calls individual tools. The hub binds the file to its ID. A list shows the numbered calls needing consent and exchanges one yes for those calls only. A plan shows all lines. The hub checks the stored line and the previous outcome, fills values from its own records and grants one step at a time. Each approved call keeps its original connection and passes the same gateway check. Changing the file does not change the approved work.
- **`run_script`** runs one Python program in the sandbox. Its state is kept between calls and while it waits for approval. The engine makes each call as a `call_tool` of its own, so every check above applies. A call that the hub did not answer clearly is asked again under the same ID, which the hub never sends twice. The sandbox stays awake while the program waits for you. If the program or an in-flight answer is lost, the engine stops rather than replaying the program, and says how far it got when that is still known. Earlier calls are not undone.
- **`split_task`** creates board tasks, not tool approvals. On the Autonomy page, the person sets how many levels of helpers their work may use, including on team boards. The original turn is at depth zero. The default is one level, and zero disables delegation. The hub reads the current limit at both split and claim, so lowering it can prevent a queued helper from starting. Every helper acts for the same person and stays within the permissions of its parent and all earlier turns in the chain. A lead's yes cannot authorize a helper's call. A stopped lead or an expired split cuts off its descendants. Board acceptance is separate.

Helpers can use a different model, including the original turn's model, but all levels spend from the original turn's budget. Starting another helper does not reset that budget.

A live lead can use `control_executor` to resume its stopped or completed helper in the same conversation. A completed helper keeps its saved model and agent revision and receives its prior result as untrusted context. Republishing the agent does not change that revision. Resuming starts a new attempt, not a new assignment or a new budget. Before reopening completed work, the hub checks the current depth limit and whether the saved revision is still allowed. It refuses if the time or shared budget has run out.

A live helper can use `message_helper` to send an observation to another live helper working for the same person and original turn. A lead can pass a helper's handle and current attempt ID to its peers; a reply can use the sender address carried with the message. A named agent must list `message_helper` in its tools. Messages appear as quoted, untrusted context in the recipient's existing attempt. They grant no permissions, add no budget, and do not start, wake, or resume work. Old attempts and addresses outside the tree cannot receive messages.

The card shows the payload, not credentials or the receiver's URL. A pending approval from before the hub bound destinations cannot authorize a new dispatch. Start a new call if needed. A change of credentials at the same route is not a change of destination; key checks still apply.

If a send was recorded but its outcome is unknown, [replay](../CODE.md#offline-turn-replay) never sends again. This limits dispatches, not what a remote system does after receiving a request. Check what happened before starting a new call.

## Regression coverage

Under [hub tests](../../apps/hub/test/hub), `send_test` and `gateway_test` cover changed text and receiver, rights, deadlines, lost replies and racing sends. `named_approvers_test` checks who can answer. In `mcp/`, `tools_api_test`, `late_yes_test` and `caller_test` cover gateway decisions, substitutions, revocation and replay; `call_list_test` and `plan_step_test` cover derived permissions and ordering. `split_rights_test`, `split_end_test`, `split_task_test` and `split_personal_test` cover delegation limits and repeated work.

[Approval store tests](../../packages/approvals/test/approvals) race decisions and uses against PostgreSQL, including deadlines passed under lock. [Gateway tests](../../packages/mcp_hub/test/mcp_hub/decide_call_test.gleam) check stale routes and credentials independently of the hub's counting receiver.
