# nagent-worker-gui Architecture

> Status: Draft (2026-12-23). §10 is decided; not yet independently verified
> Requirements: [RFP](nagent-worker-gui-rfp.md) (approved 2026-12-23)

[日本語](../ja/architecture.ja.md) (canonical)

## 1. Overall shape

```
 nagent's worker (launchd) ──writes──▶ nagent's state directory
                                              ▲
                                              │ only nagent reads and writes it
 ┌─ nagent-worker-gui ────────────────┐       │
 │ Views ◀─ Assessment ◀─ Monitor ◀─ Client ─┼─JSON─ nagent (installed CLI)
 │  │                       │         │       ▲
 │  └─ Actions ─────────────┼─▶ Client ┼─args──┘
 │                          └─▶ Notifier
 │ Settings and acknowledgements (UserDefaults)
 └────────────────────────────────────┘
```

The GUI holds no nagent state. It asks nagent each time and shows the answer. All it remembers is the app's settings, the operator's acknowledgements (§4) and which notifications were sent.

## 2. Components

A layer of pure functions (Core) is kept apart from the layer that touches the OS. Every judgment is in Core and tested with synthetic data.

| Component | Layer | Responsible for | Returns / contract | Does not |
|---|---|---|---|---|
| **Client** (NagentClient) | OS | finds `nagent`, starts it with an argument array, receives the answer within limits of time and size | the bytes of a successful answer, or a failure of a known kind (missing, too old, timed out, refused, unreadable) | go through a shell, interpret the answer, resend an action after a failure |
| **Contract** | Core | turns JSON into types and checks the version | a typed state; an unknown version becomes "too old / too new", an unknown code is kept as "unknown" | fill missing fields with normal-looking values |
| **Assessment** | Core | derives the app's state and the list of problems and pending decisions from the state and the acknowledgements | one state from §3 and an ordered list | recompute nagent's judgments (whether an approval is allowed, limits) |
| **Monitor** | OS | asks at a set interval, holds the last answer and its time | the latest assessment; an answer that has aged becomes "unreadable" | show an earlier answer as current when reading fails |
| **Actions** | Core + OS | rereads from nagent what the confirmation shows, and sends exactly one item once the operator decides | nagent's answer (accepted, or why it was refused) | send in bulk, guess outcomes, retry on its own |
| **Notifier** | Core + OS | picks what to announce from changes in the assessment | notifications with only a kind and a count | repeat what nagent announces, include titles |
| **Views** (MenuBar, Panel, Settings) | OS | draw the assessment | — | judge, interpret text from outside |

The result of reading and the result of an action are held separately, so that a periodic read does not erase the reply to an action.

## 3. The app's state

The menu bar shows exactly one of these; a row higher up takes precedence. The number of pending decisions is shown beside any state except unreadable.

| State | Holds when | Left when |
|---|---|---|
| **Unreadable** | nagent is missing, too old or not answering, the answer cannot be interpreted, or the last answer has aged | the next answer is read |
| **Problem** | there is at least one problem from §4 | all are resolved or acknowledged |
| **Stopped on purpose** | the operator paused or stopped the worker, or it is not registered | the operator resumes or registers it |
| **Running** | an item is running | it ends |
| **Normal** | none of the above | — |

- **Why the worker is not running is decided by comparing the desired state with the actual one.** Desired `running` but not running is a problem; `paused` or `stopped` is the operator's intent. The GUI does not decide by remembering that it stopped the worker itself, so stopping from a terminal is treated the same.
- Starting up right after `resume` is not a problem. How long to wait is settled in the detailed design.
- **Having no runbooks is written in the panel as "nothing to run", not as normal.** The menu bar does not show it as a problem.

## 4. How problems and pending decisions clear

| Kind | Examples | Clears when |
|---|---|---|
| **Ongoing condition** | tripped breaker, not responding, a runbook set that does not load, a runbook that can never start, a daily limit | the condition is resolved; the operator cannot dismiss it |
| **Pending decision** | waiting for approval, sent back to review, a runbook to confirm | the decision is made; the operator cannot dismiss it |
| **Past event** | a failure that used up its attempts, a missed schedule | the operator marks it acknowledged; such a failure also clears when a retry queues it again |

- The GUI keeps acknowledgements by the event's id and does not write them to nagent. Acknowledged events stay in the history.
- An event without an acknowledgement counts as a problem for the 30 days its record is kept. On first launch, earlier events start as acknowledged.
- **Missed schedules are divided by reason.** The Mac sleeps as a matter of course and the worker catches up once afterwards, so counting every miss as a problem would raise one every morning.

| Reason for the miss | Treatment |
|---|---|
| `not_running`, `ledger_full`, `ledger_error` | a problem (it can go on until the operator does something) |
| `unconfirmed`, `model_set_held` | the runbook itself is shown as a pending decision, so each miss appears only in the history |
| `asleep`, `stopped`, `previous_running`, `clock_changed`, `no_such_time` | only in the history |
| an unknown reason | a problem |

## 5. Data flow

### 5.1 Reading

Reading is split in three so that nothing heavy is called at short intervals.

