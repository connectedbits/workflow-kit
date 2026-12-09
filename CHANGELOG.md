# Changelog

All notable changes to the `feel`, `dmn` and `bpmn` gems are documented here.
The three gems are released together and share a version number unless noted.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [2.1.0] - 2026-12-09

Only `bpmn` changed: `feel` and `dmn` 2.1.0 are 2.0.0 again, released to
keep the three versions together.

### Added

- BPMN: A service throws a BPMN error, as a Zeebe job worker does, by
  raising `BPMN::ServiceError.new(code, message, variables:)`. It goes by
  its code to the nearest catcher around the task, without retries, and
  its variables go to the catch event. One nothing catches raises an
  incident on the task with its message; resolving it runs the service
  again.
- BPMN: A user task gives the form it names however the model names it:
  `form_id` (with `form_binding_type` and `form_version_tag`) and
  `external_reference`, as well as `form_key`.
- BPMN: `execution.print` shows each step's name after its id
  (`1 UserTask IntroduceYourself "Introduce Yourself": waiting`), unless it
  has none or it's the id again.
- BPMN: Link events, as in Zeebe: a link throw event goes on at the link
  catch event of the same name in its scope. Loading checks that each
  link has one, where 2.0 refused a model with a link event.
- BPMN: A Camunda user task's priority (`zeebe:priorityDefinition`), as
  Zeebe gives it: a whole number from 0 to 100, static or an expression,
  evaluated when the task activates; 50 when the model gives none. One
  out of range raises an incident.
- BPMN: `throw_error` takes a `message:`, which an incident for an error
  nothing catches carries, as `"error_message"`.

### Fixed

- BPMN: A call activity calling a process that isn't executable
  (`isExecutable="false"`), or a subprocess in one, raises an incident, as
  for a process that isn't there: Zeebe doesn't deploy one, and loading
  didn't check its FEEL or elements, which could then fail partway.
- BPMN: An input mapping's source reading a name an earlier input set a
  path into (`order` after `order.id`) sees the scope's value with those
  keys over it, as in Zeebe 8.10, where it saw only the keys set.

## [2.0.0] - 2026-12-08

Upgrading from 1.x or 0.5.0? Start with [UPGRADING.md](UPGRADING.md), a
checklist of what an app has to change.

2.0 follows the DMN 1.5 spec and Camunda 8 (Zeebe). What breaks most:

- ActiveSupport is no longer a dependency. Dates, times and durations come
  out as FEEL's own types unless `FEEL.config.ruby_values = :active_support`.
- Service tasks run only what's registered in `BPMN.config.services`; a
  service that raises is retried, then becomes an incident.
- A decision with one output gives its value, not a hash, and hashes have
  String keys.
- FEEL follows the spec: `=` between different kinds is null, `now()` is a
  date and time, subtracting dates is a duration, and multi-word names end
  at keywords.
- Models that can't run are refused at load, only executable processes
  start, and variables pass between scopes as in Zeebe.
- Execution states saved by 1.x restore and run, upgraded as they're read.

### Added

- FEEL: `FEEL.config.regexp_timeout` (1 second) bounds how long the
  regular expression of `matches`, `replace`, `split` or `extract` may
  take to match, so a pattern like `"^(a*)*\\1$"` can't hold a worker;
  past it, `FEEL::EvaluationError`. It needs Ruby 3.2 or later.
- FEEL: `FEEL.config.max_size` (10,000,000) bounds the text or list a
  value may grow to, by `+` or a function, so an expression that doubles
  a string can't take the memory; past it, `FEEL::EvaluationError`.
- FEEL: `FEEL.config.clock`, what `now()` and `today()` read, and BPMN's
  timers and timestamps: anything answering `call` with a Time. Unset,
  it's the system clock, as before.
- FEEL: parsed expressions are frozen, so the one tree evaluations and
  threads share can't be changed by any of them.
- FEEL: parsed expressions are kept, the last 1,000 used, shared by every
  thread (`FEEL.config.parse_cache_size`): evaluating text seen before
  doesn't parse it again. A one-off `FEEL.evaluate` went from 1.25 ms to
  6 µs, `DMN.decide` with its XML from 2 ms to 150 µs, and a BPMN
  instance's restore, finish and save from 930 µs to 280 µs.
- FEEL: limits on each evaluation, on by default: `FEEL.config.max_steps`
  (1,000,000 items of `for`, filters, `some`/`every` and ranges, and
  function calls; about a second) and `FEEL.config.max_length` (100,000
  characters). Past them it raises `FEEL::EvaluationError` and
  `FEEL::SyntaxError`; `nil` lifts them. An expression nested or
  recursing too deeply raises one of those instead of `SystemStackError`.
- `bench/bench.rb` times the common paths, to compare a change against.
- BPMN: a user task's assignee, candidate groups and users, and due and
  follow-up dates are evaluated when it activates, as in Zeebe, and kept
  with its execution: `execution.assignee`, `candidate_groups`,
  `candidate_users`, `due_date` (a Time) and `follow_up_date`. One that
  fails, or comes out of the wrong type, is an incident; resolving it
  evaluates them again. A task saved before this evaluates them when
  asked.
- BPMN: `execution.waiting_steps` lists every step waiting (events and
  boundary events too, besides `waiting_tasks`), and
  `execution.subscriptions` what they wait for: messages with their
  correlation keys, signals, timers with when they're due, and
  conditions. `execution.print` takes the IO to print to.
- FEEL: a syntax error says where the text stops making sense, and why
  when it can (`Invalid expression "sum([1, 2)": expected "]", got ")" at
  line 1, column 10`), and `FEEL::SyntaxError` has `line`, `column` and
  `position`. `FEEL.evaluate` and `FEEL.test` raise it, where they said only
  "Expression is not valid". `DMN::SyntaxError` is now a
  `FEEL::SyntaxError`, with the same details.
- FEEL and DMN: `functions:` on `FEEL.evaluate`, `FEEL.test`,
  `DMN.evaluate`, `DMN.test` and `DMN.decide`, Ruby functions for that
  call alone, beside the global `FEEL.config.functions`: a tenant's own,
  say.
- BPMN: a saved execution state names the version of its format
  (`"version": 2`), and so does a context's (`serialize_state`). A state
  saved by an older engine is upgraded as it is read (`BPMN::Migrations`),
  and one saved by a newer engine is refused with an
  `ExecutionError`. A state saved by 1.x or 0.5.0 restores and runs on: its
  variables come back as they were saved (untyped), and the instance
  keeps the old hash for a decision with one output, so a model that
  reads `choose_greeting.greeting` still works. Instances started now
  get the decision's value. The tests run states saved by 0.5.0 itself
  (`test/fixtures/legacy`).
