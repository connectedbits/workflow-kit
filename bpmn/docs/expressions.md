# Expressions

Expressions are evaluated at execution time to make decisions. They are frequently used to conditionally take a sequence flow but can also be used to determine a value dynamically (for example which process to call from a CallActivity). As in Zeebe, an expression is FEEL, written after an `=`: `=amount > 100`. Text without the `=` is a static value.

[Try FEEL](https://nikku.github.io/feel-playground)

Required Expressions:
- Sequence flow out of an exclusive or inclusive gateway: condition (a model whose condition isn't `=...`, as Camunda 7's `${...}`, is refused when it loads)
- Message catch event/receive task: correlation key (null raises an incident)
- Multi-instance activity: input collection, output element, completion condition
- Input/output variable mappings: source

Optional Expressions (conditions can be used in place of a static value):
- Call activity: process id
- Timer catch event: date, duration or cycle (a value that isn't one raises an incident; static text is checked when the model loads)
- Service task: job type
- Business rule task: decision id

Not yet evaluated: a message name or job retries written as an expression.

An expression sees the variables of every scope from the process down to where it is evaluated, nearer ones winning: a gateway inside a subprocess sees the subprocess's variables and the process's. See [Data Flow](data_flow.md).

## Sequence Flow

A sequence flow represents the transition in a process from one step to another. Sequence flows can specify conditions that are checked to determine if the path should be taken.