# AGENTS.md — nagent-worker-gui

## Summary

macOS menu bar front end for nagent's autonomous worker: what is wrong, what
waits for a decision, what is running, what happened. It calls the installed
`nagent worker … --json` (v0.20.0 or later) and holds no state of nagent.

- App `NagentWorker`, bundle ID `jp.nlink.nagent-worker-gui`; util-series
- Swift Package (tools 6.0), macOS 14+, arm64, no dependencies
- What was checked on a real Mac and what was not: `docs/ja/phase2-verification.ja.md`,
  `phase3-verification.ja.md`
- Do not rebuild `dist/` while the app runs from it; pass another `DIST_DIR`

## Build / test

```bash
make build-app                # signed dist/NagentWorker.app
make build-app CONFIG=debug   # accepts the two variables below
make test
make contract-test            # needs nagent; its own home under .build/
```

A DEBUG build reads `NAGENT_WORKER_GUI_HOME` and `NAGENT_WORKER_GUI_STATE_DIR`
and gives them to nagent as `HOME` and `NAGENT_STATE_DIR`. Prefer the home alone:
a run's child does not inherit the state directory.

With `NAGENT_WORKER_GUI_TRACE=<directory>` a DEBUG build writes each change of
the menu bar with its time to `trace.log` there; `SIGUSR1` opens the panel and
writes `panel.png` (after pressing the button that the file `press` names:
`entry <id>`, `approve`, `confirm`, `back`, `worker`, `settings`, `quit` …), `SIGUSR2` acknowledges every past event (`DebugAid.swift`).

## Structure

```
Sources/NagentWorkerCore/   pure: judged and tested here
  Contract.swift            the JSON's types; what is required
  Timestamp.swift           RFC 3339 both ways
  ForeignText.swift         text from outside, neutralized
  Invocation.swift          arguments, limits, kinds of failure, finding nagent
  Assessment.swift          the one state, problems, decisions, notes
  Acknowledgement.swift     acknowledged past events
  ReadPlan.swift            what to read next; the timings
  Timeline.swift            rows of a day's history
  Wording.swift             every word shown, Japanese and English
  Symbols.swift             every SF Symbol
  Action.swift              what is offered, compared, sent; how answers read
  Notifier.swift            what to notify of, and when
  WordingActions.swift      the words of the two above
Sources/NagentClient/       starts nagent within limits of time and size
Sources/nagent-worker-gui/  the app: clock, storage, drawing
Tests/AppTests/             the flow of an action, against a script for nagent
Tests/…/Fixtures/           real answers of nagent v0.20.0
```

## Gotchas

- **A task that a call or a schedule put in has no title** (`title` is null).
- **`worker run` refuses to start while a worker is registered with launchd**,
  whatever the state directory. To try the app against a busy worker, build a
  copy of nagent whose `/bin/launchctl` is a stand-in (Fixtures/README.md).
- **nagent's ledger has a mark that only nagent moves.** An entry written into
  its directory by hand is not seen until something else changes.
- **Killing the app while macOS asks for notifications denies them for good**
  for that bundle ID. For checks, use a copy with another ID, signed again.
- **A press on the status item can reach the global mouse monitor first**, as a
  click in another app; `event.window` does not tell. See `ClickAway`.
- A dialog opened inside a block of the main queue holds back every other
  block; a button's action does not run in one.
- `#expect` takes no mutating call: the tests hold the plans in a box.
- nagent refuses a runbook set under `/tmp`, so the contract test's home is
  under `.build/`.
- Never build a panel on `MenuBarExtra`, and see task-clock-gui's AGENTS.md for
  the traps of `NSPanel` before changing `AppController`.
