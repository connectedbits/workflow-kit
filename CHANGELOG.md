# Changelog

All notable changes to the `feel`, `dmn` and `bpmn` gems are documented here.
The three gems are released together and share a version number unless noted.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.1.0] - 2026-12-07

### Added

- BPMN: restores execution states saved by bpmn 2.0, so an app can roll
  back from 2.x to 1.x. A 2.x state comes back as 1.x would have saved it,
  its typed variables as 1.x's plain JSON (a date as `"2030-01-02"`, a
  decimal as `"19.99"`, a duration as seconds). An instance 1.x can't run as
  2.x meant (one with an incident, a multi-instance activity, a signal, a
  repeating timer, compensation or a receive, send or manual task) raises
  `BPMN::ExecutionError` saying why, and its saved state is left for 2.x to
  take up again. Deploy this before 2.0, so a rollback lands on it.

## [1.0.1] - 2026-12-07

### Fixed

- BPMN: a step no longer searches its siblings for a boundary event's
  host when it has none. As an instance's history grew, every step cost
  more: a loop of 400 steps took 24 s, and now takes 0.2 s.
- BPMN: starting a process no longer requires `Time.zone` to be set.

## [1.0.0] - 2026-12-07

The same code as 0.5.0, declared stable. Upgrading from 0.5.0 needs no
changes, and an execution state saved by 0.5.0 restores in 1.0.0 as it was.

### Changed

- Each gem requires the next at `~> 1.0` (`bpmn` needs `dmn`, `dmn` needs
  `feel`) instead of `>= 0.5.0`, so a 1.x install never loads a 2.x gem.

### Fixed

- `feel` and `dmn` ship their MIT-LICENSE, as `bpmn` did.
- Each gem's source code link points at its own directory, at the tag it
  was released from. `dmn`'s pointed at `feel`.

## [0.5.0] - 2026-05-13

### Added

- FEEL: support for the input placeholder (`?`) in unary tests, so DMN decision
  table input entries can reference the input value (e.g. `? > 10`).
- BPMN: `ItemDefinition` elements are parsed and exposed on `Definitions`.

## [0.4.1] - 2026-04-29

### Added

- DMN: a clear error when a decision table has an empty input expression.

### Fixed

- FEEL: `valid?` now returns `false` for invalid `LiteralExpression` and
  `UnaryTests` instead of raising.

## [0.4.0] - 2026-03-16

### Added

- BPMN: escalation events.
- BPMN: timed boundary events, with a cleaner API for finding the next timer
  expiry that searches all child executions recursively.
- FEEL: property access on date, time, date and time, duration and context values.
- FEEL: `@` literals (e.g. `@"2026-01-01"`).

### Changed

- BPMN: expressions without a leading `=` are now treated as static values rather
  than evaluated, matching Camunda's behavior. This applies to conditions,
  script tasks and called element process ids. Prefix with `=` to evaluate.
- FEEL: arithmetic now follows standard order of operations, and `+`, `-`, `*`
  and `/` are left associative.

### Fixed

- FEEL: `null` operands in arithmetic, negation, comparisons and unary tests
  are handled per the spec.
- FEEL: `nil` expressions are handled safely.
- FEEL: properties with falsey values are read correctly.

## [0.3.1] - 2026-02-06

### Changed

- Require `treetop` >= 1.6.14.

## [0.3.0] - 2026-02-05

### Added

- BPMN: tasks can be repeated.
- BPMN: a way to look up all children of an execution by step id.

### Changed

- DMN no longer depends on `treetop` directly.
- The `treetop` dependency is relaxed.
- Tested against the latest Ruby and Rails versions.

### Fixed

- FEEL: superclass mismatch error when loading the parser.

## [0.2.1] - 2026-01-23

Released for `bpmn` on 2026-01-23 and for `feel` on 2026-02-02. `dmn` stayed
at 0.2.0.

### Added

- FEEL: `LiteralExpression` always returns its named variables and functions.

### Fixed

- BPMN: stop using the deprecated `ActiveSupport::Configurable`.

## [0.2.0] - 2025-07-09

Released for `dmn` and `bpmn` on 2025-07-09, and for `feel`, from the same
code, on 2025-11-09.

### Added

- FEEL: escaping of variable names and context keys with backticks.

## [0.1.1] - 2025-06-27

### Fixed

- Compatibility with Rails 7.0 and earlier.
- Tests compatible with Rails 6.0.
- Project URLs in gemspecs.

## [0.1.0] - 2025-06-26

### Changed

- Support Ruby 3.0 and later.
- Support Rails 6.0 and later.

## [0.0.4] - 2025-04-02

### Changed

- FEEL moved into its own gem.
- Documentation and README cleanup.

### Fixed

- FEEL: newlines in strings.

## [0.0.3] - 2025-03-03

### Changed

- Gems adopt the `BPMN` and `DMN` namespaces.
- Removed unused dependencies.

### Fixed

- DMN: missing dependency.
- Lock `treetop` version to avoid parser superclass errors.
- Silence `ostruct` warning on newer Ruby.

## [0.0.2] - 2024-12-31

### Added

- BPMN, DMN and FEEL combined into one repository as separate gems.

## [0.0.1] - 2024-12-30

Initial release.

[1.1.0]: https://github.com/connectedbits/workflow-kit/compare/v1.0.1...v1.1.0
[1.0.1]: https://github.com/connectedbits/workflow-kit/compare/v1.0.0...v1.0.1
[1.0.0]: https://github.com/connectedbits/workflow-kit/compare/v0.5.0...v1.0.0
[0.5.0]: https://github.com/connectedbits/workflow-kit/compare/v0.4.1...v0.5.0
[0.4.1]: https://github.com/connectedbits/workflow-kit/compare/v0.4.0...v0.4.1
[0.4.0]: https://github.com/connectedbits/workflow-kit/compare/v0.3.1...v0.4.0
[0.3.1]: https://github.com/connectedbits/workflow-kit/compare/v0.3.0...v0.3.1
[0.3.0]: https://github.com/connectedbits/workflow-kit/compare/v0.2.1...v0.3.0
[0.2.1]: https://github.com/connectedbits/workflow-kit/compare/v0.2.0...v0.2.1
[0.2.0]: https://github.com/connectedbits/workflow-kit/compare/v0.1.1...v0.2.0
[0.1.1]: https://github.com/connectedbits/workflow-kit/compare/v0.1.0...v0.1.1
[0.1.0]: https://github.com/connectedbits/workflow-kit/compare/v0.0.4...v0.1.0
[0.0.4]: https://github.com/connectedbits/workflow-kit/compare/v0.0.3...v0.0.4
[0.0.3]: https://github.com/connectedbits/workflow-kit/compare/v0.0.2...v0.0.3
[0.0.2]: https://github.com/connectedbits/workflow-kit/compare/v0.0.1...v0.0.2
[0.0.1]: https://github.com/connectedbits/workflow-kit/releases/tag/v0.0.1
