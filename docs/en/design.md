# nagent-worker-gui Detailed Design

> Status: Approved (2026-12-23)
> Requirements: [RFP](nagent-worker-gui-rfp.md). Overall shape: [architecture](architecture.md). Order of work: [development plan](development-plan.md)
> Rests on: the [JSON form](https://github.com/nlink-jp/nagent/blob/v0.20.0/docs/en/reference/worker-json.md) of nagent v0.20.0 (`schema` 1)

[日本語](../ja/design.ja.md) (canonical)

## 1. Structure

A Swift Package, split into a pure layer, `NagentWorkerCore`, and the layer that touches the OS. The latter is split into the client, `NagentClient`, and the app, `nagent-worker-gui`, so that the client can be tested with real processes. It depends on the standard frameworks only. The app is named `NagentWorker`; its bundle ID is `jp.nlink.nagent-worker-gui`.

| Component | Where | Content |
|---|---|---|
| Client | `NagentClient.swift`; `Invocation.swift` in Core | starting the process (OS); building the argument array and classifying failures (Core) |
| Contract | `Contract.swift` in Core | the types of the JSON |
| Assessment | `Assessment.swift` and `Acknowledgement.swift` in Core | the state and the lists; acknowledgements |
| Monitor | `Monitor.swift`; `ReadPlan.swift` in Core | the clock and the reads (OS); deciding what to read next (Core) |
| Actions | `Actions.swift`; `ActionPlan.swift` in Core | sending (OS); what to show, whether it may be sent, how to read the answer (Core) |
| Notifier | `Notifier.swift`; `NotificationPlan.swift` in Core | sending (OS); what to announce (Core) |
| Views | `AppController.swift`, `Panel*.swift`; `Wording.swift`, `ForeignText.swift` and `Timeline.swift` in Core | drawing (OS); wording, neutralizing text, the rows of the history (Core) |

Core touches no clock, file or process. It receives the time as an argument.

## 2. Client

### 2.1 Finding nagent

1. If the settings name a place, only that place is used. Nothing else is searched, even when it is gone.
2. Otherwise `/opt/homebrew/bin/nagent`, then `/usr/local/bin/nagent`, taking the first that is an executable regular file (following links).
3. If there is none, "nagent was not found".

The search is repeated before every call, because a Homebrew upgrade changes where the link points.

When a place is chosen in the settings, `--version` is called once to check that the answer starts with `nagent version v`. If it does not, the setting is left unchanged and the reason is shown on the settings page.

### 2.2 Starting it

- Arguments are passed as an array, never through a shell.
- The working directory is `/`. Standard input is `/dev/null`.
- The environment is made anew: `HOME`, `USER`, `LOGNAME` and `TMPDIR` are carried over, `PATH` is `/usr/bin:/bin:/usr/sbin:/sbin`, and nothing else is passed. With a leftover such as `NAGENT_MODEL` nagent refuses to start, and with `NAGENT_STATE_DIR` it looks at another state. For testing, only a `DEBUG` build can replace `HOME` and `NAGENT_STATE_DIR`.
- Standard output and standard error are read at the same time, so that neither blocks when it fills.
- A read that passes its time limit gets `SIGTERM`, then `SIGKILL` one second later.

| Call | Arguments | Time limit | Size limit |
|---|---|---|---|
| Version | `--version` | 2 s | 4 KiB |
| Overview | `worker status --json` | 2 s | 4 MiB |
| Ledger | `worker ledger --json`, `worker ledger --json --state failed` | 10 s | 32 MiB |
| Detail | `worker ledger show <id> --json` | 10 s | 8 MiB |
| History | `worker events --since <time> --until <time> --json` | 20 s | 32 MiB |
| Action | §6.3 | 60 s | 1 MiB |

Up to 64 KiB of standard error is kept and the rest is read and dropped. When standard output passes its limit, the call is stopped and counts as unreadable. Truncated JSON is never used.

Where the limits come from: a ledger of 6,000 entries, each with a 200-character title, was 1.7 MB, and 3,000 failures alone were 3.9 MB (measured 2026-12-23). nagent cuts the history at 5,000 events a call, which was 1.6 MB. For the detail, nagent's own limits are 16 KiB for the body, 128 KiB for the inputs, 256 KiB for the evaluations and 64 KiB for the runbook, which fits even when JSON escaping makes them longer.

### 2.3 Kinds of failure

| Kind | When | What is shown |
|---|---|---|
| `notFound` | step 3 of §2.1, or nothing at the chosen place | nagent was not found. If it is being upgraded this passes by itself; if it stays, choose its place in the settings |
| `tooOld` | the overview exits non-zero and `--version` answers something older than v0.20.0 | nagent needs an update (the required and the present version) |
| `tooNew` | `schema` is greater than 1 | this app needs an update |
| `timedOut` | the time limit passed | nagent does not answer |
| `tooLarge` | the size limit passed | the answer is too large |
| `unreadable` | not JSON, a required field is missing, or `schema` is less than 1 | the answer cannot be read |
| `failed(code, stderr)` | any other non-zero exit | nagent's standard error |
| `launchFailed` | it cannot be started, or ended by a signal | it cannot be started |

`--version` is called only when the overview exits non-zero. Wording such as `unknown flag` decides nothing. When the version cannot be read, the kind stays `failed`. Standard error is treated as text from outside (§7.4).

## 3. Contract

### 3.1 Rules

1. Only these fields are required. If one is missing or has the wrong type, the whole answer is `unreadable`.
   - Every answer: `schema`, `nagent`, `at`
   - Overview: `worker.process`, `worker.responding`, `conditions.known`, `conditions.items` (each item's `code` and `level`)
   - Ledger: `entries` (each entry's `id`, `state` and `ingested_at`), `omitted`
   - Detail: the same fields as a ledger entry, `history`, `unreadable`
   - History: `events` (each event's `id`, `at` and `event`), `truncated`, `days` (each day's `date`, `record` and `returned`)
2. For every other field, missing and `null` both mean "not known". A wrong type makes the answer `unreadable`. Nothing is filled in with 0 or an empty value.
3. Unknown fields are skipped. An unknown word (`process`, `state`, `event`, `outcome`, `reason`, `from`) is kept as it is, marked unknown.
4. The form `{"text", "from"}` becomes its own type, `ForeignText`. The only way to turn it into a string is the neutralizing of §7.4, so the types prevent drawing it raw.
5. Times are read as RFC 3339, with or without fractional seconds.
6. An id, a fingerprint and a runbook name are used in arguments or in a command to copy only when they match `^[0-9]{8}T[0-9]{6}Z-[0-9a-f]{8}$`, `^[0-9a-f]{64}$` and `^[a-z0-9][a-z0-9-]{0,63}$`. Otherwise the action is not offered.

### 3.2 Checking answers against each other

- The ledger list is kept with the `changed` it was read with. If that differs from the overview's `ledger.changed`, the list is out of date.
- When an id appears twice in `entries`, only the first is used.

## 4. Assessment

`assess(overview, ledger, missed schedules, acknowledgements, state of the reads, now) → Assessment`. It returns one state, the list of problems, the list of pending decisions, the number of pending decisions (`nil` when not known) and the list of notes.

### 4.1 The worker's state

| `process` | `desired` | Treatment |
|---|---|---|
| `running`, `starting` | `running` | no problem (`starting` becomes "partly unreadable" by §4.2) |
| `running`, `starting` | `paused` | stopped on purpose |
| `running`, `starting` | `stopped` | stopped on purpose (ending) |
| `not_responding` | any | problem: "the worker does not respond" |
| `not_running` | `running` | problem: "the worker is not running" |
| `not_running` | `paused`, `stopped` | stopped on purpose |
| `stopped` | any | stopped on purpose |
| `not_registered` | any | stopped on purpose (not registered) |
| `by_hand` with `responding` true | `running` | no problem; a note says it was started by hand |
| `by_hand` with `responding` true | `paused`, `stopped` | stopped on purpose |
| `by_hand` with `responding` false | any | problem, "the worker does not respond", when two overviews in a row say so; the first time, "partly unreadable". The second or so between its start and its first heartbeat looks the same |
| `unknown`, an unknown word | any | partly unreadable |

When `desired` is `null`, nagent gives the condition `desired_unreadable`, a problem. This table treats it like `running`.

### 4.2 Conditions

They follow `level`: `problem` is a problem, `waiting` a pending decision, `info` a note. An unknown `level` is a problem. The GUI does not decide a level of its own from the code. There are two exceptions.

- `entries_not_evaluated` counts the same entries as the ledger's pending decisions. When `ledger.waiting_for` is known, it is left out of the list and the number.
- `breaker_tripped` and `breaker_unreadable` carry the "resume" action.

When `conditions.known` is false:

- If `process` is `running`, or it is `by_hand` and answers: "partly unreadable". The worker is running an older version, and the app says that it needs a restart.
- If it is a problem already as `not_responding` or `not_running`: that problem is shown, with a note that the conditions are not known.
- If it is `starting`: "partly unreadable", worded "starting". This keeps "normal" from appearing in between when a worker keeps crashing and starting.
- If it is stopped on purpose: a note only.

When the ledger's answer has a `runbook_error`, `known` is true and there is no `no_runbook_set` condition, there is a problem: "the runbook set on disk does not load". No condition says so while the worker goes on with the set it had. When `known` is false this cannot be told from having no set yet, so it is a note.

When `conditions.truncated` is true it is "partly unreadable", and the problems that are known are shown as they are.

### 4.3 Failures that used up their attempts

- An entry of the ledger with a `failure_id`, a `finished_at` at or after the baseline (§5.1) and no acknowledgement is a problem.
- When `unreadable` in the ledger or the overview is 1 or more, it is "partly unreadable": an entry that cannot be read is in no count and no list.
- When `omitted.failed` is 1 or more, the ledger is also read with `--state failed`, and that answer is the one used.
- When the ledger cannot be read, or its list stays out of date because it cannot be read again: if the overview's `counts.failed` and `unreadable` are both 0 there are no failures; if either is 1 or more or not known, it is "partly unreadable".

### 4.4 Missed schedules

A `trigger.missed` with an `at` at or after the baseline and within 30 days, and with no acknowledgement, is divided by reason (architecture §4). A `null` reason is a problem, like an unknown one. One record counts as one item even when it stands for `count` misses; the number and the period are shown with it.

While some day has not been read yet, or reading a day failed, it is "partly unreadable", with "reading earlier records" or the reason for the failure.

On a day whose `record` is `none` or `partial`, a missed schedule may be there without being known. That is neither a problem nor "partly unreadable" but a note, because with the audit log switched off it is always so.

### 4.5 Pending decisions

| Kind | Source | Number |
|---|---|---|
| Task | entries of the ledger whose `waiting_for` is `operator`; marked "sent back" when `returned` | the overview's `ledger.waiting_for.operator`; when that is `null`, counted from an up-to-date list |
| Runbook | the condition `runbook_unconfirmed` | the number of such conditions; `nil` when `conditions.known` is false or `truncated` is true, because this condition vanishes from the answer when the worker does not answer. Only for `not_registered` it is 0 |
| Other | any other condition whose `level` is `waiting` | the number of such conditions |

The number shown is the sum of the three, and `nil` when any of them is `nil`.

- When the entries under review (`counts.review`) and `unreadable` are both 0, the number of tasks is 0.
- When there is at least one under review and nothing tells `waiting_for`, the number is `nil` and it is "partly unreadable". This is the case when the runbook set does not load.
- While the overview's number and the list differ, the overview's number is used, and "reading again" is shown under the list. If they still differ once `ledger.changed` matches, the app says that the runbooks the worker loaded and those on disk may differ: the overview decides who is waited for by the set the worker loaded, the ledger by the set on disk.
- When the overview's number is 1 or more and there is no current list, the state is "partly unreadable": there would be a number, but no telling which tasks. When there is a list but the set on disk does not load, the ledger does not say who is waited for, so a note gives the number that cannot be listed.

### 4.6 Settling on one state

The first that applies, from the top.

1. There is no overview, or the last one read has aged (§5.3) → unreadable
2. At least one problem → problem
3. At least one reason for being partly unreadable → partly unreadable
4. Stopped on purpose by §4.1 → stopped on purpose
5. `running` is not `null` → running
6. Otherwise → normal. With `no_runbook_set` or `no_runbooks`, the panel says that there is no runbook to run

Even without an overview, failures and missed schedules that are not acknowledged stay in the panel, with the time they were read.

### 4.7 Order

Problems, then pending decisions. Within each, the newest `since`, `finished_at` or `at` comes first, and those without a time come before them. Failures and missed schedules of the same runbook (schedule) and kind are grouped in one row, which opens to show each.

## 5. Monitor

### 5.1 What is remembered

Kept in `UserDefaults`.

| Key | Content |
|---|---|
| `baseline` | when the app was first launched; earlier events count as acknowledged |
| `acknowledged` | the ids of acknowledged events, and the times of those events |
| `notified` | the keys of the pending decisions that were announced (§8) |
| `notificationsEnabled` | notifications on or off; on by default |
| `nagentPath` | the chosen place; when missing, the default places are searched |

- An entry of `acknowledged` is dropped 100 days after its event. nagent keeps failures for 90 days.
- If `acknowledged` cannot be read, it starts empty, erring on the side of showing acknowledged events as problems again.
- If `baseline` is missing or in the future, it becomes now.

### 5.2 When to read

| Read | When |
|---|---|
| Overview | every 3 seconds, from start to start; every 15 seconds while the display is off; at once when the display comes on and after an action |
| Ledger | after the first overview since launch; when `ledger.changed` differs from that of the list held; when `waiting_for.operator` differs from the list; when the set of `runbook_unconfirmed`, `runbook_held`, `set_not_in_use` and `reload_failed` changes; when the panel is opened |
| History (missed schedules) | at launch, one day at a time from today back to the baseline's day (at most 30 days); after that, when `events_changed_at` moves |
| History (shown) | when that day is chosen in the panel; while today is shown, when `events_changed_at` or `ledger.changed` moves |

- From launch to exit, `ProcessInfo.beginActivity` (`.userInitiatedAllowingIdleSystemSleep`) keeps App Nap off. Otherwise the reads are thinned out and an old display stays, and the safeguard of §5.3, being a clock in the same process, is late with them. It does not keep the Mac from sleeping.
- Reads of one kind never overlap. When another reason arises during a read, one more read follows it.
- Except when `ledger.changed` moves, the ledger is read at most once in 60 seconds for the same reason, so a lasting difference between the overview and the list does not keep it reading.
- When the overview's `changed` and `counted` differ, the counts have not been made again yet; the next overview is awaited.
- To follow missed schedules, the events from 10 minutes before the last one read until now are read, and duplicates are removed by id. Across midnight it is read one day at a time.
- When a day's answer is `truncated`, the first event's `at` is passed to `--until` to read on. This stops after 20 calls a day; if the day is not complete by then, it is "partly unreadable".
- If `events_changed_at` moves during the day-by-day reading at launch, the new events are read first.
- A failed read of the ledger or the history is tried again after 10 seconds, after 30, and then every 60.

**Why this fits in 5 seconds:** a read starts every 3 seconds, the answer takes 0.03 seconds (0.4 even when the worker does not answer and the ledger holds 6,000 entries), and the worker's heartbeat lags by 1 second, so a change shows within 4.4 seconds. When nagent does not answer, the 2-second limit makes it 5 seconds. **Exception 1:** while the display is off, the overview is read every 15 seconds; when it comes on, at once. **Exception 2:** nagent waits 10 seconds before it says that a worker hangs, so that takes up to 14.4 seconds to show. Shortening it would copy nagent's judgment into the GUI, so it is not done.

### 5.3 Answers that have aged

- When one read of the overview fails, the state becomes "unreadable" at once. The previous answer is not shown as the current one.
- When 10 seconds of waking time have passed since the last overview read (40 while the display is off), the state becomes "unreadable". This guards against the reading itself having stopped.
- When the Mac wakes, the app shows "reading again" (with the symbol for unreadable) and reads 2 seconds later. Right after waking the worker's heartbeat is old too, and nagent can answer that it does not respond.
- Time is measured with a clock that does not count sleep (`SuspendingClock`).

### 5.4 macOS permission dialogs

`ledger`, `ledger show` and `approve` read the runbook set. When the set declares directories such as `~/Documents`, macOS can ask for permission in this app's name.

- `Info.plist` states the purpose for documents, the desktop, downloads, and removable and network volumes: "So that nagent can check the directories its runbooks declare."
- The ledger is first read right after launch, so that the dialog comes while the operator is at the screen.
- If the time limit passes while the dialog waits, the ledger counts as unreadable, and the panel says to look for a permission dialog.

## 6. Actions

### 6.1 When they are offered

| Action | Offered when |
|---|---|
| Approve | `state` is `review` and `waiting_for` is `operator` |
| Overrule | `overrulable` is true |
| Reject | `state` is `review` |
| Cancel | `state` is `review`, `queued` or `running`, and `cancel_requested` is false |
| Retry | there is a `failure_id` |
| Pause | `desired` is `running`, and `process` is neither `not_registered` nor `stopped` |
| Resume | `desired` is `paused`, `stopped` or `null`, or the breaker is tripped. Not offered for `not_registered`; text says that `nagent worker install` is needed |

This decides only whether to show them. Whether they are allowed is nagent's decision.

### 6.2 Steps

1. The operator picks an item. `ledger show` is read, and the detail page shows the content of §6.4. For pause and resume the overview is read again and shown.
2. Approve, overrule and resume go through a confirmation. Its default button is "don't", and Return and Esc both mean "don't". For reject, cancel, retry and pause, the button on the detail page acts directly.
3. Once the operator decides, it is read once more right before sending and compared with what was shown: `state`, all of `history` and `evaluations`, `failure_id`, and the runbook's `fingerprint`, `confirmed`, `enabled` and `models`. For resume, `desired` and the breaker's condition (code and `failures`) are compared. If anything differs, nothing is sent; the app says that it changed after it was seen and shows the new content.
4. If it is the same, it is sent once. There is one action at a time, and the buttons of the others are disabled until the answer comes. They stay disabled for 1 second after the page read again is shown: the buttons are not the same ones then, and the second click of a double click must not press another action.
5. The answer is shown and the overview is read again.

Of what changes between steps 3 and 4, a changed runbook is stopped by `--expect`, and an entry that left review by nagent's check of state transitions. Step 3 is there to also notice a state that moved and came back. A short gap between steps 3 and 4 remains (§12).

### 6.3 Arguments sent, and answers

| Action | Arguments |
|---|---|
| Approve | `worker ledger approve <id> --expect <fingerprint>` |
| Overrule | `worker ledger approve <id> --overrule --expect <fingerprint>` |
| Reject | `worker ledger reject <id>` |
| Cancel | `worker ledger cancel <id>` |
| Retry | `worker ledger retry <id>` |
| Pause | `worker pause` |
| Resume | `worker resume` |

| Answer | Shown |
|---|---|
| exit code 0 | the action's name and "nagent accepted it", with nagent's standard output below. The entry's state is shown from the answer read afterwards |
| 3, for approve and overrule | "not approved, because the runbook changed after you saw it". The detail is read again and shown |
| any other non-zero, for a ledger action | "nagent refused", with its standard error |
| non-zero, for pause and resume | "nagent returned an error; part of it may have taken effect", with its standard error and the state as read again. nagent writes the desired state before it asks launchd, so it can exit non-zero although it took effect |
| more than 60 seconds | "it is not known whether it went through". It is stopped, and the state as read again is shown. It is not sent again |
| ended by a signal, or could not be started | "not sent" when it could not be started; "it is not known whether it went through" once it had started |

- After 5 seconds without an answer, "waiting for nagent's answer" is shown.
- Periodic reads do not erase the reply to an action. It goes when the next action is taken or the panel is closed. A failure or a "not known" that arrives while the panel is closed is shown the next time it opens.

### 6.4 What is shown before acting

- **Detail of a task:** title, full text, inputs (by name), the runbook's name and full text, its destinations (`models`), the evaluators' decisions (perspective, verdict, code, reason, model), the state transitions, the number of attempts, where it was found (`found_by`) and why it waits (`why`).
- **Overrule:** in addition, the evaluations whose `verdict` is `rejected` or `none` come first, with "the reason is the output of the evaluator's model, which the task's text can influence".
- **Cancel:** the task and its present state; if it is running, that the worker stops its child.
- **Retry:** the reason for the failure (`last_reason`), the summary of the last result, the number of attempts.
- **Pause:** that a run under way continues to its end; if there is one, its runbook and elapsed time.
- **Resume:** if the breaker is tripped, the `failures` (time, reason, number of denied calls), and that resuming also clears the breaker.

Approve and overrule can be chosen only when `body`, `inputs`, `evaluations`, `models`, and the runbook's `text` and `fingerprint` all have a value, `confirmed` and `enabled` are true, and `unreadable` is empty. Otherwise they are disabled, with the reason:

| Reason | What is shown |
|---|---|
| there is no `runbook_now`, or there is a `runbook_error` | the runbook is gone, or the runbook set does not load |
| `confirmed` is not true | the runbook has to be confirmed first; `nagent worker runbooks confirm <name>` can be copied |
| `enabled` is not true | the runbook is disabled |
| `unreadable` is not empty, or one of the fields above has no value | the names of the fields that could not be read; approving would be approving something unseen |
| the fingerprint or the id does not have its form | nagent's answer is not what was expected |

### 6.5 The command to copy

Only `nagent worker runbooks confirm <name>` can be copied. It starts with `nagent` when nagent is at a default place, and with its absolute path in single quotes when the place was chosen. If the path contains a single quote or a control character, copying is not offered. Other commands (`nagent worker install` when it is not registered, `nagent worker stop` when it does not respond) are only named in the text on what to do next.

## 7. Views

### 7.1 Menu bar

| State | Symbol (SF Symbols) |
|---|---|
| Normal | `checkmark.circle` |
| Running | `play.circle` |
| Stopped on purpose | `pause.circle` |
| Problem | `exclamationmark.triangle.fill` |
| Unreadable, partly unreadable | `questionmark.circle` |

- They are template images without color. The number of pending decisions is on the right: nothing for 0, "?" for `nil`, "99+" from 100 on.
- The accessibility text is the state's name and the number.
- The symbol names are in one place in Core, and a test checks that each gives an image.

### 7.2 Panel

The shell is an `NSStatusItem` and an `NSPanel` (`.nonactivatingPanel`, resizable). Every way of closing goes through one function. The content is made on opening and dropped on closing. `hidesOnDeactivate` is not used. Whether the panel is open is a value the app keeps itself. A press on the menu bar item closes an open panel. macOS can first report that press as a click in another app. Closing for it as a click outside would make the item's action open the panel again, so the two are told apart by place and time. The item's action runs for left clicks only, so a right click on it closes the panel as a click outside does. While it is open, the menu bar item does not look pressed: a limit of macOS accepted in exchange for a resizable panel (confirmed in task-clock-gui).

From the top:

1. **Header:** the worker's state, a button to pause or resume, and, when unreadable, the time of the last successful read.
2. **Problems and pending decisions:** what happened, since when, what to do next. Rows of past events have "acknowledge". On a grouped row, it marks only the events listed at that moment.
3. **The running item:** runbook, title (looked up in the ledger by `entry_id`), elapsed time, `tokens` and `cap`, and the history of tool calls. The newest call is on top, and beyond 100 only the total is shown. A call without an `outcome` shows "running" and its elapsed time. When `tool_calls` is `null`, "the tool calls are not known"; for an evaluation (`intake`), nothing.
4. **Waiting tasks and next schedules:** `queued` entries, entries waiting for evaluation, held calls (`held`), the next schedules (`next`), and today's tokens, runs and evaluations with their limits. Below, folded, "can be overruled or retried": the `overrulable` entries, and those with a `failure_id` that are acknowledged and so not among the problems. It is made from the ledger's list, so it is there even with the audit log switched off.
5. **History:** §7.3.
6. **Footer:** notes, settings, quit, version.

- In every section, clicking a row that shows a ledger entry opens its detail (§6.4). A row of the history does so when it has an `entry_id`.
- Controls in the panel do not take keyboard focus, so that a stray Space does not act. Esc goes back one page from a confirmation or a detail, and closes the panel from the list.
- A control appearing or vanishing does not move the others.
- Elapsed times are redrawn every second only while the panel is open.

### 7.3 History

A day is chosen, and the events from its midnight to the next are read. Days are divided in the Mac's local time. It goes back 30 days. Beside the day before and the day after there is always a "Today" button, disabled while today is shown.

| Event | Row |
|---|---|
| `run.start` and `run.end` | one row per `run_id`: runbook, title (if it is in the ledger), start, duration, outcome and reason, tokens. Without a `run.end`, and when it is not the overview's `running`: "no record of its end". When its `run.start` was the day before, "from the day before" at the time it ended |
| `trigger.missed` | schedule, number, period, reason |
| `ledger.state` whose `reason` is `approved`, `rejected`, `intake_approved`, `intake_rejected`, `evaluator_unavailable`, `overruled`, `cancelled`, `retry` or `runbook_missing` | title or id, and what was decided. `retry` is also used when the worker tries again by itself, so it says only "back in the queue" |
| `discovery.result` | number found, number accepted; not shown for 0 |
| `worker.state` | the change of state (`from`, `to`) and its reason; only the reason when `from` and `to` are the same |
| `breaker.state` with `tripped` true | the runbook that tripped it, and why |
| `budget.exhausted` | the limit reached |
| others | not shown; an unknown `event` gets a row with only its name |

- A day whose `record` is `none` and that has no events shows "no record". A day that is `none` or `partial` and has events shows its rows, with "this day's record may have gaps". A day that is `recorded` and has no events shows "nothing happened".
- When `truncated`, "read further back" is shown at the bottom.
- Reasons and outcomes become the wording of §7.5. An unknown word is shown as it is.

### 7.4 Text from outside

`ForeignText` is neutralized in this order and then drawn with `Text(verbatim:)`, which interprets no formatting.

1. Line breaks (CRLF, CR, LF) become LF. Where one line is shown, line breaks and tabs become `⏎` and `⇥`.
2. These characters are made visible in the form `⟨U+202E⟩`: control characters (except LF and tab), format characters (`Cf`), line and paragraph separators (`Zl`, `Zp`), private-use and unassigned characters, and those Unicode calls "default ignorable".
3. As exceptions, these stay as they are: a variation selector after an emoji (U+FE0E, U+FE0F), U+200D joining two emoji, and a single variation selector right after a Han character (U+E0100–U+E01EF).

- **The invisible characters that stay are counted, and a warning is shown.** Of those kept under 3, the usual ways of writing emoji are not counted: U+FE0F after an emoji, U+FE0F in a keycap, and U+200D joining emoji. That leaves variation selectors after Han characters, U+FE0E, U+FE0F after a digit that is no keycap, and U+FE0F after an emoji outside the basic plane that is a picture by itself. In the detail, "N invisible characters" is shown under the heading of any text that has one. The confirmation step of approve and overrule shows the total for the texts an approval rests on (title, where it was found, its key, full text, inputs, the runbook's text). Approval is not blocked, because names of people and places written with variants have them, too (§11, Q5).
- Full texts in the detail are split into lines and drawn as needed. A line of more than 2,000 characters is split. Nothing is cut.
- A heading says where the text comes from (`from`): the task, the caller, the evaluator's model, the run's report, the runbook, an error.
- Colors, direction changes, links and images are not interpreted.

### 7.5 Wording

The wording is collected in `Wording.swift` in Core. For each code it has "what happened" and "what to do next". The lists of `code` and `reason` follow the tables in nagent's JSON document and reference. An unknown code becomes "a condition nagent reported: `<code>`", with its `detail`, if any, as text from outside. For known codes, too, `detail` is attached.

It is shown in Japanese or English, following the language settings of macOS (Q1 of §11).

### 7.6 Settings

A page inside the panel: notifications on or off, launch at login, and nagent's place (the place and version in use, choose, back to default).

- Launch at login is registered with `SMAppService`. When its status is ambiguous it can still be chosen, and the result of trying is shown on the same page.
- When macOS denies notifications, the page says so and where to change it (Notifications in System Settings).
- While the window for choosing a file is open, a click outside the panel does not close it.

## 8. Notifier

`plan(assessment, keys announced before, time) → (notifications to send, new keys)`.

| Kind | Key | When its source cannot be read |
|---|---|---|
| Waiting for approval | the id and `returned` of entries whose `waiting_for` is `operator` | nothing is done when the ledger's list is out of date or unreadable, or has a `runbook_error` |
| Waiting to be confirmed | the runbook's name in `runbook_unconfirmed` | nothing is done when `conditions.known` is false |
| Worker stopped | the condition below | nothing is done when the overview cannot be read |

- A present key that is not in `notified` is new. A key is added to `notified` when it is announced, and removed when an assessment whose source could be read no longer has it. What vanished and appeared again is announced again. Because `returned` is part of the key, an entry sent back right after its approval is new, too.
- Each kind is sent at most once in 10 minutes. What is added in between is announced once, as a count, if it is still there when the 10 minutes are over.
- The first assessment after launch follows the same rule. What was announced before is still in `notified`, so it is not repeated at every launch.
- **Worker stopped:** announced when `desired` is `running` and a problem of §4.1 has lasted for 60 seconds of waking time. Until the worker has answered for 60 seconds without a break it counts as still stopped, and one stop is announced once. A worker that keeps crashing and starting is also announced, if it is down once the 60 seconds are over. The few seconds of an upgrade are not.
- Title and body are fixed text and a count only. No task title, runbook name or id is included. Each kind has one identifier, so a newer notification replaces the older one.
- Clicking one opens the panel.
- Permission is asked for once, at launch. Nothing is planned until the operator has answered. A plan made before that would count as announced without having been shown.
- While notifications are off, present keys are added to `notified` as if announced, so that switching them on again does not release what piled up.

## 9. Start and exit

- `LSMultipleInstancesProhibited` in `Info.plist`, and a check at launch for a process with the same bundle ID, keep it from running twice. The one started later writes one line to standard error and exits.
- Only `--version` and `--help` are accepted. Any other argument is an error.
- On quitting, children that read are stopped. A child that acts is not: quitting waits for its answer or for the 60 seconds to pass. The app says that it is waiting, and the operator can choose to quit without waiting.
- The worker is not touched. It keeps running after the GUI exits.

## 10. Tests

### 10.1 What decides the expected result

| Subject | Source of the expected result |
|---|---|
| Contract | answers nagent v0.20.0 really gave, and the examples in nagent's JSON document; nothing made by the GUI's own code is taken as correct |
| Assessment, actions, notifier | the tables of this document, one case per row |
| Wording | the list of codes in nagent's documents; a list copied by hand is in the tests, and each must have wording |
| Neutralizing | Unicode's categories and the exceptions in this document |

### 10.2 Core

- Contract: samples of the four answers. Each required field removed, set to `null`, and given a wrong type, one at a time. Unknown fields, words and `level`. `schema` 0 and 2.
- Assessment: every row of §4.1. The three values of `level` and an unknown one. Each case of `known` being false. The order of §4.6, with each two neighbors holding at once.
- **The "never looks normal" test:** every combination in which the overview, the ledger or the history is missing is made, and the state must not be "normal" or "running". It includes days not read yet, `starting`, and `unreadable` of 1 or more. The only exceptions are 0 failures (§4.3), `none` and `partial` (§4.4) and 0 under review (§4.5).
- Acknowledgements: acknowledging one; a group that grows after it was acknowledged; a retry that fails again and gets a new id; just before and after the baseline; just before and after 100 days.
- Order of reads: each reason in §5.2, reasons that coincide, the 60-second limit, reading on after `truncated`, following events across midnight, days with a change to or from daylight saving time.
- Actions: the whole argument array. Each field approval needs, missing one at a time. A path with a single quote. An id, fingerprint or name of the wrong form. A change after it was seen, for each compared field. Exit codes 0, 1 and 3, a timeout, a signal.
- Notifier: new, same, and gone then back; gathering over 10 minutes; the 60 seconds of a stop; a worker that keeps crashing and starting; the 2-second stop of an upgrade; while switched off.
- Neutralizing: the three exceptions and the cases next to them (a second variation selector after a Han character, U+200D after a letter). The number of invisible characters: a Han variant, ordinary emoji (0), a keycap (0), U+FE0F after a digit, U+FE0E.

### 10.3 Client

Real processes are started. The other side is a small executable made by the test, which gives a set answer, exit code or delay, a flood of standard error, output that is too large, or ignores `SIGTERM`. It also writes out the environment and working directory it was given, and those are checked.

### 10.4 Against the real nagent

`make contract-test`. The installed nagent (v0.20.0 or later) is called with a temporary `HOME` and `NAGENT_STATE_DIR`. It checks that the four answers for a synthetic ledger can be decoded, and that `approve --expect` with another fingerprint is refused and leaves the ledger unchanged. The real state is not touched. `pause` and `resume` are not called: even with another state directory, a signal or a start reaches the real worker registered with launchd. Without nagent the test fails rather than being skipped. It is not part of `make test`.

### 10.5 On a real machine

- A worker running on a separate state directory runs runbooks on a local model, watched with a `DEBUG` build of the GUI. No paid model is used. On a Mac with a registered worker, nagent refuses to start another by hand. There, a nagent built from the same version's source is used, in which only the `launchctl` it calls is a stand-in.
- What to look at: tool calls while running; approve, reject, overrule, cancel and retry; approving after the runbook changed; tripping the breaker and resuming; killing the worker; a Homebrew upgrade; waking from sleep; starting the app twice.
- What to record: when the state changed, and when it showed on the screen.

## 11. Decided by the user (2026-12-23)

- **Q1 Language:** Japanese and English, following the settings of macOS.
- **Q2 With the audit log switched off:** that missed schedules are not known is only a note, neither a problem nor "unreadable". For missed schedules, success criterion 1 holds only where there is an audit log.
- **Q3 Exceptions to success criterion 2 (within 5 seconds):** a hanging worker (up to 14.4 seconds) and the time the display is off (about 15) are exceptions (§5.2).
- **Q4 Permission to use files:** when the runbook set declares the documents folder or the like, macOS asks for permission in this app's name (§5.4). Added to RFP §5.
- **Q5 Variation selectors after Han characters:** each Han character can carry one invisible value, so a text the approver cannot see could be passed to the model. Variants are shown as they are, with a warning that counts the invisible characters (§7.4).

## 12. Limits that remain

- While the Mac sleeps or the user is logged out, neither the GUI nor the worker runs.
- Failures and missed schedules from before the app was installed are not shown as problems. They are still in the history and in `nagent worker ledger`.
- When nagent removes a failure from the ledger (90 days or 5,000 entries), it leaves the problems even if it was not acknowledged.
- If the audit log is switched off during a day, nagent still calls that day `recorded`. Schedules missed after that do not appear.
- Until a permission dialog is answered, the ledger cannot be read.
- That the runbook set on disk is broken is known only when the ledger is read again (§5.2). Opening the panel does so.
- A breaker that trips in the very short time between the last read before sending and nagent receiving it is cleared by resume without having been seen. An entry that moves and returns to review in that time, or gains an evaluation, is still approved. That the runbook is the same is guaranteed.
- nagent drops a call whose inputs were not carried out (`inputs_undone`) after 24 hours, so it leaves the problems, too.
- A worker that dropped out of launchd unintentionally cannot be told from one that is not registered, and shows as stopped on purpose.
- While the worker is stopped, the number of runbooks to confirm is not known, and the number shows as "?".
