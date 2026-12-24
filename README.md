# nagent-worker-gui

[日本語](README.ja.md)

A macOS menu bar app that shows what the autonomous worker of
[nagent](https://github.com/nlink-jp/nagent) is doing, and above all what is
wrong and what waits for your decision.

> macOS releases are **Developer ID signed and Apple-notarized** (stapled). They
> launch without Gatekeeper prompts and work offline.

## Installation

```bash
brew install --cask nlink-jp/tap/nagent-worker-gui
```

Or take the zip from
[GitHub Releases](https://github.com/nlink-jp/nagent-worker-gui/releases), unpack
it and move `NagentWorker.app` to Applications.

Open it on the Mac where the worker runs. It has no Dock icon; its symbol
appears in the menu bar. To have it always there, switch on launch at login in
the settings (the gear in the panel).

### Requirements

- macOS 14 or later on Apple silicon
- nagent v0.20.0 or later, installed. It is looked for at
  `/opt/homebrew/bin/nagent` and `/usr/local/bin/nagent`; another place can be
  chosen in the settings.

nagent is not bundled: the app asks the one whose worker is running. It reads
none of nagent's files and opens no network connection.

## What it shows

**In the menu bar:** one symbol for the state, and the number of decisions that
wait for you. No task title or runbook name appears there.

| Symbol | State |
|---|---|
| Check mark in a circle | Normal |
| Play | Running |
| Pause | You paused or stopped the worker, or it is not registered |
| Filled triangle | Problem |
| Question mark | The state, or a part of it, cannot be read. It is never shown as normal |

A "?" beside the symbol means that the number is not known.

**In the panel:**

1. Problems and decisions: what happened, since when, what to do next. A
   failure or a missed schedule stays until you acknowledge it.
2. The running item: runbook, task, elapsed time, tokens, and its tool calls
   (name, result, duration). Arguments and what the model says are not shown.
3. Waiting tasks, next schedules, and today's use against the limits.
4. The history, day by day, 30 days back. A day without a record says so; it is
   not shown as a day on which nothing happened.

## What you can do

A click on a task opens it whole: the text, its inputs, the evaluators'
verdicts, the runbook, and where its models send data.

- **Approve, or overrule** the evaluators' rejection. The app asks once more,
  and "Don't" is the default. Before sending it reads the task again, and nagent
  checks that the runbook is the one you saw. If anything changed, nothing is
  approved and you see what it is now.
- **Reject, cancel, retry** a task.
- **Pause and resume** the worker. Resuming also clears the breaker, and shows
  you the failures first.

An action is sent once. When no answer comes within a minute, the app says that
it does not know whether it went through, and does not send it again. Confirming
a runbook stays in the terminal; the app copies the command for you.

**Invisible characters.** Characters that cannot be seen are shown as
`⟨U+202E⟩`. The variant selectors that names written in kanji use stay, and the
app says how many there are, because a text only the model can read could be
hidden in them.

## Notifications

Only for what nagent does not notify of: tasks that wait for approval, runbooks
that wait to be confirmed, and a worker that has been down for a minute. They
hold set phrases and numbers, never a title or a name. They can be switched off
in the settings.

## Permission dialogs

macOS asks once whether NagentWorker may send notifications.

If your runbooks declare directories such as your documents folder, macOS may
ask for access in the name of NagentWorker: nagent, called by the app, checks
those directories.

## Limits

- A change shows within 5 seconds. A worker that hangs takes up to 15, because
  nagent waits 10 seconds before it says so, and so does any change while the
  display is off.
- With nagent's audit log switched off, there is no history, and missed
  schedules are not known.
- Failures and missed schedules from before the first launch are not shown as
  problems. They are in the history and in `nagent worker ledger`.

## Building

```bash
make build-app      # dist/NagentWorker.app
make test
make contract-test  # against the installed nagent, on a home of its own
```

## Documentation

- [Architecture](docs/en/architecture.md) and [detailed design](docs/en/design.md)
- [Requirements](docs/en/nagent-worker-gui-rfp.md)
- What was checked on a real Mac, and what was not:
  [display](docs/en/phase2-verification.md),
  [actions and notifications](docs/en/phase3-verification.md)

## License

MIT. See [LICENSE](LICENSE).
