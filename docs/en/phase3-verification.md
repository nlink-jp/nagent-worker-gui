# Record of the checks on a real machine: Phase 3 (actions and notifications)

> Date: 2026-12-23
> Subject: step 3.4 of the development plan, §4

## How it was checked

A `DEBUG` build acted on the same sample worker as in Phase 2. Instead of the buttons on the screen, a debug entry called the same code. A small stand-in between the app and nagent recorded what was sent, and changed the runbook on the way, gave no answer, or delayed it.

## Actions

| What was done | What was sent | Result |
|---|---|---|
| Approve | `approve <id> --expect <fingerprint>` once | Accepted, and it ran |
| "Don't" at the confirmation | Nothing | Still under review |
| Overrule | `approve <id> --overrule --expect <fingerprint>` once | Accepted, and it ran |
| Reject, cancel, retry | Each once | Accepted |
| Pause, resume | Each once | The desired state changed |
| The runbook changes while the confirmation is shown | Nothing | "It changed after you saw it, and nothing was sent". Still under review |
| The runbook changes after the last read before sending | Once | nagent refused; "the task was not approved". Still under review |
| nagent gives no answer | Once | After 60 seconds, "it is not known whether it went through". Not sent again |
| Quitting while it is being sent | Once | The app waited for the answer and then quit. The approval went through |
| A body with 2 invisible characters | — | "2 invisible characters" under the heading of the full text and in the confirmation |

## Notifications

- Tasks to approve: decided on once, when the first ledger was read after launch.
- A worker that is down: decided on 60.9 seconds after its process was killed.

## Independent check

The implementation was checked once against §2 to §9 of the design, with 13 findings. The three that mattered most, all corrected:

- Before the ledger's list had been read, the state was "normal" and the panel said "None" although the number was 1. It is now "partly unreadable".
- The answer to an operation did not say which task it was about. It now names the task, and a click opens it.
- A worker that the operator had paused and that then hung was notified of as down. It no longer is.

That what was seen is what is compared is held by the tests of the flow (`AppTests`).

The corrections were checked once, too, and had brought in two defects. A quick second click on "Retry" also pressed "Cancel task", which had taken its place, and an operation's answer vanished when the entry could not be read again. Both are corrected. The first is held by `AppTests`.

## Checked by hand by the user

Two things were found in the release build and corrected.

- A press on the icon of an open panel closed it for a moment and opened it again. It is now told from a click outside by its place and time. The user checked in the corrected build that it stays closed, and saw no problem after a click inside the panel either. A later correction, that a right click closes it too, has not been checked on the machine yet.
- After going back some days, today could only be reached by pressing again and again. There is a "Today" button now.

## Not checked yet

- That a notification appears on the screen, and that a click on it opens the panel. The permission dialog appeared in the release build, and the user could allow it. The settings page's "macOS does not allow it" was checked, too.
- The notification of runbooks to confirm (its decision was checked by the tests).
- Pressing the buttons by hand, and Return and Esc at the confirmation.