- BPMN: a context has a lock, `Context#synchronize`, that every call
  changing it or its executions holds, so threads sharing one in-memory
  context act one at a time. A timer that fired while a service ran on
  another thread took the timeout path as well as the service's. The lock
  is reentrant; hold it to make several calls one step. It can't guard
  instances saved and restored in a context per call: the host must see
  that one call at a time works on each.
- BPMN: the listener's `:message_thrown` has the same details however the
  message was thrown: `executions`, the instances it reached, and the
  correlation key as text. Thrown at one execution, it gave no `executions`.
- BPMN: `docs/execution.md` is written: one context per instance, starting,
  signalling, incidents, saving and restoring, timers, time, the listener
  and its events, threads. The READMEs lost what had gone stale.
- BPMN: `Context#forget_ended` lets go of the executions that have ended,
  which a context keeps, for one that lives long and starts many.

- BPMN: `BPMN.lint(sources)` lists what loads but won't run as meant:
  Camunda 7 extensions, which aren't read; a service task with no type; a
  script task with no `zeebe:script`; a called process or decision not
  among the sources; a process that isn't executable.
- BPMN: compensation, as in Zeebe: compensation boundary events linked to
  handlers (`isForCompensation`), thrown by intermediate throw and end
  events (optionally for one `activityRef`), reaching into completed
  subprocesses and out of event subprocesses; the thrower waits for the
  handlers.
- BPMN: buffered messages, as in Zeebe: `throw_message(..., ttl:,
  message_id:)` keeps a message until it expires for catchers that start
  waiting later; a repeated `message_id` is rejected. It is part of
  `Context#serialize_state`.
- BPMN: receive tasks (wait for a message, with its correlation key), send
  tasks (job workers, like service tasks) and manual tasks (complete at
  once), as in Zeebe. All three were dropped when the XML was read, leaving
  flows into them going nowhere.
- BPMN: cron expressions in timer cycles, in Spring's six-field form as
  Zeebe takes them (`0 0 9 * * MON-FRI`), on any timer, timer start events
  included. They used to raise. They run on the context's time zone
  (`BPMN.config.time_zone`, or `BPMN.new(sources, time_zone:)`; UTC unless
  set), or one named first: `CRON_TZ=Europe/Berlin 0 0 9 * * *`.
- BPMN: a time zone id after a timer's date or cycle start, as in Zeebe
  (`2030-01-01T10:00:00+01:00[Europe/Berlin]`); a time without an offset is
  in the context's time zone.
- BPMN: timer start events, scheduled by the context as Zeebe schedules
  them on deployment. For an external scheduler, `Context#next_timer_at`
  says when any timer next fires and `Context#check_timers` fires those
  due, starting processes and firing timers they wait on
  (`#next_timer_start_at` and `#start_with_timers` for start events
  alone). The schedule and the message buffer are the context's state:
  `Context#serialize_state` and `#restore_state`.
- BPMN: timer cycles, ISO 8601 repeating intervals as in Zeebe
  (`R3/PT10M`, `R/PT1H` without end, `R2/2030-01-01T09:00:00Z/P1D`). A
  non-interrupting boundary event or event subprocess with one fires
  that many times, an interval apart, while its scope is active; other
  timers fire at the first. A cycle can be a cron expression too (above).
- BPMN: event subprocesses (`triggeredByEvent="true"`), started by a
  message, timer, signal, error, escalation or conditional start event
  while their scope is active, interrupting or not. See
  `bpmn/docs/processes.md`.
- BPMN: multi-instance activities, as in Zeebe
  (`<bpmn:multiInstanceLoopCharacteristics>` with
  `<zeebe:loopCharacteristics>`): a task, subprocess or call activity runs
  once per item, in parallel or in sequence, collecting `outputElement`
  into `outputCollection` in the items' order, until all complete or the
  completion condition is met. See `bpmn/docs/tasks.md`.
- BPMN: `waiting_tasks` and `run_automated_tasks` reach tasks in
  subprocesses and multi-instance activities, not only direct children.
- BPMN: message correlation keys, as in Zeebe. A message's
  `<zeebe:subscription correlationKey>` is evaluated when a catcher starts
  waiting (`Execution#correlation_key`, serialized), and
  `throw_message(name, correlation_key:)` reaches only catchers waiting
  with that key. `Context#throw_message` publishes a message to every
  process started or restored in the context, and returns those it
  reached. A catcher saved waiting by 1.x, without a key, gets its key
  when it's restored, evaluated in its variables; one whose key can't be
  evaluated keeps none, and a message without a key still reaches it.
- DMN: `DMN.decide(definitions_json:)`, `DMN.definitions_from_json` and
  `Definitions.from_json` take a JSON string as well as a hash, and unwrap
  XmlHasher's whole output, `{ definitions: ... }`, which loaded no
  decisions before. Anything else raises ArgumentError.
- DMN: imports of other DMN models (DMN 1.5 section 6.3.3). Give the
  imported models' definitions with `imports:` to `Definitions.from_xml`,
  `from_json`, `DMN.decide` and `DMN.definitions_from_xml`, or to
  `Definitions#import`; they're found by namespace. An imported model's
  business knowledge models, decision services, input data, decisions and
  item definitions are named after the import (`myimport.Say Hello`), or
  by their own names for an import without a name. Its input data are
  given under the import's name, and once is enough for an input that
  several models import.
- FEEL: a built-in function takes a singleton list as its item where it
  expects a single value: `upper case(["bob"])` is `"BOB"`.
- DMN: an href may name the model's namespace before the `#`, as in
  `http://example.com/model#decision`.
- FEEL: a name in scope that contains a name symbol, like `decision A
  2.1`, `Person's age` or a parameter named `Person.Gender`, is read whole,
  as names containing a keyword already were. A function inside a context
  can be called by its path: `fn library.sum(1, 2)`.
- DMN: item definitions and typeRefs. A value is converted to the type of
  the decision, context entry, expression, parameter or function result it
  is bound to, by DMN 1.5's implicit conversions: a single value to a
  singleton list and back, and a date to a date and time. A value that
  still doesn't conform is null, and a business knowledge model or
  decision service given an argument that doesn't is not called.
  `instance of` knows the item definitions, and a business knowledge
  model can be evaluated by name.
- FEEL: a function's arguments are converted to its parameters' types the
  same way. `instance of` looks up a type it doesn't know in the scope
  under `FEEL::TYPES`, and `FEEL::AST::TypeExpression` parses a type and
  converts a value to it.
- DMN: boxed expressions as decision logic, context entries and function
  bodies: contexts, invocations, lists, relations, function definitions,
  conditionals, filters, and `for`, `some` and `every`. Business knowledge
  models are functions that decisions call by name, from FEEL or a boxed
  invocation. A decision service is evaluated by its id or name, with the
  variables as its inputs, or called from FEEL as a function. Values pass
  between decisions as FEEL holds them, so decimals and dates and times
  keep their precision and offsets.