| Read | Content | When |
|---|---|---|
| **Overview** | state, problems, pending decisions, today's counts, the running item | always, at an interval that meets the 5 seconds of the success criteria |
| **Detail** | one ledger entry in full, its evaluations, the runbook's fingerprint | when the operator opens the entry, and when an action's confirmation is shown |
| **History** | the events of a given day | while the panel is open on it; past days are kept while being viewed |

- The same read never overlaps itself: the next does not start until the previous one ends.
- When the Mac wakes, the overview is read again at once.
- **Expected cost:** one `nagent worker status` took 0.03 seconds (5 runs, 1 ledger entry, no runbooks, v0.19.0). The cost with a large ledger is measured once the JSON output exists.

### 5.2 Acting

1. The operator picks one item.
2. The detail is read again and what the RFP requires "before it runs" is shown. The runbook's fingerprint is received here.
3. The operator decides. Approving, overruling and resuming are sent only when "yes" is chosen in the confirmation.
4. The Client sends once. Approving and overruling carry the fingerprint shown in step 2.
5. nagent's answer is shown and the overview is read again. If it was refused because the fingerprint differs, go back to step 2 with the new content.
6. **On a timeout, the app says that it does not know whether the action went through.** It does not resend; it shows the state as read again.

When a task's text is too long and is cut, the cut is shown, and approval cannot be chosen until the rest has been read.

### 5.3 Notifying

Only a **new** task waiting for approval, runbook to confirm or stopped worker is announced. The first assessment after launch announces what already exists once, as a count. The unreadable state can hide a problem or a pending decision; it is shown in the menu bar, not announced.

## 6. The contract with nagent

It is settled by nagent's answers to three issues. Until then it is provisional, and the detailed design does not rest on a provisional shape.

| Needed | Issue | Used by |
|---|---|---|
| JSON for the state, ledger and events, with a version, codes for problems, text from outside marked as such, and "no record" told apart | [nlink-jp/nagent#2](https://github.com/nlink-jp/nagent/issues/2) | Contract, Assessment, Monitor |
| The running item's history of tool calls | [nlink-jp/nagent#3](https://github.com/nlink-jp/nagent/issues/3) | Views (running item) |
| An approval carrying the fingerprint of the runbook that was seen | [nlink-jp/nagent#4](https://github.com/nlink-jp/nagent/issues/4) | Actions |

If one is not taken up:

- **Without #2** the app is not viable. No alternative that parses prose is built; the RFP is reopened.
- **Without #3** the running item shows only the runbook, elapsed time and tokens.
- **Without #4** approving and overruling are left out and the command is offered to copy, because success criterion 3 cannot be met.

## 7. Trust boundaries

- **Text from outside** is a task's title, body and inputs, the evaluators' reasons and a run's summary. It is drawn as plain characters, never as links, with control characters and characters that change text direction made visible. Which text is nagent's own and which is from outside follows the JSON's marking.
- **The nagent executable** is taken only from fixed places (`/opt/homebrew/bin`, `/usr/local/bin`) or the place the operator chose in the settings, never searched through `PATH` or environment variables. A program running with the same user's permissions could replace that file, and this is not prevented: such a program can already call nagent directly.
- **The working directory** is fixed, because nagent can read a project's settings from it.
- **Commands offered to copy** include a runbook name or id only when it has the expected form.

## 8. Mapping to the requirements

| RFP item | Component |
|---|---|
| Menu bar symbol and count, telling states apart | Assessment, Views |
| The panel's four sections | Monitor, Assessment, Views |
| Actions and what is shown before them | Actions, Client |
| Copying the confirm command | Views |
| Notifications | Notifier, Assessment |
| Settings (notifications, launch at login, nagent's location) | Views, Client |
| Success criterion 1 (stays until resolved) | Assessment (§4) |
| Success criterion 2 (within 5 seconds) | Monitor (§5.1) |
| Success criterion 3 (no approval after a change) | Actions (§5.2), nagent#4 |
| Success criterion 4 (unreadable never looks normal) | Contract, Monitor, Assessment (§3) |
| Success criterion 5 (trial) | carried by the development plan |

## 9. Decisions and the alternatives not taken

| Decision | Alternative and why not |
|---|---|
| Ask nagent at a set interval | Watch the state directory for changes: depends on the form of internal files, and the heartbeat is written every second, so a change signals nothing |
| Call nagent briefly and let it exit | Add an always-on interface to nagent: more to protect, for a single reader |
| Use the installed nagent | Bundle it: its version drifts from the running worker (RFP §3) |
| Acknowledge past events | Expire them by time: a weekend's failure is gone by Monday. Keep them forever: old failures hide new problems |
| An AppKit status item and panel with SwiftUI content | SwiftUI's MenuBarExtra: the user cannot resize the panel (confirmed in task-clock-gui) |
| Notify three kinds that do not overlap with nagent's | Have the GUI announce everything: the same thing arrives twice |

## 10. Decided by the user (2026-12-23)

- **How past events clear:** they count as problems until acknowledged (§4).
- **Missed schedules:** divided by reason; those caused by sleep and the like appear only in the history (§4). This narrows the RFP's "missed schedules are problems".
- **If #4 is not taken up:** approving and overruling are left out of the GUI and the command is offered to copy (§6).
