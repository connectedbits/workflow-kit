# Data Flow

Variables live in scopes: the process, each subprocess and call activity,
and each task. An expression sees the variables of every scope from the
process down to where it is evaluated, nearer ones winning. When a scope
ends, its variables pass to the scope around it, as follows. This follows
Zeebe (Camunda 8).

## Task Results

A task's result becomes variables when the task completes:

- With a result variable (a script or business rule task), the result is
  stored under that name, whatever it is (even `false`).
- Otherwise a hash result is merged into the variables.
- Any other result is stored under the task's id, underscored
  (`ReviewOrder` becomes `review_order`).

## Input / Output Mapping

```xml
<zeebe:ioMapping>
  <zeebe:input source="=customer.name" target="sender" />
  <zeebe:output source="=payment_status" target="status" />
</zeebe:ioMapping>
```

- An input mapping makes a variable local to the activity: its expressions
  see it, but it doesn't pass to the scope around it.
- An output mapping is evaluated when the activity ends, and sees the
  activity's result and inputs. An activity with output mappings passes on
  only those; the rest of its variables, including its result, stay local.
- An activity without output mappings passes on its variables, but not its
  inputs.
- A target can be a path into a context, `customer.status`. It sets only
  the last key, keeping the context's others, and makes any context on the
  way that isn't there. An output into `customer.status` adds `status` to
  the `customer` in scope; inputs into `sender.name` and `sender.iban`
  make one local `sender` with both.
- Inputs apply in order, as in Zeebe 8.10: each input's source sees what
  the earlier ones mapped. After an input into `order.id`, a later source
  reading `order` sees the scope's `order` with that `id` over it (at
  every level, the keys inputs set win and the rest show through); after
  one into `order` itself, it sees only that. The local `order` kept is
  still the one the inputs built.
- Outputs are evaluated together, against the activity's variables, as
  in Zeebe by default: one output doesn't see another's result.

## Call Activities

```xml
<zeebe:calledElement processId="Callee" propagateAllParentVariables="true" propagateAllChildVariables="true" />
```

- `propagateAllParentVariables` (default `true`): the called process starts
  with a copy of the caller's variables, then the input mappings. When
  `false`, it sees only the input mappings.
- `propagateAllChildVariables` (default `true`): when the called process
  ends, its variables pass back to the caller. When `false`, only the output
  mappings do. As with any activity, output mappings, if present, are all
  that pass back.
