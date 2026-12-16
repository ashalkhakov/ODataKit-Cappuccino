# ODataKit for Cappuccino

A translation of ODataKit's client (`../ODataKit`, LGPL-2.1-or-later) into
Objective-J: Core Data over an OData v4 service, as a store of FreeCoreData
for Cappuccino (`../FreeCoreData-Cappuccino`). `ODataKit/` is the
framework, `Tests/` its OJTest suite. `docs/DESIGN.md` has the decisions
and what is translated; keep it current.

## Translating

- A file here is the translation of the file of the same name in
  `../ODataKit/Source/ODataKit` or `../ODataKit/Source/ODataIncrementalStore`
  (and `ODataSignIn.j`, of `../ODataKit/Source/ODataSync`)
  (`.j` for `.m`; the header's comments go with the methods). ODataKit's
  class, method and constant names are kept; Foundation's and Core Data's
  are Cappuccino's (`CP` for `NS`). Keep classes, methods and their order
  one to one, so an ODataKit commit can be carried over as a diff.
- Each file starts with the header the others have: what it is translated
  from, ODataKit's copyright line, `SPDX-License-Identifier:
  LGPL-2.1-or-later`.
- A class comes with its tests, translated from `../ODataKit/Tests`.
  `node ../FreeCoreData-Cappuccino/Scripts/xctest2ojtest.js <Tests.m>`
  writes a first draft (OJTest: `assert:equals:` takes the expected value
  first; the class is named as its file, `…Test`). ODataKit arbitrates:
  when a translated test is red, the translation is wrong, not the test.
- What is left for later is marked `// LATER: <what>` where it would be,
  and a test that needs it is kept, named `later_test…`.
- `../FreeCoreData-Cappuccino/CLAUDE.md` lists Objective-J's traps (no dot
  syntax, a `CPDictionary`'s keys are strings, a message to nil answers
  nil, a function declared in a method, `class_addMethod`). They apply
  here.
- An error comes back through `@ref`: `- (id)thing:(@ref)error`, set with
  `@deref(error) = …` after `if (error)`.
- JavaScript has one number type: an Edm.Int64 or Edm.Decimal beyond 2^53
  is kept as ODataKit keeps it only where a `CPDecimalNumber` holds it.
- There is one thread and nothing may wait: no locks, and no method that
  blocks for the network. A request is an `ODataExchange`, which tells
  its target when it is done.
- A bug in FreeCoreData for Cappuccino is fixed there (see that
  repository's `CLAUDE.md`), not worked around here. One in Cappuccino is
  fixed in the fork (`../Cappuccino-fork`); until it is, the workaround is
  marked `// CAPPUCCINO: <what>` and listed in `docs/DESIGN.md`.

## Testing

```sh
Scripts/setup.sh            # once: Frameworks/ from ../FreeCoreData-Cappuccino
Scripts/run-tests.sh        # every Tests/*Test.j; -v shows the failures
Scripts/run-tests.sh -v Tests/ODataValueTest.j
```

`Examples/Catalog` is the sample application, in a browser against a
running `ois-serve`; `node Examples/Catalog/check.js` drives it in a
headless Chromium (see its `README.md`). Run it after a change to the
transport or the store's asynchronous side.

The tests run under Node. ODataKit's recorded request/response pairs
(`../ODataKit/Tests/Snapshots`) are read where they are, and
`Tests/Fixtures/Catalog.momd` is ODataKit's `Examples/Catalog` model
compiled by FreeCoreData's momc (`momc --xml`).
