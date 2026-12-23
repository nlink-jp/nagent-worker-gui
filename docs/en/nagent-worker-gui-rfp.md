# RFP: nagent-worker-gui

> Generated: 2026-12-23
> Status: Approved (2026-12-23)

[日本語](../ja/nagent-worker-gui-rfp.ja.md) (canonical)

## 1. Problem Statement

nagent's worker carries out work autonomously, following runbooks, while nobody is watching. Its state can be read with `nagent worker status` and on the TUI's `/worker` screen, but only by going to look. A tripped breaker or a failure appears once in Notification Center and is gone if missed. Tasks waiting for approval, runbooks waiting to be confirmed, missed schedules and a stopped worker produce no notification at all. Until a person notices, the work stays stopped.

nagent-worker-gui is an app separate from nagent that keeps the worker's state in the macOS menu bar and lets the operator handle what is waiting for a decision on the spot.

- **Target user:** a person who runs nagent's worker on their own Mac and watches it on that Mac's screen.
- **What the first version must achieve:** problems and pending decisions are noticed without typing a command.
- **Also addressed:** what is running now is visible, and what happened during an absence can be reviewed afterwards.

### Success criteria

1. Whichever "problem" or "pending decision" below occurs, the menu bar shows it without a terminal being opened, and keeps showing it until it is resolved.
2. A change of state reaches the screen within 5 seconds (except while the Mac sleeps; the other exceptions are a hanging worker and the time the display is off, detailed design §5.2).
3. An approval does not go through if the runbook or the task's state changed after it was shown.
4. When the worker's state cannot be read, nothing on screen looks normal.
5. Users who actually operate the worker have tried the app, and the display has been revised from their feedback.

## 2. Functional Specification

### Commands / API Surface

A GUI app resident in the menu bar. It has no CLI of its own.

#### Menu bar

- Shows only a state symbol and the number of pending decisions. Task titles, summaries and runbook names are not shown.
- States told apart: normal, running, paused, problem, unreadable (nagent is missing, too old or not answering). They differ in shape, not by color alone.

| Class | Includes |
|---|---|
| Problem | tripped breaker, worker not responding or not running, a failure that used up its attempts, a daily limit reached, missed schedules (those that can go on until the operator acts; architecture §4), a runbook that can never start, a runbook set that does not load |
| Pending decision | tasks waiting for approval, tasks sent back to review, runbooks not confirmed |

What the operator paused or stopped is shown apart from problems. How long past events that do not clear by themselves, such as failures and missed schedules, count as problems is settled in the design.

#### Panel

From top to bottom:

1. **Problems and pending decisions:** what happened, since when, and what to do next.
2. **The one running item:** runbook, task, elapsed time, tokens used against the cap, and the history of tool calls (name, outcome, duration). The worker runs one item at a time. Tool arguments and the model's words are not shown.
3. **Waiting tasks and upcoming schedules,** including held calls from outside.
4. **History:** a day-by-day timeline, showing today by default and going back 30 days. It includes runs with their outcomes and missed schedules with the reasons.

Task titles appear only in the panel. A day with no records left is shown as "no record", distinct from "nothing happened".

#### Actions

| Action | Shown before it runs |
|---|---|
| Approve or reject a task | the task's full text, its inputs, the runbook, the evaluators' verdicts |
| Overrule the evaluators' rejection | the above, plus the rejecting perspective, code and reason, marked as the evaluator model's output, which the task's text can steer |
| Cancel | the task and its current state |
| Retry | the reason for the failure and the number of attempts |
| Pause the worker | that a run in progress continues to its end |
| Resume the worker | when the breaker has tripped, the list of consecutive failures; that resuming also clears the breaker |

- Approving, overruling and resuming ask for confirmation, defaulting to "no". There is no bulk approval.
- Approving and overruling pass nagent the fingerprint of the runbook that was shown. If it differs, nagent refuses and the GUI shows the new content.
- The outcome of an action is what nagent answers. The GUI does not assume success and change the display.
- **Confirming a runbook is not done in the GUI.** nagent restricts it to a terminal so that the runbook's full powers and destinations are read. The GUI shows why the runbook is held and offers `nagent worker runbooks confirm <name>` to copy.

