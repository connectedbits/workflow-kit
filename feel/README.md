# FEEL

A light-weight FEEL expression evaluator ruby gem.

This gem implements FEEL (Friendly Enough Expression Language) as defined in the [DMN 1.5 specification](https://www.omg.org/spec/DMN/1.5/), with some extensions from Camunda's FEEL. It passes most of the DMN TCK's FEEL tests.

FEEL expressions are parsed into an abstract syntax tree (AST) and then evaluated in a context. The context is a hash of the variables, and Ruby functions, the expression can use.

Expressions are side-effect free: there is no route from an expression to Ruby beyond the functions you give it, and each evaluation is bounded (see [Performance and limits](#performance-and-limits)). They are ideal for capturing business logic for storage in a database or embedded in DMN, BPMN, or Form documents for execution in a workflow engine.

This project was inspired by these excellent libraries:

- [feelin](https://github.com/nikku/feelin)
- [dmn-eval-js](https://github.com/mineko-io/dmn-eval-js)

Upgrading from 1.x? See [UPGRADING.md](../UPGRADING.md).

## Usage

To evaluate an expression:

```ruby
FEEL.evaluate('"👋 Hello " + name', variables: { name: "World" })
# => "👋 Hello World"
```

A slightly more complex example:

```ruby
variables = {
  person: {
    name: "Eric",
    age: 59,
  }
}
FEEL.evaluate('if person.age >= 18 then "adult" else "minor"', variables:)
# => "adult"
```

Strict mode will raise an exception if an expression references a variable that is not defined in the context.

```ruby
FEEL.configure do |config|
  config.strict = true
end

FEEL.evaluate("person.agx", variables: { person: { name: "Bob", age: 32 } })
# => raises FEEL::EvaluationError, "Identifier person.agx not found. Did you mean person.age?"
```

Calling a built-in function:

```ruby
FEEL.evaluate('sum([1, 2, 3])')
# => 6
```

Calling a Ruby function, given for every expression in `FEEL.config.functions`,
or as a variable:

```ruby
FEEL.config.functions = { "reverse" => ->(s) { s.reverse } }
FEEL.evaluate('reverse("Hello World!")')
# => "!dlroW olleH"

FEEL.evaluate("twice(3)", variables: { twice: ->(n) { n * 2 } })
# => 6
```

`FEEL.config.functions` is global, shared by every thread. Functions that
differ per call (per tenant, say) go with the call:

```ruby
FEEL.evaluate("discount(price)", variables: { price: 100 }, functions: tenant.feel_functions)
DMN.decide("total", definitions_xml:, variables:, functions: tenant.feel_functions)
```

A number comes out as an Integer when it is whole, and otherwise a Float.
FEEL computes in 34-digit decimals, as the spec says, so `0.1 + 0.2` is
`0.3`.

An expression that doesn't parse raises `FEEL::SyntaxError`, saying where
and why, with the place as `line`, `column` and `position`:

```ruby
FEEL.evaluate("sum([1, 2)")
# => raises FEEL::SyntaxError, 'Invalid expression "sum([1, 2)": expected "]", got ")" at line 1, column 10'
```

To check an expression before it's stored, keep a `FEEL::LiteralExpression`:

```ruby
expression = FEEL::LiteralExpression.new(text: "price * quantity")
expression.valid?   # => true
expression.validate! # raises FEEL::LiteralExpression::Invalid, with the reason, for one that isn't
expression.evaluate(price: 2, quantity: 3) # => 6
```

FEEL computes in decimal, to 34 digits. `evaluate` converts the result
for Ruby: a number that isn't whole comes out as a Float, which keeps
about 16. `evaluate_feel` gives the value as FEEL holds it, a BigDecimal
for a number, and FEEL's own dates, times and durations, so the result
keeps every digit and can be passed on to another expression as it was:

```ruby
share = FEEL::LiteralExpression.new(text: "total / 3")
share.evaluate(total: 100)      # => 33.333333333333336 (a Float)
share.evaluate_feel(total: 100) # => 0.3333333333333333333333333333333333e2 (a BigDecimal)
```

`now()` and `today()` read the system clock (`Time.current` with
ActiveSupport), or one you give, for tests or a simulation:

```ruby
FEEL.config.clock = -> { Time.utc(2030, 1, 2) }
FEEL.evaluate("today()") # => Wed, 02 Jan 2030
```

`FEEL.config` is global, so a test that sets the clock (or any other
setting) should put it back, or the tests after it run in 2030 too:

```ruby
after { FEEL.config.clock = nil } # nil is the system clock again
```

### Performance and limits

Parsing is most of what evaluating costs (around a millisecond, against
microseconds to evaluate), so parsed expressions are kept: the last 1,000
used, shared by every thread. Evaluating the same text again, through
`FEEL.evaluate`, a new `LiteralExpression` or a DMN model, doesn't parse
it again. `FEEL.config.parse_cache_size` sets how many; 0 keeps none.

So that an expression that runs away fails instead of holding a worker,
each evaluation is bounded, generously:

```ruby
FEEL.config.max_steps = 1_000_000 # items of for, filters, some/every and ranges, and function calls; about a second
FEEL.config.max_length = 100_000  # characters of expression text
FEEL.config.max_size = 10_000_000 # characters of text, or items of a list, a value may have
FEEL.config.regexp_timeout = 1.0  # seconds a pattern of matches, replace, split or extract may take (Ruby 3.2+)
FEEL.evaluate("for x in 1..1000000000 return x")
# => raises FEEL::EvaluationError, "The expression took more than 1000000 steps (FEEL.config.max_steps)."
```

Set any to `nil` for no limit. An expression nested too deeply for
Ruby's stack (around 30 brackets deep) raises `FEEL::SyntaxError`, and
recursion too deep `FEEL::EvaluationError`, rather than `SystemStackError`.

A date comes out as a Ruby `Date`. Ruby has no type for a date and time
with a zone ID, a duration, or a time of day without a date, so those come
out as FEEL's own `FEEL::DateAndTime`, `FEEL::Duration` and
`FEEL::TimeOfDay`. They compare, print as ISO 8601 and write that to JSON,
and convert: `DateAndTime#to_time` (in its zone, for a zone ID like
`@Europe/Paris`), `#to_datetime` and `#to_date`; `Duration#to_seconds` for
days and time, and `#to_months` for years and months.

```ruby
FEEL.evaluate('date("2024-01-31") + duration("P1D")')
# => Thu, 01 Feb 2024
FEEL.evaluate('time("10:30:00+02:00")')
# => 10:30:00+02:00 (a FEEL::TimeOfDay)
FEEL.evaluate("due - today()", variables: { due: Date.new(2030, 1, 1) }).to_seconds
# => the seconds until then
```

In an app with ActiveSupport, `FEEL.config.ruby_values = :active_support`
gives a date and time as a `DateTime`, or an `ActiveSupport::TimeWithZone`
when it has a zone ID, and a duration as an `ActiveSupport::Duration`, to
the caller and to Ruby functions. Either way, `#to_active_support` converts
one value.

Going in, a `Date` is a date; a `Time`, `DateTime` or
`ActiveSupport::TimeWithZone` a date and time; an `ActiveSupport::Duration`
a duration; and FEEL's own values themselves. FEEL keeps its two kinds of
duration apart: years and months, and days and time. An
`ActiveSupport::Duration` that mixes them, like `1.month + 1.day`, becomes
days and time, counting its seconds.

To evaluate a unary tests:

```ruby
FEEL.test(3, '<= 10, > 50')
# => true
```

```ruby
FEEL.test("Eric", '"Bob", "Holly", "Eric"')
# => true
```

To get a list of variables or functions used in an expression:

```ruby
FEEL::LiteralExpression.new(text: 'person.first_name + " " + person.last_name').free_variables
# => ["person.first_name", "person.last_name"]
```

```ruby
FEEL::LiteralExpression.new(text: 'sum([1, 2, 3])').called_functions
# => ["sum"]
```

```ruby
FEEL::UnaryTests.new(text: '> speed - speed_limit').free_variables
# => ["speed", "speed_limit"]
```

## Supported Features

### Data Types

- [x] Boolean (true, false)
- [x] Number (integer, decimal)
- [x] String (single and double quoted)
- [x] Date, Time, Duration (ISO 8601)
- [x] List (array)
- [x] Context (hash)

### Expressions

- [x] Literal
- [x] Path
- [x] Arithmetic
- [x] Comparison
- [x] Function Invocation
- [x] Positional Parameters
- [x] If Expression
- [x] For Expression
- [x] Quantified Expression (`some`, `every`)
- [x] Filter Expression
- [x] Disjunction and Conjunction (`or`, `and`)
- [x] Instance Of
- [x] Function Definition

### Unary Tests

- [x] Comparison
- [x] Interval/Range (inclusive and exclusive)
- [x] Disjunction
- [x] Negation
- [x] Expression (`? > 3`)

### Built-in Functions

- [x] Conversion: `string`, `number`, `date`, `time`, `date and time`, `duration`, `years and months duration`, `range`, `context`
- [x] Boolean: `not`, `is`, `is defined`, `get or else`
- [x] String: `substring`, `substring before`, `substring after`, `string length`, `upper case`, `lower case`, `contains`, `starts with`, `ends with`, `matches`, `replace`, `split`, `strip`, `extract`
- [x] Numeric: `decimal`, `floor`, `ceiling`, `round`, `abs`, `modulo`, `sqrt`, `log`, `exp`, `odd`, `even`, `random number`
- [x] List: `list contains`, `count`, `min`, `max`, `sum`, `product`, `mean`, `median`, `stddev`, `mode`, `all`, `any`, `sublist`, `append`, `concatenate`, `insert before`, `remove`, `reverse`, `index of`, `union`, `distinct values`, `duplicate values`, `flatten`, `sort`, `string join`
- [x] Context: `get entries`, `get value`, `get keys`
- [x] Temporal: `now`, `today`, `day of week`, `day of year`, `month of year`, `week of year`
- [x] Range: `before`, `after`, `meets`, `met by`, `overlaps`, `overlaps before`, `overlaps after`, `finishes`, `finished by`, `includes`, `during`, `starts`, `started by`, `coincides`

## Installation

Execute:

```bash
$ bundle add "feel"
```

Or install it directly:

```bash
$ gem install feel
```

### Setup

```bash
$ git clone ...
$ bin/setup
$ cd feel
$ bin/rake
$ bin/guard
```

## Development

The grammar is written with [Parslet](https://kschiess.github.io/parslet/): rules in `lib/feel/parser.rb`, the transform to AST nodes in `lib/feel/transform.rb`, and the nodes, which evaluate themselves, in `lib/feel/ast/`. The [Parslet getting started guide](https://kschiess.github.io/parslet/get-started.html) is a good place to start.

## License

The gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).

Developed by [Connected Bits](http://www.connectedbits.com)
