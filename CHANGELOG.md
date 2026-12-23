# Changelog

Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) +
[Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added

- A menu bar app that shows the state of nagent's worker: one symbol for its
  state and the number of decisions that wait for you, and a panel with the
  problems and decisions, the running item with its tool calls, the waiting
  tasks and next schedules, and the history of the last 30 days.
- Failures and missed schedules stay a problem until you acknowledge them.
- Requires nagent v0.20.0 or later, already installed. Display only: the
  actions and the notifications are not there yet.
