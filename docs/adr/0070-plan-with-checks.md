# ADR-0070: One yes covers a plan with checks

Status: proposed 2026-12-25. The owner read the design and asked to build it. Extends [ADR-0060](0060-calls-from-a-file.md) and [ADR-0051](0051-held-call-continues-once.md).

## Context
One yes covers a list of calls when each stands for itself. Most tasks end differently: open a merge request, wait for its tests, then put its address on a card and write to a colleague. The address is not known when the person is asked, and the last two calls are right only after good tests. So the agent asks twice, and the second question comes when the person may be away.

## Decision
1. **A line of the file may say more.** `with` puts a value of an earlier answer into the arguments. `expect` names what the answer must hold. `while` and `minutes` let a reading call look again. A list with one such line is a plan. The tool stays `call_tools`, and nothing in it knows a product.
2. **The person sees the whole plan:** every line, its checks and where each value comes from. The yes is bound to the digest of this text.
3. **The hub lets one call go at a time.** The yes for a plan gives no yes to its calls. Each gets its own when its turn comes, and only if the records of the hub say that the one before succeeded. An error, a failed check or an unknown outcome ends the plan. What is left needs a new plan and a new yes. How a plan ended stands above the answer of the agent, in words of the hub.
4. **The hub puts the values in,** from its own record of the answer. A value is a number, a truth value or one line of up to 200 characters without hidden ones. A call that asks a person takes values only from other calls that ask. What can be read before the plan has to be written out in it, so a page cannot choose the receiver of a message.
5. **A check is a call that only reads,** with the value that its answer must have. It stands before a change to catch what moved while the person decided, and after one to see what came of it.
6. **Waiting is the state of ADR-0051.** The hub stores the time of the next look, a minute later, and the engine puts the turn down. No model is asked and no process waits. Every look is a call of its own with its own record, and one that brings no answer ends nothing.
7. **What cannot be taken back is asked about alone.** The catalog has a third mode, `ask_alone`. A list with such a tool holds no other tool and takes no values. `server read` proposes the mode for a tool that calls itself destructive, and the operator decides.
8. **A yes lasts as long as the question could,** from the moment of the answer. A plan whose waiting is longer is refused before anybody is asked.

## Alternatives
- **Collect all changes in a draft and apply them at the end.** The same for the person, but a second way of sending beside the one that is proven.
- **A script that calls tools while it runs.** It could decide anything between two calls, and nobody could read before what it will do.
- **The model checks between two lists.** This is what happens today: it costs a second question, and the model pays for every look.
- **Let the person strike out lines.** The lines after it may need it. A no with a few words gives a new plan.

## Consequences
- Nothing is undone. A merge request stays when its tests fail.
- The model writes the checks and may forget one. The person sees those that are there.
- A value needs an answer that is JSON. From a sentence nothing can be taken, and the agent asks twice as before.
- While a plan waits, later messages of its conversation wait too, as behind a question. Stop ends it.
- A tool that destroys and is published with `ask` can stand in a plan.
