# nagent-worker-gui Development Plan

> Status: Approved (2026-12-23)
> Requirements: [RFP](nagent-worker-gui-rfp.md). Design: [architecture](architecture.md), [detailed design](design.md)

[日本語](../ja/development-plan.ja.md) (canonical)

## 1. How the work proceeds

- A phase does not start until the one before it is finished. One row within a phase is roughly one commit.
- The implementation follows the detailed design. When behaviour turns out to be needed that the design does not have, the design documents are changed and approved first.
- Tests that use an LLM run on a local model. No paid model is used.
- There is one release, at the end of Phase 4.

## 2. Phase 1: Design

| Item | Status |
|---|---|
| RFP | approved (2026-12-23) |
| The three dependencies on nagent | met by nagent v0.20.0 (2026-12-23) |
| Architecture, detailed design, development plan (Japanese and English) | written; the findings of the verification are included |
| One independent verification against the RFP, and triage of its findings | done (2026-12-23; 3 high, 9 medium and 7 low, all taken up) |
| The user's approval | given (2026-12-23) |

**Done when:** the three documents are approved and every question in §11 of the detailed design is decided. No code is written before that.

## 3. Phase 2: Display and noticing

| # | What is made | Finished when |
|---|---|---|
| 2.1 | Scaffold: package, Makefile, `Info.plist`, signing scripts, `AGENTS.md`, `CLAUDE.md`, README, CHANGELOG, LICENSE | `make test` and `make build-app` pass; `verify-release` includes the check of the linked SDK |
| 2.2 | Contract and sample answers | the contract tests of §10.2 of the detailed design pass |
| 2.3 | Client | the tests of §10.3 pass; `make contract-test` reads the four answers of the real nagent |
| 2.4 | Assessment and acknowledgements | every row of the tables in §4 and the "never looks normal" test pass |
| 2.5 | Monitor | the tests of the order of reads pass |
| 2.6 | Neutralizing, wording, rows of the history | their tests pass; every known code has wording |
| 2.7 | Menu bar and panel, the guard against running twice, settings (nagent's place, launch at login) | the four sections, the unreadable display and resizing are checked on a real machine |
| 2.8 | Checks on a real machine | the conditions below |

**Done when** the following is checked and recorded with a worker running on a separate state directory:

- Each kind of problem and pending decision in the RFP is caused once, shows in the menu bar, and stays until resolved or acknowledged (success criterion 1). Those that cannot be caused on a real machine are checked with synthetic answers, and it is written down which they are.
- The time from a change to its display is measured and is within 5 seconds (success criterion 2, except for a hanging worker).
- Removing nagent, making it old, or stopping it never gives a display that looks normal (success criterion 4).
- It runs for 8 hours, and the CPU time and memory growth of the GUI and of the nagent processes it starts are recorded, with how far the reads drift from their interval.

## 4. Phase 3: Actions and notifications

| # | What is made | Finished when |
|---|---|---|
| 3.1 | The plan of an action (what to show, fields to compare, arguments, reading the answer) | the action tests of §10.2 pass |
| 3.2 | Detail and confirmation pages, sending | the seven actions work on a real machine |
| 3.3 | The plan of notifications and sending them, switching them on and off | the notifier tests of §10.2 pass; the signed app shows all three kinds |
| 3.4 | Checks on a real machine | the conditions below |

**Done when:**

- Changing the runbook after its detail was opened makes the approval fail, leaves the ledger unchanged and shows the new content (success criterion 3). Both ways are checked: stopped by the read right before sending, and stopped by nagent's `--expect`.
- On a timeout, nothing is sent again and "not known" is shown.
- One independent verification of the implementation against the detailed design is done, and one of the corrections that follow.

## 5. Phase 4: Trial, documents, release

| # | What is done | Finished when |
|---|---|---|
| 4.1 | Hand over a trial version | a signed and notarized version is given to a user who operates a worker |
| 4.2 | Correct it by the results of the trial | the findings are triaged and the display is revised (success criterion 5). Nothing about the content of their work or environment is recorded |
| 4.3 | Finish the documents | the README (Japanese and English) covers the required version of nagent, the permission dialogs, notifications and the remaining limits |
| 4.4 | Integrate into util-series and release | the organization's release procedure passes in full; it is distributed as a cask in the organization's own tap |

**What the trial checks:** whether problems and pending decisions were noticed; whether it alerts too much or misses something; whether the audit log is on; the size of the ledger and the time answers take; whether reading the runbook set brought up a permission dialog.

**Result (2026-12-24):** the size of the ledger and the time an answer takes were checked on a trial user's Mac. No findings on using the app have arrived yet, and v0.1.0 is released on the operator's decision. Success criterion 5 is not met. Findings that arrive are taken up in the next version.

## 6. Risks

| Risk | Provision |
|---|---|
| The worker on the development Mac has no runbooks, so real use cannot be fully reproduced | checked in the Phase 4 trial; each kind of situation is made on a separate state directory |
| A new version of nagent changes its answers | the promise of `schema`, and `make contract-test` |
| Reading the runbook set brings up a permission dialog | it is read right after launch (§5.4 of the detailed design); Phase 2 checks it with a runbook that declares the documents folder |
| Calling every 3 seconds costs battery | judged from the 8-hour measurement in Phase 2; a change of the interval changes the design together with success criterion 2 |