- FEEL: `LiteralExpression#evaluate_feel`, for the value as FEEL holds it
  (BigDecimal, and FEEL's dates, times and durations).
- DMN: every decision table hit policy. PRIORITY and OUTPUT ORDER rank
  matches by the outputs' output values; ANY returns the match if all
  matches agree; RULE ORDER lists every match; COLLECT can aggregate a
  single output with SUM, COUNT, MIN or MAX. An output's default output
  entry is its value when no rule matches. `aggregation`, `output_values`
  and `default_output_entry` are read from XML and kept in `as_json`.
- FEEL: dates, times and durations follow DMN 1.5. Times and dates and
  times keep an offset, a zone ID (`@Europe/Paris`, following its daylight
  saving rules) or neither, and the two kinds of duration, years and
  months and days and time, stay apart. New: `date(2019, 9, 17)`,
  `time(10, 30, 0, duration("PT2H"))`, `date and time(date, time)`,
  `years and months duration(from, to)`, `is(a, b)`, the `time offset`
  and `timezone` properties, years beyond 9999 and before year 1, and
  `24:00:00`.
- FEEL: the range functions `before`, `after`, `meets`, `met by`,
  `overlaps`, `overlaps before`, `overlaps after`, `finishes`, `finished
  by`, `includes`, `during`, `starts`, `started by` and `coincides`.
- FEEL: built-in functions follow DMN 1.5's parameter domains: an argument
  outside its domain, or the wrong number of arguments, makes the result
  null instead of raising. New: `range`, `context`, `round half up`,
  `round half down`, `list replace`, `context put` with a key path, `sort`
  with a precedes function, `string join` without a delimiter, `number` with
  separators, and several-argument forms of `min`, `max`, `sum`, `mean`,
  `all`, `any`, `product`, `median`, `stddev` and `mode`. `matches`,
  `replace` and `split` use XPath regular expressions, with the flags
  `s`, `m`, `i`, `x` and `q`.
- FEEL: string escapes for code points: `"A"`, `"\U01F40E"`, and
  surrogate pairs like `"🐎"`.
- FEEL: `and` and `or`, with three-valued logic: a non-boolean operand counts
  as null, so `5 and true` is null.
- FEEL: `for` expressions over lists and ranges, counting up or down and over
  dates, with several iterators and `partial`.
- FEEL: `some` and `every` quantified expressions.
- FEEL: `in` with intervals, comparisons, lists and parenthesized test lists
  (e.g. `x in [1..10]`, `x in > 3`, `x in (1, 2, 5)`).
- FEEL: half-open intervals, e.g. `[1..10)` and `]1..10]`.
- FEEL: `//` and `/* */` comments (#27).
- FEEL: `LiteralExpression#validate!`, which raises
  `FEEL::LiteralExpression::Invalid` with the parser's message.
- FEEL: `instance of`, with named types and `list<T>`, `range<T>`,
  `context<k: T>` and `function<T>->T`, e.g. `x instance of list<number>`.
- FEEL: path expressions on any expression, e.g. `{a: 1}.a`, `(x).a.b`,
  `f(x).a.b` and `@"2020-03-04".month`. A path on a list of contexts maps
  over it, so `[{x: 1}, {x: 2}].x` is `[1, 2]`.
- FEEL: names in the supplementary planes (e.g. `{🐎: 1}`), and context keys
  with the additional name symbols `. / - + * '`, e.g. `{foo+bar: 1}`.
- FEEL: function definitions, e.g. `function(a, b: number) a + b`, closures
  that can be stored, passed and called with positional or named
  arguments; and invoking any expression, e.g. `f(2)(3)`. A function
  returned to Ruby is callable, with Ruby results.
- FEEL: ranges are values, returned as `FEEL::Range`: `[1..10]`, `(1..10]`
  and `(< 10)` can be compared, kept in lists (`x in [[1..3], [5..7]]`) and
  read with `.start`, `.end`, `.start included` and `.end included`.
- FEEL: `=` and `!=` tests, e.g. `x in =10`, `x in !=10`, and in decision
  table cells; and lists and contexts on either side of `in`, e.g.
  `[1, 2] in [[1, 2], [3]]`.
- FEEL: filters and indexes on any expression, e.g. `l[item > 2]`,
  `orders[status = "open"]` (a context item's entries are visible directly),
  `l[1]` and `l[-1]`, followed by paths or more filters, e.g.
  `orders[total > 100].id`. An index out of range is null, and a value that
  isn't a list counts as a list of one, so `100[1]` is `100`.
- FEEL: `between`, e.g. `x between 1 and 10`, the same as
  `x >= 1 and x <= 10`.
- FEEL: named parameters, e.g. `substring(string: "foobar", start position: 3)`,
  in any order. Built-in functions use the parameter names of DMN 1.5
  section 10.3.4. Functions supplied from Ruby use their Ruby parameter names,
  with `_` read as a space, so `->(first_name) { ... }` takes `first name:`.
  A name the function doesn't have makes the invocation null, or raises
  `FEEL::EvaluationError` in strict mode.
- BPMN: signal events. A process with a signal event no longer fails to load.
  Throwing a signal, from an event or with `execution.throw_signal("Go")`,
  triggers every event waiting for it in the process and its subprocesses.
  `context.start_with_signal(signal_name: "Go")` starts processes with a
  signal start event.
- BPMN: conditional intermediate catch and boundary events, e.g. `=approved = true`.
  They continue once the condition is true, checked after the process starts
  and after every signal until no more fire; call `execution.check_conditions`
  after changing variables another way. A condition sees the variables of the
  process and every enclosing subprocess, and a boundary event's condition
  also sees those of the activity it is attached to; in a called process it
  sees the call activity's variables, not the caller's. A non-interrupting
  boundary event fires again each time its condition turns true. A condition
  that fails to evaluate counts as false and is reported to the listener as
  `:condition_failed`, as is, once, a condition that isn't FEEL (no leading
  `=`, e.g. Camunda 7's `${...}`). `context.start_with_conditions(variables:)`
  starts processes whose conditional start event's condition is true.
  `variableName` and `variableEvents` are read but not yet used.
- DMN: the [DMN TCK](https://github.com/dmn-tck/tck) test cases (compliance
  levels 2 and 3), run through `DMN.decide` with `rake tck` in `dmn/`, against
  a list of expected failures. 2304 of 3407 pass. Thanks to Dmitry Arkhipov
  (@ekzobrain), whose fork's TCK setup this is adapted from.

### Changed

- Each gem requires the next at `~> 2.0` (`bpmn` needs `dmn`, `dmn` needs
  `feel`).
- FEEL: `is defined(x)` is `false` for null, and for a variable or
  property that doesn't exist, in strict mode too, as in Camunda; it was
  null for each, so a gateway condition built on it took no flow.
- Each gem ships its README, the CHANGELOG, the upgrade guide, and
  (bpmn) its guides in `docs/`, and no longer its Rakefile.
- DMN: a decision table evaluates only what its hit policy needs. A
  rule stops at its first input entry that isn't true. FIRST stops at
  the first match; UNIQUE stops at a second match, a violation, without
  evaluating any outputs; ANY stops at the first match whose outputs
  differ. PRIORITY, OUTPUT ORDER, RULE ORDER and COLLECT still evaluate
  every match's outputs. A cell that isn't reached no longer raises for
  a syntax error or a failing function. `Rule#evaluate`, which gave
  every input entry's result, is now `Rule#matches?`.
- BPMN: only an executable process (`isExecutable="true"`) starts, as
  Zeebe deploys only those. `start` without a `process_id` starts the one
  executable process, so a model with a non-executable pool beside it
  works; one with several, or none, raises `BPMN::ExecutionError` naming
  them (it was a bare RuntimeError). Message, signal, condition and timer
  starts pass over processes that aren't executable.
- BPMN: a multi-instance activity whose input collection is null, or not
  a list, raises an incident, as in Zeebe. Null used to complete it with
  no instances, and anything else raised. `resolve_incident`, or a signal
  with variables that make it a list, starts the instances.
- FEEL: a Ruby function that raises gives a `FEEL::EvaluationError`
  naming it (`Function lookup raised IOError: down`), the original as
  its cause.
- FEEL: `string()` of a Ruby object that isn't a FEEL value is null; it
  gave the object's `inspect`.
- BPMN: a service that raises is retried up to its task's `retries` (3 by
  default), then gets an incident, as Zeebe does when a job's retries run
  out. The exception used to escape `run_automated_tasks`, stopping the
  tasks beside it, and the next pass called the service again. A failing
  script or decision gets an incident at once. `run_automated_tasks` passes
  over a task with an incident; `Execution#resolve_incident` clears it and
  runs the task again, and the listener gets `:incident_resolved`. On
  any other step it tries again what raised the incident: it throws an
  uncaught error again, evaluates a gateway's conditions, looks for a call
  activity's process, or evaluates a catching event's correlation key or
  timer.
- BPMN: a model that can't run as written raises
  `BPMN::InvalidDefinitions` at load, naming the element, where it loaded
  and then failed with a NoMethodError, hung, or quietly went another way:
  a sequence flow, `<incoming>`/`<outgoing>`, default flow, boundary host
  (`attachedToRef`) or message, signal, error or escalation ref to nothing;
  a condition that isn't FEEL (`=...`), as Camunda 7's `${approved}`, which
  was never true; and in an executable process a FEEL expression that
  doesn't parse (Zeebe refuses one when deploying), which raised only
  once a step reached it, with the steps before it taken, and a complex
  gateway, transaction, standard loop, link or cancel event, which were
  passed over. Restoring a state at a step the processes don't have (one renamed)
  raises `BPMN::ExecutionError`; it restored with nothing waiting.
- DMN: `DMN.decide` and `Definitions#evaluate` give the decision's value,
  as the spec (DMN 1.5 section 8.1: "A single output has no name, only a
  value") and Zeebe have it. A table with a single output gives the value
  (`"Approved"`, not `{"approval" => "Approved"}`), a literal expression
  its value rather than a hash under its variable's name, and a decision
  service or business knowledge model its value rather than a hash under
  its name. A table with several outputs still gives a hash of them. So a
  BPMN business rule task's result variable holds the value:
  `choose_greeting`, not `choose_greeting.greeting`. To key a single
  output by name, as before, wrap it: `{ table.outputs.first.name => value }`.
- BPMN: a service or send task runs the service registered for its type, in
  `BPMN.config.services` or `BPMN.new(sources, services:)` /
  `BPMN.restore(..., services:)`: a callable, or a class of them, called
  with the variables and headers. It no longer makes the type a Ruby
  constant (`Object.const_get(type).new`), which let a model choose any
  class to run and failed on Zeebe types such as `send-email`. With no
  service registered, the task waits for a signal, as a Zeebe job waits for
  a worker. To keep a class working, register it: `services: {
  "ChooseFortuneService" => ChooseFortuneService }`.
- FEEL: a date and time or a duration comes out as FEEL's own
  `FEEL::DateAndTime` or `FEEL::Duration`, not a DateTime, TimeWithZone or
  ActiveSupport::Duration, to callers (FEEL, DMN, BPMN) and to Ruby functions.
  They convert: `DateAndTime#to_time` (in its zone, for a zone ID),
  `#to_datetime`, `#to_date`; `Duration#to_seconds`, `#to_months`; and
  `#to_active_support`. `FEEL.config.ruby_values = :active_support` gives the
  ActiveSupport values as before. In BPMN's saved state, a duration in a
  variable is now ISO 8601 text (`"PT1H"`), where ActiveSupport's was its
  seconds. `DateAndTime#to_ruby` and `Duration#to_ruby` are now
  `#to_active_support`.
- None of the gems depends on ActiveSupport any more; FEEL and BPMN need
  `tzinfo` (2.x) for zones, so a Rails app needs Rails 6.1 or later, whose
  ActiveSupport uses tzinfo 2 too. They still take ActiveSupport's values in when
  an app has loaded them, and the time now is `Time.current` (the app's
  `Time.zone`) when ActiveSupport is there: FEEL's `now()` and `today()`,
  and BPMN's timers and messages.
- Hashes are plain Hashes with String keys, not HashWithIndifferentAccess: a
  DMN decision's result (`result["score"]`; `result[:score]` no longer finds
  it), BPMN variables, task headers, extension properties, and the
  `functions` and `services` settings. A Symbol given as a name, in
  variables or a signal's result, becomes its String, in nested hashes too.
  A Ruby hash in FEEL is a context named by Strings at every level, so one
  passed through comes back with String keys, and a Ruby function given a
  context gets String keys.
- BPMN: a time is a Ruby `Time` in a TZInfo zone, not a TimeWithZone, and
  `BPMN.time_zone(name)` gives a `TZInfo::Timezone` for a zone name (a
  Rails one, such as "Berlin", too, when ActiveSupport is loaded). Timers read and add
  durations as before: years, months and days on the wall clock of the
  zone (or the machine's, for a local time), the rest as time elapsed, with
  fractions (`PT1.5H`, `P0.5D`) as ActiveSupport took them; a time of day
  with no date is today's. `FEEL::DateAndTime#to_time` moves a time summer
  time skips on an hour, and takes the first of an hour repeated. `Cron#next_after` is unchanged. A saved
  state holds the same JSON data, now written by `BPMN::Clock.as_json`
  (without ActiveSupport's escaping of `<`, `>` and `&`).
- The gems use plain Ruby for what ActiveSupport's core extensions did
  (`present?`, `blank?`, `Array.wrap`, `index_by`, `underscore`, ...). A
  business rule task's result variable, named after its id in snake case,
  no longer follows acronyms a host app gave ActiveSupport's inflector.
- Dependencies. FEEL drops activemodel and ostruct, which it didn't use, and
  declares bigdecimal, a bundled gem since Ruby 3.4 that it had only through
  ActiveSupport. DMN drops activemodel, ostruct and xmlhasher: `DMN::XmlParser`
  now has its own copy of the two xmlhasher classes it built on, and needs
  only Ox. BPMN drops xmlhasher, which it didn't use, and activemodel:
  its elements set their attributes with `BPMN::Attributes`. The gemspecs no longer read `RAILS_VERSION`, which a release
  built with it set would have carried, and no longer list development
  dependencies: both are in `Gemfile.shared`, which every Gemfile loads.
- BPMN: BPMN whose elements share an id raises `BPMN::InvalidDefinitions`
  when loaded. Ids must be unique (they are XML IDs), and the engine finds
  elements by them: a process sharing its id with a task lost the task when
  restored. The diagram's ids aren't checked.
- BPMN: a terminate end event completes its scope, as in Zeebe, after
  terminating what else is active in it; the scope was marked terminated.
- FEEL: `LiteralExpression#named_variables` is `#free_variables`, and
  `#named_functions` is `#called_functions`. `free_variables` leaves out `?`,
  the special variable a unary test binds to the value it tests: the caller
  never supplies it.
- BPMN: `Context#throw_message` reaches at most one instance of each
  process, as in Zeebe; it reached every instance waiting with the key.
- BPMN: predicates drop their `is_` prefix: `automated?`, `manual?`,
  `catching?`, `throwing?`, `none?`, `enabled?`, and each event
  definition kind (`timer?`, `message?`, `error?`, `terminate?`, ...).
  `Process#is_executable` is `executable?` and `StartEvent#is_interrupting`
  is `interrupting?`. The `is_` names are gone.
- BPMN: an error nothing catches raises an incident where it was thrown,
  as in Zeebe (`Execution#incident`, `#incidents`, serialized; the
  listener gets `:incident_raised`). An error end event with one doesn't
  end, so its process doesn't complete; before, it ended its path as if
  nothing had happened. A task with one stays waiting, and signaling it
  clears it.
- BPMN: variables pass between scopes as in Zeebe (see
  `bpmn/docs/data_flow.md`). Input mappings are local to their activity,
  and an activity with output mappings passes on only those: a task's
  mapped inputs and its result no longer leak into the process. A call
  activity honors `propagateAllParentVariables` (the called process starts
  with a copy of the caller's variables; it saw only the input mappings)
  and `propagateAllChildVariables` (when `false`, only output mappings come
  back; everything did), both `true` by default as in Zeebe. An absent
  `propagateAllChildVariables` was read as `false`. A mapping's target can
  be a path into a context, as in Zeebe: an output into `customer.status`
  sets `status` in the `customer` in scope, keeping its other keys; it
  made a variable named `customer.status`.
- DMN: a UNIQUE decision table that matches more than one rule is null, as
  DMN 1.5 allows only one match; it returned the first match.
- FEEL: `=` and `!=` between values of different kinds are null, as DMN 1.5
  requires: `100 = "100"`, `true = 1`, `duration("P0D") = 0` and
  `duration("P1Y") = duration("P365D")` were false. Lists and contexts are
  equal when their items are, so `[1] = ["1"]` is null too. A unary test
  that compares with a value of another kind doesn't match, as before.
- FEEL: `null in [null]` is true and `null in [1]` false, as with `=`; an
  `in` with a null on the left was always null.
- FEEL: a time comes out as a `FEEL::TimeOfDay` (it was a Ruby `Time` on
  today's date), and a Ruby `Time` passed in is a date and time, as a
  `DateTime` is. Values inside lists and contexts are converted too. A
  date and time comes out as a `FEEL::DateAndTime` (see the entry on
  FEEL's own values).
- FEEL: `date + duration("PT1H")` is a date (it was a `TimeWithZone`).
  Adding years and months to a date or date and time still takes the
  month's last day when it has no such day
  (`date("2020-01-31") + duration("P1M")` is February 29), as Camunda
  does. Subtracting a date and a local date and time is null,
  since a date counts as UTC midnight. A duration times or divided by a
  number keeps its kind; years and months round to whole months.
- FEEL: `date`, `time` and `date and time` take only strings in the
  literal form: `date("2019-9-17")` is null. `duration(from, to)`, which
  isn't in the spec, still gives the days between two dates. An
  `ActiveSupport::Duration` that mixes years or months with days or time,
  like `1.month + 1.day`, becomes a days and time duration of its seconds.
- FEEL: comparing values that can't be compared, like `1 < "a"` or
  `@"P1Y" < @"P1D"`, is null; it raised `ArgumentError`.
- FEEL: built-ins now return what the spec says: `index of` every
  position, as a list; `mode` a list; `stddev` the sample standard
  deviation; `day of week` and `month of year` names ("Tuesday",
  "September"); `get entries` a list of `{key, value}` contexts; `median`
  the mean of the middle two of an even count. `round up` and `round down`
  round away from and toward zero (they were ceiling and floor). A null
  where a list or number is required makes the result null, e.g.
  `concatenate([1], null)` and `substring("a", 1, null)`. `substring
  before` and `substring after` are "" when there's no match. `context
  merge` takes a list of contexts (two contexts still work). `extract`,
  which isn't in the spec, returns every match of the pattern, as in
  Camunda, rather than the first match's groups.
- FEEL: an unknown string escape, like `"\s"`, keeps its backslash, so it
  can be passed to a regular expression.
- FEEL: a Ruby `Range` passed as a variable becomes a `FEEL::Range`
  (`1...10` is `[1..10)`, `..10` is `<= 10`), so an expression that returns
  it returns a `FEEL::Range`.
- FEEL: the parser is now Parslet instead of Treetop, with parsing separate
  from evaluation.
- FEEL: multi-word names end at a keyword (`and`, `or`, `in`, `instance`,
  `return`, `satisfies`, `if`, `then`, `else`, `for`, `some`, `every`,
  `between`), so `a and b` isn't read as one name. A variable whose name
  contains a keyword, like `order and shipping`, is still read whole when
  it is in scope (passed in, or a decision's result); otherwise it needs
  backticks.
  Built-in and configured function names that contain a keyword, such as
  `get or else`, still work when called.
- FEEL: a bare `not` in a unary test negates, so `not 1` no longer matches 1.
- FEEL: a unary test whose value is a list matches its members, so a variable
  holding `[1, 2]` matches 1.
- FEEL: invalid expressions raise `FEEL::LiteralExpression::Invalid`, a
  subclass of `FEEL::SyntaxError`.
- FEEL: `LiteralExpression#present?` and `#blank?` mean "has text".
- FEEL: `now()` returns a date and time (a `FEEL::DateAndTime`), as DMN 1.5 Table 82
  says, instead of a `Time`, which FEEL treats as a time of day. Results
  built from it, such as `now() + duration("PT8H")`, are dates and times too,
  and `now().year` works. Check anything that stores or compares them.
- FEEL: subtracting two dates, dates and times or times returns a duration, as
  DMN 1.5 Table 57 says, instead of a number of days or seconds. So
  `date("2020-01-02") - date("2020-01-01")` is `duration("P1D")`, not `1`.
  The duration is in days, hours, minutes and seconds, never weeks, months
  or years, so a 60-day difference is `duration("P60D")`.
- FEEL: a Rails `TimeWithZone` counts as a date and time, not a time of day,
  so it subtracts from and with dates and dates and times on either side.
- FEEL: a name followed by a path on a list of contexts maps over the list,
  as the spec says, so `items.x` is now the list of each item's `x` instead of
  null.
- DMN: `DMN.decide` and `Definitions#evaluate` no longer add the results of
  required decisions to the `variables` hash passed in. So a BPMN business
  rule task, which passes the process's variables, no longer adds them there
  behind its back; its result, its own decision's, is unchanged.
- FEEL: numbers are decimals, as DMN 1.5 says ("equivalent to Java
  BigDecimal with MathContext DECIMAL 128"): arithmetic is exact to 34
  significant digits, rounded half even, so `0.1 + 0.2 = 0.3` is true and
  `7 / 2` is `3.5` instead of `3`. Results still come out as an `Integer` when
  whole and a `Float` otherwise, never a `BigDecimal`, `Rational` or
  `Complex`, so `2 ** -1` is `0.5` and `(-8) ** 0.5` is null. A whole decimal
  is an `Integer`: `1.0` and `2.5 * 2` return `1` and `5`. Functions supplied
  from Ruby, configured or passed as variables, get `Integer`s and `Float`s
  too. A number beyond decimal128's range is null.
- FEEL: `**` is left-associative, like FEEL's other infix operators (DMN 1.5),
  so `2 ** 3 ** 2` is `64`, not `512`.

### Removed

- DMN: `DMN.config`, `DMN.configure` and `DMN::Configuration`. They never
  had any effect; configure functions and strict mode with `FEEL.config`.
- BPMN: methods nothing called, in this repo or in spot-server:
  `Execution#execute_steps`, `#waiting_children` and `#call`,
  `Context#execution_by_step_id`, `Process#elements_by_type`,
  `Step#diverging?` and `Event#event_definition_ids`.
- BPMN: `Execution#invoke_listeners`, which nothing called and which
  raised NoMethodError when called (it read `context.listeners`, which
  doesn't exist). Listeners are notified through `Context#notify_listener`.

### Fixed

- BPMN: an expression with space before its `=`, as a condition written
  over several lines in the XML, is FEEL; it was read as static text, so
  such a condition was never true.
- DMN: ANY compares its matches' outputs as FEEL does, so the same
  instant in two offsets, or 1 and 1.0, agree; they disagreed, and the
  result was null.
- FEEL: a bracketed `if`, `for`, `some` or `every` can be an operand of
  arithmetic: `1 + (if x then 1 else 2)` was a syntax error, though
  `1 = (if ...)` was not.
- FEEL: a function defined in a context entry can call itself by its
  name: `{fact: function(n) if n <= 1 then 1 else n * fact(n - 1)}`. It
  was null (in strict mode, "Identifier fact not found").
- DMN, BPMN: XML that isn't well-formed (a file cut short, an element
  closed with another's name) is refused, naming the line and column:
  `DMN::SyntaxError` for DMN, `BPMN::InvalidDefinitions` for BPMN (which
  raised `DMN::SyntaxError` for text that isn't XML at all). It loaded
  what was read, so a decision table cut short lost its last rules, and
  still decided. XML whose root isn't `<definitions>` raises
  `DMN::SyntaxError` saying so, where it raised an `ArgumentError` about
  JSON.
- DMN: COLLECT with an aggregation took its output's name from the first
  match, which has none when that rule's output cell is empty: COUNT
  over two matches gave null, or 2, by the rules' order. It counts both.
- FEEL: a number nearer zero than decimal128 holds (1E-6176) is zero, as
  in decimal128. `1e-999999999 + 1` made BigDecimal add a billion digits:
  85 ms and 47 MB each. A BigDecimal given as a variable is rounded to 34
  digits, as a Float already was.
- FEEL: `for`, filters and `some`/`every` no longer copy every name in
  scope (the built-in functions among them) for each item, and `for`
  copies its results so far only for an expression that reads
  `partial`: `for` over 1,000 items went from 2.1 ms to 0.7 ms, and is no
  longer quadratic.
- BPMN: Rails' `ActionController::Parameters` given to `start` or
  `signal` is taken as its Hash (`to_h`, so parameters that weren't
  permitted raise). They were stored as the object, or under the task's
  id. DMN's variables take them too.
- FEEL: a Ruby lambda with keyword parameters can be called, by name or
  by position; it gave null.
- FEEL: a variable that isn't a function no longer hides the function of
  its name: `count([1, 2])` with a `count` variable counts.
- FEEL: `free_variables` leaves out a function definition's own
  parameters.
- BPMN, from a second round of adopter QA:
  - A service that returns `{}`, `false`, `""` or `[]` completes its task,
    as documented; it left the task waiting. Only `nil` waits.
  - A service gets its own copy of the variables and headers. Changing a
    nested value in a service changed the process's own.
  - A job type written as an expression (`=channel + "-send"`) is
    evaluated; it was looked up as its text. A business rule task with a
    `zeebe:taskDefinition` is a job, as in Zeebe; it raised NoMethodError.
  - A script whose value is null sets its result variable to null.
  - Raises an incident, as Zeebe does, where it raised an error, hung or
    went on: a business rule task's decision no source has; a call to a
    process no source has; a correlation key that's null (which caught any
    message); a timer whose value isn't a time, duration or cycle.
  - Static timer text that can't be read (`4 days`) is refused when an
    executable model loads; it raised when the timer was reached.
  - A timer's days are on the context's time zone's wall clock
    (`BPMN.config.time_zone`, UTC unless set), and a FEEL date and time
    without a zone is in that zone. They followed the machine's zone, and
    UTC.
  - An error is thrown and caught by its `errorCode`, and an escalation by
    its `escalationCode`, as in Zeebe (or by name). Job workers throw by
    code, which nothing caught. An error end event throws its error's code.
  - The duplicate-id check leaves out ids in other vendors' extension
    elements, which rejected an Adonis export.
  - `BPMN.lint` warns of Camunda 7 extensions only when a model uses one
    (and names them): a Web Modeler export declares the namespace for its
    `diagramRelationId`.
  - Docs: the README restore example passes `services:`; `ttl: 1.hour`
    needs ActiveSupport; gateways no longer "get stuck"; expressions.md
    lost JSONLogic; errors go by code.
  - An activity's boundary events end before the listener hears
    `:execution_ended`. A listener that let another thread run saw them
    still waiting, and a timer firing then took the timeout path too.
- DMN: an output cell that isn't FEEL raises a `FEEL::SyntaxError` naming
  its rule and column; it was passed over, and the rule matched with that
  output missing. An empty cell still gives no output. A dotted output
  (`price.amount`) beside a plain one of the same name (`price`) raises a
  clear `DMN::EvaluationError`, not a TypeError.
- FEEL: `called_functions` names `date`, `time`, `date and time` and
  `duration`, which parse as literals. `random number()` takes no argument,
  as in Camunda, giving a number from 0 up to 1.
- BPMN: a gateway with no flow to take (no condition true, no default)
  raises an incident and waits, as in Zeebe; signal it to try again. An
  exclusive gateway raised a NoMethodError, an inclusive one hung.
- BPMN: a DMN model is known by its namespace. One without a diagram
  (DMNDI) was read as BPMN, so its decisions weren't found.
- BPMN: flows are wired from their `sourceRef` and `targetRef`. A model
  without `<incoming>`/`<outgoing>`, which they only repeat, ended at its
  start event.
- BPMN: Zeebe extension attributes the engine doesn't know (`zeebe:formDefinition
  formId`, as Camunda 8.4 writes) are passed over; they refused the model.
- BPMN: a sequence flow whose condition isn't valid FEEL raises an error
  naming the flow and the condition.
- DMN: XML that isn't a document (no root element) raises `DMN::SyntaxError`
  rather than a NoMethodError.
- BPMN: variables keep their types through a saved state. A `Date`,
  `Time`, `BigDecimal`, FEEL value and the rest came back as text (an
  `ActiveSupport::Duration` as its seconds), so FEEL then compared text
  with dates and got null, and conditions quietly went the other way. The
  state now tags such a value (`{"$type": "date", "value": "2030-01-02"}`),
  in variables, multi-instance items and buffered messages. A state saved
  before reads as it did. An execution's `started_at` and `ended_at` are
  Times again after a restore.
- BPMN: restoring from a parsed state (`BPMN.restore(sources, execution_state:
  hash)`) no longer empties the hash: it removed each step's `step_id`,
  `step_type` and `children`, so an app that kept the state in a record's JSON
  attribute saved it back empty. The restored execution shares nothing with
  the hash.
- BPMN: a timer fires at the time `next_timer_expires_at` gives, not only
  after it, as a timer start event does; a scheduler that woke at that time
  found nothing to fire.
- BPMN: execution ids are 12 random characters (`SecureRandom`), not up to 8.
- DMN: loads on Ruby 3.0, which the gems support: an information
  requirement used hash shorthand (`{ a:, b: }`), which needs Ruby 3.1.
- FEEL: a Ruby `DateTime` keeps its offset. With ActiveSupport before 8,
  `DateTime#to_time` converts to the host's local time, so a value given at
  +05:00, and `now()`, came out in the host's zone.
- FEEL: a built-in called with named arguments uses the overload of the
  signature the names picked: `context put(key: ["y", "a"], ...)` is the
  `key` form, so null, not the `keys` one (DMN TCK 1146).
- FEEL: requires parslet 1.8 or later, not 2.0, which conflicted with gems
  that need parslet 1.x (such as rison 2.1). The suite passes on 1.8.2.
- DMN: declares its dependency on ox, which it calls directly; it came in
  only through xmlhasher.
- FEEL: `free_variables` and `called_functions` skipped everything inside a
  filter (`xs[item > y]` gave only `xs`). A bare name in a filter is listed,
  as it may be a variable; `item` isn't.
- FEEL: a string escape for half a UTF-16 surrogate pair (`"\uD83D"`), or a
  code point past Unicode, raised RangeError; it is the replacement
  character, U+FFFD.
- BPMN: a timer cycle that fires late fires once, then goes on an interval
  from then, as Camunda's docs describe; it used to stay on its original
  times, firing at each check until it caught up.
- BPMN: an event definition written as an empty element
  (`<bpmn:terminateEventDefinition />`) is read; it was ignored.
- DMN: a decision service can take an imported model's input data as a
  parameter (`<inputData href="http://example.com/a#person"/>`), named
  after the import (`a.person`), and passes it to the imported decisions
  its outputs require. Those decisions used to see no input data at all.
- DMN: `DMN.test` reads a name in scope whole, as `FEEL.test` does
  (`< limit in force`); it raised DMN::SyntaxError.
- FEEL: named arguments to a built-in missing from the spec's parameter
  tables (`get or else`, `extract`, `strip`, `is defined`, ...) bind by
  its own parameter names; they raised NoMethodError. `round up` and
  `round down` take `scale` as optional by name too.
- FEEL: `if` takes the then branch only when its condition is true;
  `if 5 then ...` took it. A unary test matches only when true
  (`FEEL.test(5, "? + 1")` was true), and `not(...)` only when every test
  is false, so a null input doesn't match `not(< 3)`.
- FEEL: a Float or Rational from Ruby becomes a decimal, NaN and infinity
  null: `x + 1` with NaN raised, and `distinct values([x, 0.1])` kept
  both 0.1s.
- FEEL: `string()` of a list or context writes FEEL, `[1.5, 2]`, not
  `[0.15e1, 2]`.
- DMN: a decision table output entry that uses a name in scope read
  whole (`decision A 2.1 + 1`) is evaluated; it was dropped.
- DMN: a decision that requires an imported decision gets its value even
  when a decision of its own model has the same id.
- DMN: a function typed with an imported function item definition
  (`a.tNumberFn`) has its result converted to that type's output.
- BPMN: a step other than a joining gateway that is reached again while
  still active runs again; the second token joined the first execution.
- BPMN: a non-interrupting message, signal or escalation boundary event
  stays armed while its host is active, as in Zeebe; it fired once.
- BPMN: a terminated activity doesn't apply its output mappings, as in
  Zeebe; they ran, overwriting variables with what they evaluated to.
- BPMN: a called process's event subprocesses are armed.
- BPMN: ad-hoc subprocesses are loaded; a typo dropped them.
- BPMN: a service task with no task type waits when run; it raised.
- BPMN: a subprocess inside a subprocess is loaded; it was dropped.
- BPMN: a script or business rule task completes whatever its result.
  One whose result was `false`, `0`, `""`, empty or nil (a decision that
  matched nothing) stayed waiting. A result of `false` or `0` is kept in
  the result variable. A service task that returns nothing still waits.
- BPMN: a timer with a `timeDate` waits until that date and time; it was
  never read, so the timer was due at once. A timer's date or duration
  can be a FEEL expression starting with `=`, such as
  `=date and time(due)` or `=duration(wait)`.
- BPMN: message, error and escalation throw events reach their catchers.
  They threw at their own execution, which has no children, so they
  reached nothing. A message now goes to the first event waiting for it
  anywhere in the process. An error or escalation goes to a boundary
  event on the thrower or on the nearest activity around it, such as the
  subprocess an error end event is in, one with that name before one
  with none (which catches any). `throw_error` and `throw_escalation`
  called on a task go to its boundary events the same way.
- BPMN: an interrupting boundary event that fires completes; it was
  terminated along with its host's other boundary events.
- BPMN: expressions see the variables of every scope from the process
  down to the activity, nearer ones winning. Before, they saw only the
  variables of their direct parent, so a gateway, script, service or
  business rule task, or input mapping inside a subprocess couldn't see
  the process's variables. Service, script and business rule tasks also
  see their own input mappings now, and output mappings see the task's
  result: `=payment_status` mapped to `status` was nil.
- DMN: the `from_json` of each element (Decision, DecisionTable, Rule,
  Input, Output, Variable, InformationRequirement, and the boxed
  expressions), and FEEL's LiteralExpression and UnaryTests, read string
  keys too. Before, given string keys, they built empty elements without
  an error.
- FEEL: durations of different kinds don't combine: `duration("P1M") /
  duration("P1D")` is null (it was 30), and so is `duration("P1Y").days`.
  A time with an offset or zone compares by its instant, and a local date
  and time compares with one that has an offset using that offset.
- FEEL: `insert before`, `remove` and `context put` no longer change the
  list or context passed to them; `sqrt`, `log`, `exp`, `modulo`, `stddev`
  and the rounding functions compute with decimals.
- FEEL: a context literal that gives a key twice is null.
- DMN: `DMN.decide` finds a decision by name when it has no id, which is
  optional.
- FEEL: the middle dot (U+00B7) is allowed within a name, as the spec
  says, rather than U+0B70.
- DMN, BPMN: expressions keep their line breaks when read from XML. They
  were collapsed to spaces, so a `//` comment swallowed the rest of the
  expression.
- FEEL: `date and time` written across a line break.
- FEEL: invoking a variable that isn't a function, e.g. `x(2)` with `x` a
  number, is null instead of raising `NoMethodError`.
- FEEL: an `if` whose condition is a bare variable, e.g. `if x then 1 else 2`.
- FEEL: dividing a duration by a number keeps its type and doesn't truncate,
  so `duration("P1Y") / 2` is `duration("P6M")` and `duration("PT1S") / 2`
  is `duration("PT0.5S")`.
- FEEL: context entries can refer to earlier entries, e.g. `{a: 1, b: a + 1}`.
- FEEL: a list unary test like `[1, 2]` no longer matches every input.
- FEEL: names that start with `not`, like `notes`, in unary tests.
- FEEL: property access on a value that is already a date, e.g. `date(x).year`.
- FEEL: extra whitespace inside multi-word names, e.g. `order  total`.
- FEEL: `free_variables` leaves out names an expression defines itself, like
  `for` variables and context keys.
- FEEL: arithmetic on mismatched types, e.g. `1 + "a"` or `true * 2`, and
  division by zero return null instead of raising. A duration can be added
  on either side of a date, e.g. `duration("P1D") + date("2020-01-01")`.
- BPMN: when an event after an event-based gateway is caught, the other
  events waiting on that gateway are canceled. Canceled events are terminated,
  so signaling one (e.g. from a scheduled timer job) raises `ExecutionError`;
  check `waiting?` first. If an event is caught before the gateway has created
  all of them, the rest are not created.
- BPMN: when several timers have expired by the time `check_expired_timers`
  runs, they fire in the order they were due, so the earliest one wins an
  event-based gateway race.
- BPMN: an end event no longer ends its process or subprocess while other
  branches are still running; the scope ends when its last branch does. A
  terminate end event still ends it right away. A step with no outgoing flows
  now ends its branch like an end event.
- BPMN: a subprocess or call activity that reaches its end no longer ends the
  process it is in.
- BPMN: signaling an execution that has ended no longer changes its variables
  before raising `ExecutionError`.
- BPMN: starting, or calling from a call activity, a process with no start
  event lacking an event definition raises `BPMN::ExecutionError` instead of
  a `NameError` or `NoMethodError`. A `start_event_id` that names no start
  event in the process raises `BPMN::ExecutionError` saying so.
- BPMN: a process with a boundary event on a subprocess no longer fails to
  load, and the boundary event starts with the subprocess.
- BPMN: restoring an execution keeps the steps of executions inside a
  subprocess, which came back as `nil`.
- DMN: `as_json` no longer raises for a decision without a variable, decision
  table or literal expression.
- DMN: `DMN.decide(..., definitions_json:)` and `DMN.definitions_from_json`
  read the hash `Definitions#as_json` writes, including its string-keyed
  form after `JSON.generate` and `JSON.parse`.
- DMN: a decision table with a single, unnamed output no longer raises
  `NoMethodError`; the output takes the decision's name, so other decisions
  can use its value by that name. A table with several outputs that leaves
  one unnamed raises `DMN::EvaluationError`.
- DMN and BPMN: reading XML no longer changes XmlHasher's global settings,
  and no longer depends on them. XmlHasher keeps the settings of its first
  parse, so an application that used XmlHasher with other settings first
  made DMN and BPMN misread their XML.
- FEEL: negating a name, path or invocation, e.g. `-y`, `2 * -y` or
  `-loan.rate`. Only numbers and parentheses could be negated.
- FEEL: numbers without an integer part (`.5`) and in scientific notation
  (`1.2e3`), which DMN 1.5 grammar rule 35 allows.
- FEEL: `10 ** 999999999` is null at once, instead of building a
  billion-digit number and hanging the thread. Expressions from DMN and BPMN
  models could trigger this.
- FEEL: `mean()` no longer truncates, so `mean([1, 2])` is `1.5`, and
  `string()` writes decimals plainly, e.g. `"0.3"`.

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

[2.1.0]: https://github.com/connectedbits/workflow-kit/compare/v2.0.0...v2.1.0
[2.0.0]: https://github.com/connectedbits/workflow-kit/compare/v1.1.0...v2.0.0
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
