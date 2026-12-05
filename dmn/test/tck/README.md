# DMN TCK

The test cases of the [DMN TCK](https://github.com/dmn-tck/tck) (compliance
levels 2 and 3), run through `DMN.decide`:

```bash
bundle exec rake tck                     # all the test cases (also part of `rake`)
bundle exec rake tck FILTER=0072-feel-in # the test cases of some folders
bundle exec rake tck:accept              # accept the current failures as expected
bundle exec rake tck:update              # update the test cases (REVISION=commit)
```

`cases/` holds the models (`.dmn`) and test cases (`*-test-*.xml`) of the TCK
at the revision in `cases/REVISION` (Apache License 2.0, `cases/LICENSE`).

The runner (`runner.rb`) loads each model with `DMN.definitions_from_xml` and
evaluates every expected result with `DMN.decide`, passing the test case's
inputs as variables. It measures the engine as an application uses it, so a
test case fails when the model uses something the engine doesn't support yet
(business knowledge models, contexts, invocations, hit policies beyond FIRST
and UNIQUE, typing) as well as when FEEL gets an expression wrong. Numbers are
compared as the TCK runners do: with a difference below 0.00000001.

`expected_failures.txt` lists the test cases that are expected to fail, with
the reason. `rake tck` fails if another test case fails (a regression) or if a
listed one passes (then remove it from the list with `rake tck:accept`). The
results of the last run are in `tmp/tck_results.tsv`.

Not run: decision service invocations.

## Credit

The TCK setup (the vendored cases, `rake tck:update`, the expected-failures
workflow and much of the runner) comes from Dmitry Arkhipov
([@ekzobrain](https://github.com/ekzobrain))'s fork,
[ekzobrain/workflow-kit](https://github.com/ekzobrain/workflow-kit). His runner
translates the models into FEEL to measure FEEL alone; this one evaluates
them with DMN instead.
