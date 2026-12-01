# Test framework APIs copy an existing test framework

Each API added to the test framework, or changed in it, copies a feature of
an established test framework: pytest by default, and another framework only
where pytest has nothing similar. This covers the Lua contract that mods
write tests against (`registerTest`'s fields, `fixtures.lua`, `steps.lua`)
and the `test-harness` CLI. For example, `expectFail` is pytest's
`xfail(strict=True)`. A Lua error is usually a bare string, with no type
for `xfail`'s `raises=` to narrow by, so its pattern string narrows by
message instead, as `pytest.raises`'s `match=` does.

A reader who knows pytest then already knows what the API does, including
the corner cases pytest settled long ago, such as whether an unexpected pass
fails the suite. Each API's doc comment names the feature it copies, so the
model's own documentation explains it, and this repo documents only where
the two differ.

An API that departs from its model, or that no framework has (the no-beat
**Steps**, ADRs 0013 and 0014), needs an ADR saying why. An API that copies
its model needs none: the model is the explanation.

## Considered options

* **Design each API from this repo's needs alone.** We did this, and
  dropped it. Each API brought vocabulary a reader had to learn from our
  docs alone, and the APIs reworked to match pytest read better than the
  ones they replaced.

## Consequences

* APIs written before this decision come into line when a change touches
  them, not in one sweep.
