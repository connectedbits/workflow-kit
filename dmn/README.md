# DMN

A light-weight DMN (Decision Model and Notation) business rule ruby gem.

This gem depends on the [FEEL](https://github.com/connectedbits/workflow-kit/tree/main/feel) gem to evaluate DMN decision tables and expressions.

Upgrading from 1.x? See [UPGRADING.md](../UPGRADING.md).

## Usage

![Decision Table](docs/media/decision_table.png)

To evaluate a DMN decision table:

```ruby
variables = {
  violation: {
    type: "speed",
    actual_speed: 100,
    speed_limit: 65,
  }
}
result = DMN.decide('fine_decision', definitions_xml: fixture_source("fine.dmn"), variables:)
# => { "amount" => 1000, "points" => 7 }
```

`decide` gives the decision's value, as DMN and Zeebe define it. A table
with several outputs gives a hash of them by name, as above; a table with a
single output gives its value alone (`"Approved"`), and a literal
expression its value. A multiple hit policy (COLLECT, RULE ORDER, OUTPUT
ORDER) gives a list of those, and no match gives `nil`. A decision
service's or business knowledge model's value is likewise its value.

Parsed definitions can be stored as JSON and loaded back without the XML:

```ruby
json = DMN.definitions_from_xml(fixture_source("fine.dmn")).as_json.to_json
DMN.decide('fine_decision', definitions_json: json, variables:)
```

`definitions_json` (and `DMN.definitions_from_json`) takes a JSON string or
a hash, with symbol or string keys.

A model that imports others needs their definitions, which it finds by
namespace. An imported model's input data go under the import's name:

```ruby
people = DMN.definitions_from_xml(File.read("people.dmn"))
greetings = DMN.definitions_from_xml(File.read("greetings.dmn"), imports: [people])
greetings.evaluate("greeting", variables: { people: { person: { name: "Ann" } } })
```

## Supported Features

- [x] Parse DMN XML documents
- [x] Evaluate DMN Decision Tables, with every hit policy (Unique, Any, Priority, First, Output order, Rule order, Collect with sum, count, min or max) and default output entries
- [x] Evaluate dependent DMN Decision Tables
- [x] Evaluate Expression Decisions
- [x] Boxed expressions: contexts, invocations, lists, relations, function definitions, conditionals, filters, and for, some and every iterators
- [x] Business knowledge models, called from FEEL or a boxed invocation
- [x] Decision services, evaluated by name or called from FEEL
- [x] Item definitions and typeRefs, with DMN's implicit conversions (to and from singleton lists, date to date and time), and null for a value that doesn't conform to the type. An item definition's `allowedValues` and `typeConstraint` aren't checked, by `instance of` (as the DMN TCK expects) or on a decision's result: a `tRisk` of `"LOW", "HIGH"` lets `"EXTREME"` through. Test the value in the model if it matters.
- [x] Imports of other DMN models

## Installation

Execute:

```bash
$ bundle add "dmn"
```

Or install it directly:

```bash
$ gem install dmn
```

### Setup

```bash
$ git clone ...
$ bin/setup
$ cd dmn
$ bin/rake
$ bin/guard
```

## License

The gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).

Developed by [Connected Bits](http://www.connectedbits.com)
