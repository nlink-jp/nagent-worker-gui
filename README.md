# nagent-worker-gui

[日本語](README.ja.md)

A macOS menu bar app that shows what the autonomous worker of
[nagent](https://github.com/nlink-jp/nagent) is doing, and above all what is
wrong and what waits for your decision.

> Under development. This version shows; it does not act or notify yet.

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

## Requirements

- macOS 14 or later on Apple silicon
- nagent v0.20.0 or later, installed. It is looked for at
  `/opt/homebrew/bin/nagent` and `/usr/local/bin/nagent`; another place can be
  chosen in the settings.

nagent is not bundled: the app asks the one whose worker is running. It reads
none of nagent's files and opens no network connection.

### Permission dialogs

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

## License

MIT. See [LICENSE](LICENSE).
