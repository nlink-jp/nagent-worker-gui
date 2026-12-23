# Record of the checks on a real machine: Phase 2 (display)

> Date: 2026-12-23
> Subject: step 2.8 of the development plan, §3

## How it was checked

- A worker of nagent v0.20.0 on a home of its own ran runbooks with a local model, and a `DEBUG` build watched it. The Mac's own worker was not touched.
- That nagent was built from the version's source with one change: it called a stand-in for `launchctl` (detailed design §10.5). A worker registered with launchd that went down was produced by the stand-in answering "registered, no process".
- "Until shown" is the time at which the app redrew the menu bar, less the time of the change. The time of the change is that of nagent's event where there is one, and otherwise the time at which the action was started.

## Results

| What was caused | What was shown | Until shown |
|---|---|---|
| Pause, resume | Stopped → normal | 0.2 s, 1.1 s |
| A runbook runs | Running | 0.8–1.8 s |
| A runbook changes (becomes unconfirmed) | One more decision waits | 3.0 s |
| A mistake in the runbook set (reload fails), corrected | Problem, gone | 2.9 s, 2.9 s |
| The day's limit of runs, raised | Problem, gone | 3.0 s, 3.0 s |
| A runbook that never starts for its budget, corrected | Problem, gone | 3.0 s, 2.9 s |
| A run fails with no attempt left (3 times) | Problem, until acknowledged | 0.9–1.9 s |
| The breaker after repeated failures, resumed | Problem, gone | 3.9 s, 0.8 s |
| The worker's process goes down, starts | Problem with the number "?", normal | 2.9 s, 2.9 s |
| The worker hangs, goes on | Problem with the number "?", gone | 12.0 s (an exception), 3.0 s |
| nagent is not there | Cannot be read | 2.8 s |
| nagent is old (a stand-in that says v0.19.0) | Cannot be read | 2.7 s |
| nagent does not answer (a stand-in) | Cannot be read | 4.4 s |
| nagent answers in another form (a stand-in) | Cannot be read | 2.5 s |
| A schedule is missed (worker down for 2 minutes) | Problem, until acknowledged | 1.1 s |
| A discovery submits a task, which passes evaluation and waits for approval | 1 decision waits | 1.5 s (from the end of the evaluation) |

- The 12.0 s of the hanging worker is within the exception the operator decided on (14.4 s at most).
- With nagent removed, old, stopped or answering something else, the state was never shown as normal.
- A second launch ended with a notice and exit code 0.

## Checked with made-up answers only

The other kinds of problems and decisions were checked by the tests of the judgment (`AssessmentTests`). They were not caused on a real machine.

- Problems: `breaker_unreadable`, `confirmations_unreadable`, `runbook_held`, `count_unreadable`, `set_not_in_use`, `schedule_not_kept`, `schedule_state_not_saved`, `clock_behind`, `desired_unreadable`, `binary_missing`, `configuration_not_loaded`, `evaluation_held`, `evaluation_not_started`, `ledger_unreadable`
- Decisions: `restart_needed`, `entries_not_evaluated`

All of them are shown by nagent's `level`, so they take the same path through the judgment as those that were caused.

## Not checked yet

- The eight-hour measurement (CPU time, growth of memory, drift of the reading interval). Right after the start, one read every 3 seconds used about 0.002 s of CPU time in the app and about 0.055 s in nagent, and the app's memory was 14 MB.
- Use by hand: opening from the menu bar, closing by a click outside, Esc, resizing, the settings page, "Copy command", launch at login. The panel's content was looked at in pictures that the `DEBUG` build wrote of itself.
- The dark appearance and VoiceOver. The English wording was looked at in such a picture.
- Waking from sleep, the interval while the display is off, an upgrade through Homebrew.
