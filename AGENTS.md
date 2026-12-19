# Working on fluxd-rattle

Read [the plan](docs/PLAN.md) and [measurement protocol](docs/BENCHMARKS.md). Keep the status in the README accurate. Avoid em dashes in prose.

* Write the daemon and its executable tests in Rattle. Use AnTT for contracts and proofs. Use the pinned toolchain's `skills/rattle/SKILL.md` and `skills/antt/SKILL.md` before editing those languages. Look up real APIs in its library and examples.
* Use proved Bazel targets. No foreign libraries, extra axioms, proof holes, unchecked consensus paths, external database, wallet or private keys. A missing verifier or storage error must prevent publication. Distinguish unsupported data and temporary failure from consensus rejection.
* Use the pinned references offline. Never open an existing node's database for writing, modify sibling projects, log credentials or use a live wallet. Use disposable directories and local fixtures for tests.
* In parallel work, own a distinct package and its tests. Coordinate public interfaces first. The integrator owns root build files, shared configuration, CLI wiring and whole-project runs. Keep one compiler bootstrap. Never rerun it over an active build. Do not stage generated tools, reference exports, raw node data or machine-specific logs.
* Run focused tests, the relevant proof targets and integration checks. Record exact commands and failures. Label source review, target analysis, compilation, proof checking, tests and real sync separately. Report any step that could not run.
