# Changelog

Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) +
[Semantic Versioning](https://semver.org/).

## [0.1.0] - 2026-12-24

### Added

- A menu bar app that shows the state of nagent's worker: one symbol for its
  state and the number of decisions that wait for you, and a panel with the
  problems and decisions, the running item with its tool calls, the waiting
  tasks and next schedules, and the history of the last 30 days.
- Failures and missed schedules stay a problem until you acknowledge them.
- Approve, overrule, reject, cancel, retry, pause and resume. What you saw is
  compared with what is there before anything is sent, and an approval holds
  only for the runbook you saw.
- Notifications for tasks to approve, runbooks to confirm, and a worker that is
  down.
- A warning that counts the invisible characters left in a text from outside.
- Requires nagent v0.20.0 or later, already installed.
