# Upgrading to 2.0 from 1.x

2.0 changes a lot, mostly to behave as the DMN 1.5 spec and
Camunda 8 (Zeebe) do. This page lists what an app built on 1.x has to
do, in the order it'll meet it. The [CHANGELOG](CHANGELOG.md) has every
change. 1.0.0 is 0.5.0's code, so all of it applies to an app on 0.5.0
too.

Most of what breaks breaks quietly: a condition that used to be true is
now null, so a gateway takes no flow and raises an incident. Upgrade with
your tests, and with a few real instances saved by 1.x.

## First: deploy 1.1

1.1 is 1.0 with one addition: it restores states saved by 2.0. Upgrade to
it, and deploy it, before you upgrade to 2.0, so that if 2.0 goes wrong
you can roll back to 1.1 with the instances 2.0 saved (see [Rolling
back](#8-rolling-back-to-11)). From 1.0 it needs no changes.

## 1. Gemfile and settings

- **Rails 6.1 or later.** The gems need `tzinfo` 2, as ActiveSupport
  6.1 does; 6.0's needs `tzinfo` 1, so Bundler can't install them together.
- **ActiveSupport is no longer a dependency.** An app that has it loaded,
  as a Rails app does, still has its values understood. To keep getting
  ActiveSupport values *out*, as 1.x gave (DateTime or TimeWithZone,
  ActiveSupport::Duration), say so:

  ```ruby
  FEEL.config.ruby_values = :active_support
  ```

  Without it, dates and times come out as `FEEL::DateAndTime` and
  durations as `FEEL::Duration`, which convert (`#to_time`,
  `#to_seconds`, `#to_active_support`, ...). A plain date is a `Date`
  either way.
- **Set the time zone.** Timers, cron expressions and times without a
  zone are read in `BPMN.config.time_zone`, which is UTC unless set:

  ```ruby
  BPMN.configure { |config| config.time_zone = Rails.application.config.time_zone }
  ```
- **`DMN.config` and `DMN.configure` are gone.** They never did anything:
  set functions and strict mode on `FEEL.config`.

## 2. Register your services

1.x ran a service task by making its type a Ruby constant
(`Object.const_get(type).new`). Now it runs only what you register, by
type, and a task with nothing registered **waits for a signal, silently**,
as a Zeebe job waits for a worker:

```ruby
BPMN.configure do |config|
  config.services = {
    "ChooseFortuneService" => ChooseFortuneService, # a class of callables, as before
    "send-email" => ->(variables, headers) { Mailer.deliver(variables) },
  }
end
```

`BPMN.lint(sources)` won't tell you a type has nothing registered. List
the types your models use and check each is in `services`.

A service that raises no longer raises out of `run_automated_tasks`: it is
retried (3 times by default, the task's `retries`), then raises an
**incident**, and waits. Look for `execution.incidents` where you used to
rescue, and see [Incidents](bpmn/docs/execution.md#incidents).

## 3. Results come back in new shapes

- **A decision with one output gives its value, not a hash.**
  `DMN.decide` gives `"Approved"` where it gave
  `{"approval" => "Approved"}`, and a business rule task's result variable
  holds the value: in a model, `classification`, not
  `classification.priority`. A table with several outputs still gives a
  hash. Instances saved by 1.x keep the hash (see 5), so a model that
  both kinds of instance run reads either:

  ```
  if is defined(classification.priority) then classification.priority else classification
  ```

  `BPMN.lint` doesn't catch a path on a single output's value. Search your
  models for one.
- **Hashes have String keys**, not indifferent access: `result["score"]`,
  not `result[:score]`. That's DMN results, BPMN variables, task headers,
  and what a Ruby function gets for a context. Symbols you pass in become
  Strings.
- **Numbers are decimals inside FEEL** (`0.1 + 0.2 = 0.3`, `7 / 2` is
  `3.5`) and come out as an Integer when whole, a Float otherwise.
- **`now()` is a date and time, and subtracting two dates is a duration**
  (`duration("P1D")`, not `1`). Check expressions that compared `now()`
  with a time, or did arithmetic on the days between dates.

## 4. FEEL that means something else now

- **`=` between different kinds is null**, not false: `100 = "100"`,
  `true = 1`. This is the one to look for in conditions on values a web
  form submitted, which are all text (`approved = true` is null for
  `"true"`): convert form values before signalling, as in [Values from a
  web form](bpmn/docs/execution.md#values-from-a-web-form).
- **`is defined(x)` is false** for null or a missing `x` (it was null).
- **Multi-word names end at keywords** (`and`, `or`, `in`, `if`, ...): a
  name like `order and shipping` is read whole only when it's in scope.
- **Built-ins follow the spec**: `index of` returns a list, `mode` a list,
  `day of week` a name, `round up`/`round down` round away from and
  toward zero, and more: see the CHANGELOG's FEEL entries.
- **`**` is left-associative**: `2 ** 3 ** 2` is 64.

## 5. Instances saved by 1.x

They restore and run: a state is upgraded when it's read, and written in
the new format the next time you save it. To rewrite them all at once
(it runs nothing, and fires no timers):

```ruby
Workflow.find_each do |row|
  row.with_lock do
    execution = BPMN.restore(row.sources, execution_state: row.state)
    row.update!(state: execution.serialize)
  end
end
```

What an instance started under 1.x keeps:

- **A decision with one output still gives a hash** to that instance, so
  the model it was started with runs as written (see 3).
- **Its variables are as 1.x saved them, untyped**: a date saved as
  text stays text.

And where it needs help:

- **Correlation keys.** 1.x ignored a message's correlation key, so a
  catcher it saved waiting has none. Restored, it gets its key, evaluated
  in its variables as they are then, and a message must be thrown with
  that key to reach it, as for a new instance. One whose key can't be
  evaluated (a variable that's gone) keeps none, and only a message
  thrown without a key reaches it.
- **User task dates.** A user task's assignee, candidates and due and
  follow-up dates are now evaluated once, when it activates, and saved.
  One saved waiting by 1.x evaluates them each time they're asked, so
  `=now() + duration("P2D")` keeps moving. Read the due date once and
  store it if you show it.

## 6. Models that won't load, or won't run

- **Only executable processes start** (`isExecutable="true"`), as in
  Zeebe. `start` without a `process_id` starts the one executable
  process, and raises if there are several.
- **Models that can't run raise `BPMN::InvalidDefinitions` at load**:
  references to nothing, duplicate ids, Camunda 7 conditions
  (`${approved}`), FEEL that doesn't parse, unsupported elements, XML
  that isn't well-formed. A name with a space and a keyword in it
  (`price in euros`) needs backticks in a model. That holds for an
  instance saved by 1.x too, which restores with the model it was saved
  with: until that model's FEEL is changed, `BPMN.restore` refuses it.
  Check the models your saved instances hold before you deploy 2.0.
- **Variables pass between scopes as in Zeebe**: input mappings are
  local to their activity, and an activity with output mappings passes on
  only those. See [Data Flow](bpmn/docs/data_flow.md).
- **An error nothing catches is an incident**, where it ended its path in
  1.x. A UNIQUE decision table that matches two rules is null, where it
  gave the first.
- `BPMN.lint(sources)` warns of what loads but won't run as meant. Run it
  over your models.

## 7. Renamed

No old names are kept:

- BPMN predicates lose their `is_` prefix: `automated?`, `executable?`,
  `interrupting?`, `timer?`, ...
- `FEEL::LiteralExpression#named_variables` is `#free_variables`, and
  `#named_functions` is `#called_functions`.
- `DMN::Rule#evaluate` is `#matches?`.
- `FEEL::DateAndTime#to_ruby` and `FEEL::Duration#to_ruby` are
  `#to_active_support`.

## 8. Rolling back to 1.1

1.1 restores what 2.0 saved as 1.x would have saved it: typed variables
come back as 1.x's plain JSON (a date as `"2030-01-02"`, a decimal as
`"19.99"`, a duration as seconds), and what 1.x doesn't use, such as a
catcher's correlation key, is left out.

An instance 1.x can't run as 2.0 meant raises `BPMN::ExecutionError`
saying why, and its saved state is left as it was, for 2.0 to take up
again after you roll forward: one with an incident, one partway through
a multi-instance activity, one waiting for a signal or on a repeating
timer, one compensating, or one at a receive, send or manual task. Ended
steps don't count: only where an instance still is. Rescue the error to
leave those instances alone until then.

Saved again by 1.1, a state is 1.x's, and rolled forward it's upgraded
as one (see 5): the instance keeps 1.x's decision shape, a hash, from
then on, as 1.x ran it that way, and its message catchers get their
correlation keys back as it's restored. So a model you change to read a
single output's value, as 2.0 gives it, should read either shape while
a rollback is possible: 1.1 gives that instance a hash, and so does 2.0
after it. The guard in 3 does that.