#### Notifications

macOS notifications cover only what nagent does not announce: tasks waiting for approval (including those sent back), runbooks waiting to be confirmed, and a worker that stopped or does not respond.

- nagent already announces the breaker, limits, rejections and failures, so the GUI does not repeat them.
- Notifications carry no task title or text. Events in quick succession are grouped, and the same one is not announced repeatedly.
- Nothing is announced when the operator stopped the worker.
- Notifications can be turned off in the settings.

### Input / Output

- **Input:** calls the installed `nagent` and receives JSON. What is needed is listed under External Dependencies.
- **Output:** actions run through nagent's commands, started with an argument array, never through a shell.
- Files in nagent's state directory are neither read directly nor written.
- Titles, bodies and reasons are treated as text from outside: displayed as characters, never interpreted as links or markup, with control characters made harmless.

### Configuration

In the app's settings window: notifications on or off, launch at login, and the location of `nagent` (when it is not found). The worker's configuration is not changed. No secrets are handled.

### External Dependencies

The app depends on the installed nagent. **nagent does not have the following three yet.** They are raised as issues in nagent's repository, where whether and how to provide them is decided (ADR-025). They are not part of this project's phases.

| Needed | Why |
|---|---|
| Versioned JSON output for the state, ledger, runs and history | `nagent worker status` and `ledger` print prose for people only; parsing it breaks when the wording changes |
| The running item's history of tool calls | the audit log's `tool.call` carries a duration and is written after the call ends; with the audit log off there is none. Whether a call in progress can be shown is not verified |
| Approve and overrule accept the fingerprint of the runbook that was seen, and refuse when it differs | `ledger approve` binds to the runbook on disk when the command runs, so a runbook changed after it was seen can be approved |

While nagent lacks these, the GUI says that nagent needs an update and does not fill the gap by guessing.

## 3. Design Decisions

- **A Swift / SwiftUI menu bar app.** task-clock-gui already reads a resident process's state as JSON from a CLI and acts through that CLI, so the structure can match.
- **nagent is not bundled.** Other GUIs bundle their CLI, but what is watched here is the worker run by the installed nagent. Bundling would let the version inside the GUI drift from the running worker.
- **Internal files are not a contract.** The layout of the state directory is internal to nagent and can change with an update.
- **nagent decides.** The meaning of states, whether an approval is allowed and the arithmetic of limits are not copied into the GUI.
- **Relation to nagent's RFP:** nagent lists a GUI as out of scope. This is a separate app and does not change nagent's scope.
- **Division of work with existing tools:**
  - Cost analysis belongs to gem-usage-lens-gui. This app shows only the daily limits and the tokens of a run.
  - Scheduling arbitrary commands belongs to task-clock / task-clock-gui.
  - Creating, changing and confirming runbooks belongs to nagent's TUI and CLI.

### Out of scope

