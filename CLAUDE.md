# CLAUDE.md — nagent-worker-gui (NagentWorker)

Org rules: nlink-jp/.github `CONVENTIONS.md`. The canonical spec is
`docs/ja/nagent-worker-gui-rfp.ja.md`; the approved design (`architecture`,
`design`, `development-plan`) says how it is built. Behaviour outside the design
is a design change, raised with the operator before any code (ADR-029).

## Invariants

- **nagent decides, the app shows.** No limit, permission or state is computed
  again here. Only the JSON of `nagent worker … --json` and exit codes are read,
  never nagent's files or its prose.
- **What cannot be read never looks normal.** A missing field is "not known",
  never 0 or empty. `neverLooksNormalWhenSomethingIsMissing` holds this.
- **Every judgment is in `NagentWorkerCore`**, which touches no clock, file or
  process. The time is an argument.
- **Text from outside is `ForeignText`.** The only way to a string is its
  neutralizing. Never add another, and never draw it with formatting.
- **Never bundle nagent**, and never look for it through `PATH`.
- **No `NAGENT_` variable reaches nagent**, except in a DEBUG build's test home.
- Never call `pause`, `resume` or `stop` in a test: they reach the Mac's own
  registered worker even with another state directory.

## Build & test

- `make build-app`, `make test`, `make contract-test`. Never plain `swift build`
  for something to be shipped: `make` pins the linked SDK.
- The Japanese documents are canonical; the English ones change in the same commit.
