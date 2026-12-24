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

## Measured over a long run

The measurement fell into two parts. The second was made with the release build that has the operations and notifications (`01b906a`).

| What | How long | Result |
|---|---|---|
| The app's memory (release build) | 8 hours, 481 samples, one a minute | 26 MB in the first sample, 25 MB in all the others. It does not grow |
| The app's CPU time (release build) | the same 8 hours | 9.5 s (about 0.03% of one core). The display was off for about 7 hours 20 minutes of it |
| CPU time of 900 reads (`DEBUG` build) | 45 minutes, the display on for nearly all of it | 4.1 s in the app (about 0.15%), 69.8 s in the nagent it starts (about 2.6%) |
| The reading interval (`DEBUG` build) | the same 45 minutes | median 3.002 s, 99% within 3.004 s. One was 15.0 s, in the 18 seconds the display was off |

nagent's CPU time was not recorded in the eight hours. The 45 minutes were meant to be eight hours, but the app was ended. In them the memory rose once, from 13 MB to 31 MB, and stayed there. The cause was not looked into. Nothing grew in the release build's eight hours.

**Once on a trial user's Mac:** with 265 tasks in the ledger, `nagent worker status --json` answered in 0.062 s. It took 0.04 s of CPU time, which at one call every 3 seconds is about 1.3% of one core for this command alone. The app makes other reads too. This was a single measurement, and the versions of the app and nagent and the kind of Mac were not recorded.

## Not checked yet

- Use by hand: opening from the menu bar, closing by a click outside, Esc, resizing, the settings page, "Copy command", launch at login. The panel's content was looked at in pictures that the `DEBUG` build wrote of itself.
- The dark appearance and VoiceOver. The English wording was looked at in such a picture.
- Waking from sleep, an upgrade through Homebrew.