- nagent sessions in use at a terminal
- Viewing from another machine, or sharing among several people
- Creating or changing runbooks and the worker's configuration
- Confirming runbooks
- Showing conversation content (the model's words, tool arguments)
- Cost analysis, and trends beyond 30 days
- Runtimes other than nagent, such as los

## 4. Development Plan

### Phase 1: Design

Write the architecture, detailed design and development plan in both languages, have an independent pass check them against this RFP, and get them approved. No code before approval. Raise the three dependencies as issues on nagent, and finalize the detailed design once the shape of the JSON is settled.

### Phase 2: Display and awareness

- The menu bar state and count, the panel's four sections, and the unreadable state.
- Tests: state classification and JSON decoding are pure functions, tested with synthetic JSON for every problem and pending decision, missing fields, unknown values and an old nagent.
- Done when: with runbooks running on a real worker, success criteria 1 (display), 2 and 4 are met.

### Phase 3: Actions and notifications

- Actions, confirmations, the fingerprint check and notifications.
- Tests: each action's arguments, the display on refusal, a runbook changed after it was shown, and duplicate and grouped notifications.
- Done when: success criterion 3 is met.

### Phase 4: Trial, documentation, release

- Have users who actually operate the worker try it, and revise the display. What is learned is recorded without the content of their cases or environments.
- Prepare README, CHANGELOG and AGENTS.md under the organization's rules, sign and notarize, and distribute as a cask in the organization's tap.
- Done when: success criterion 5 is met and every step of the organization's release procedure passes.

Phases 2 and 3 can be reviewed independently. After Phase 2 the app is usable for display only.

## 5. Required API Scopes / Permissions

- External services: None.
- macOS: permission for notifications. When the runbook set declares the documents folder or the like, macOS asks for permission to use those files in this app's name, because nagent checks them. Launch at login is registered only when the user turns it on.
- nagent runs with the permissions of the user running the app. There is no elevation.

## 6. Series Placement

Series: util-series
Reason: the menu bar GUIs that show the state of resident tools (task-clock-gui, active-lens-gui, gem-usage-lens-gui) are in util-series.

## 7. External Platform Constraints

- macOS 14 or later on Apple silicon only. nagent itself runs only on macOS on Apple silicon.
- No network communication.
- The worker runs only while the user is logged in. While the Mac sleeps, neither the worker nor the GUI advances.
- How far back the history goes follows nagent's retention: run records for 30 days (up to 2,000 runs or 1 GiB), finished ledger entries for 90 days (up to 5,000). The timeline of events is in the audit log and is not kept when that is off.
- Notifications can be hidden by a Focus mode or the user's settings. The menu bar display is what awareness relies on.

---

## Discussion Log

1. **Origin (2026-12-23).** The user proposed a support tool that visualizes, in a GUI and in real time, the status of nagent's autonomous runs and the progress of its tasks.
2. **Investigation.** Most of the material was already in the worker's records. There was no machine-readable output, only prose. The worker on the Mac used for the work had no runbooks, so there was nothing to show.
3. **User.** The user decided that the reference is not their own use but people already operating the worker in another environment, each watching on the same Mac. The user answered on their behalf, so Phase 4 includes a trial.
4. **Subject.** The worker only; sessions in use at a terminal were left out. los is not covered because its form is not settled.
5. **Troubles.** All four — problems, current activity, pending decisions and review — are covered. The user decided that the first version puts problems and pending decisions first.
6. **Actions.** The first proposal was display only. The user chose approval from the GUI, and added cancel and retry, pause and resume, and overruling the evaluators. Leaving overruling out was recommended, because nagent keeps that command out of its notifications; the user decided to include it. Showing the reasons for the rejection and defaulting to "no" are the safeguards.
7. **Confirming runbooks.** Left out of the GUI, because nagent restricts it to a terminal by a design decision.
8. **Checking what was approved.** The code showed that an approval binds to the runbook at the time the command runs, so checking the version that was seen was added to the dependencies on nagent.
9. **Titles.** They can contain case names and the like, so they appear only in the panel.
10. **Current activity.** Of three options — an overview, the history of tool calls, and the conversation itself — the history of tool calls was chosen.
11. **Notifications.** Relying on the menu bar alone was recommended; the user chose notifications from the GUI as well. They were limited to three kinds that do not overlap with nagent's.
12. **Review.** Seven days was proposed; the user chose 30.
13. **Name.** `nagent-gui` could be taken for a GUI that operates all of nagent, and `worker-lens` does not say that it belongs to nagent, so the name is `nagent-worker-gui`.
14. **Change after approval (2026-12-23).** Missed schedules are divided by reason, and those caused by sleep and the like no longer count as problems: they happen as a matter of course and the worker catches up once afterwards. Decided by the user.
15. **Changes made with the approval of the design (2026-12-23).** Success criterion 2 got two exceptions, and permission to use files was added to the required permissions. The user decided this.
