# Design

ODataKit for Cappuccino is a translation of ODataKit's client, file by
file (see `CLAUDE.md` for how). This file says what was decided, what each
object is for, and what is not here yet.

## Decisions

- **A store that takes its time.** ODataKit's store asks its service
  inside `-executeRequest:withContext:error:` and waits. A browser cannot
  wait, so this store follows the contract FreeCoreData for Cappuccino has
  for such stores (`CPIncrementalStore.j`): it is asked to *prepare* a
  fetch, a save, a row or a relationship, calls the handler later, and
  then answers the synchronous method at once from what it read. `nil`
  from `-newValuesForObjectWithID:…` or `-newValueForRelationship:…` means
  "not read yet". The methods that talk to the service are written again
  around a completion function and are marked "port only"; the rest is
  ODataKit's, in its order.
- **$metadata is read before the store is made.** The coordinator asks the
  class (`+_prepareStoreAtURL:options:completionHandler:`) when the store
  is added with a description. Added at once
  (`-addPersistentStoreWithType:…`) the store opens without a schema: no
  `$select`, OData 4.0 syntax, nothing checked against the service.
- **A save's POSTs are the save's.** ODataKit posts new objects in
  `-obtainPermanentIDsForObjects:error:`; here the prepared save posts
  them, and that method answers from what the POSTs gave.
- **A save is one change set.** As in ODataKit, a save of two or more
  requests is one `$batch` change set, so it takes effect whole or not at
  all; a service that refuses `$batch` itself gets the requests one at a
  time from then on. The POSTs go first and one at a time, each needing
  the key the one before it was given: an insert that succeeds is not
  undone by the change set after it failing (its key stands, and the next
  save writes over what was posted).
- **JSON at the wire is plain JavaScript**; the value coder's JSON is
  `CPDictionary`, `CPArray` and `CPNull`, as NSJSONSerialization's.
  `OISJSONObjects()` turns the first into the second where a payload's
  value goes to the coder, and `OISJSONText()` writes either as text.
- **Bodies are strings**: an exchange's data, a request's body, a resource
  identifier's `data`, `$metadata`. A stream alone is bytes: its download
  asks with `Accept: */*`, which `ODataXHRTransport` answers with a
  `Uint8Array`, and its upload's body goes as it is given.
- **A stream is kept in memory.** ODataKit keeps a downloaded stream in a
  file of its stream directory; a page has no files, so the store keeps
  the bytes for as long as it is open and their media ETag is current, and
  `ODataStreamTransfer` gives `data` where ODataKit's gives `fileURL`.
- **A batch request is prepared by its sender.** A context hands a
  `CPBatchUpdateRequest` or a `CPBatchDeleteRequest` straight to
  `-executeRequest:withContext:error:`, to be answered at once, and has
  no asynchronous way round as a fetch and a save have. So the
  application asks the store first, `[store prepareRequest:batch
  withContext:context completionHandler:]`, and executes the same request
  through the context in the handler: the PATCH or DELETE is sent when the
  request is prepared, and its result is kept for the request, once. One
  executed without that is refused. A history request needs no service
  and is answered at once.
- **The history is the store's, in memory.** With
  `CPPersistentHistoryTrackingKey` each save, batch update, batch delete
  and read of the service's changes is a transaction (`ODataHistory.j`);
  it lasts as long as the store, as ODataKit's does.
- **What a key path goes through is read first.** Grouping, aggregating
  and computing here (where the service has no `$apply` or `$compute`)
  read each row's `category.name` from the rows the store keeps;
  ODataKit's objects fetch what is missing as they are asked, and here
  the store reads it before it answers (`-_valuesAtKeyPaths:…`).
- **An answer turns the run loop.** An answer comes from the network, not
  from an event of the user's, and in a browser no one turns Cappuccino's
  run loop for it; what the store's callers leave there (a context's
  pending changes and their notification, a view's layout) would wait for
  the next click. `ODataXHRTransport` turns it after each answer, as
  `CPURLConnection` does for its own. It also leaves out the headers a
  browser keeps to itself (`User-Agent`), which Chromium refuses with an
  error in the console instead of an exception.
- **XML is read here.** Cappuccino has no XML parser and the tests run
  under Node, which has no DOMParser: `OISXML.j` has a small reader, and
  an `OISXMLParser` with NSXMLParser's delegate methods.

## Roles

| Object | Role | Knows / decides / does | Works with |
|---|---|---|---|
| `ODataIncrementalStore` | coordinator | Knows the rows, members, ETags, edit links and streams it has read, what the service does not serve of each object, and each tracked set's rows and delta link. Decides the order of a save's requests, whether a batch update or delete is one request (`$filter(@f)/$each`) or one for each object, what a failure means (a 412 or 404 is a save conflict), what the service's Capabilities let it send and what is then done here (sorting, paging, counting, grouping, computing), and what a save may not send (`Validation.*`). Prepares fetches, rows, relationships and saves, then answers Core Data from what it read; posts the service's `Core.Messages` as a notification; reads what changed at the service. | client, mapper, query builder, schema, `ODataAggregation` |
| `ODataHistoryLog` | structurer | Knows the store's transactions, in order, and the number of the last. Makes a transaction of the changes it is given (`ODataHistoryTransaction`, its `ODataHistoryChange`s and `ODataHistoryToken`: information holders). Decides which transactions a history request's anchor selects, answers them as the request's result type asks, and forgets those a purge names. | store, the port's history request |
| `ODataStreamTransfer` | service provider | One download, upload or removal of an object's stream, or a new media entity made by its stream; tells its target when it is done, with the bytes, the content type, the media ETag or the error. | store |
| `ODataClient` | service provider | Sends a request with the configuration's headers and reports the response or the error to a target. Sends requests as one change set of a `$batch`, multipart or JSON, and reports a response a request, or the error of the one that failed. Makes a JSON request with its ETag. | configuration, transport, `ODataExchange`, `ODataBatchPart` |
| `ODataBatchPart` | information holder | One HTTP message of a batch: a request or a response, its headers, body and Content-ID. `ODataBatch.j`'s functions write and read the bodies. | client |
| `ODataExchange` | information holder | One request and what came of it; tells its target once. | transport, client |
| `ODataXHRTransport` | interfacer | Starts an exchange over XMLHttpRequest and finishes it. Knows which headers a browser keeps to itself, and leaves them out there. Turns the run loop after an answer. Anything answering `-startExchange:` is a transport. | `ODataExchange` |
| `ODataConfiguration` | information holder | The service root, credentials, versions and options; signs a request. | client, schema's authorizations |
| `ODataSchema` and its types | information holder | What `$metadata` declares: types, sets, keys, navigation, annotations, capabilities, authorizations. | `OISXMLParser` |
| `ODataPropertyMapper` | service provider | Decides the wire name of an entity, attribute or relationship, an entity's key and set, and whether the model matches the schema. | model, schema, value coder |
| `ODataValueCoder` | service provider | Turns a Core Data value into its JSON and its URL literal, and back, by Edm type. | schema |
| `ODataPredicateTranslator` | service provider | Turns a `CPPredicate` into a `$filter` expression, or says it cannot. | mapper, expressions |
| `ODataQueryBuilder` | service provider | Decides the query options and URL of a fetch, a read by key and a relationship. | mapper, translator, `ODataQueryOptions` |
| `ODataExpression`, `ODataQueryOptions`, `ODataApply` | structurer | The OData URL grammar: parse, hold and write expressions and options. | `OISLexer` |
| `ODataResourceIdentifier` | information holder | An entity's set and key; its canonical path; the reference object of an object ID. | value coder |

Controllers are the application's; nothing here presents anything.
`Examples/Catalog` is such an application, and its `README.md` says which
of its objects does what.

## Not here yet

Marked `// LATER: <what>` where it would be, and tests that need it are
kept as `later_test…`.

- The retries the synchronous client has: without `$expand` casts after a
  400 or 501, of a repeatable request, and with refreshed credentials
  after a 401.
- `ODataModelBuilder` (a model from a schema, and its version check),
  `ODataCSDL` (CSDL in JSON), `ODataRegex` (LIKE and MATCHES are refused),
  `ODataFunctionExpression` and `ODataSortDescriptor`.
- In the store: tracing (OTelKit's spans, here and in the client), keys
  the client gives, and `Repeatability.Supported`. Of the
  `Validation` vocabulary the store checks `MultipleOf` and `Constraint`
  before it sends; the rest (`Minimum`, `Pattern`…) is the generated
  model's validation in ODataKit, so `ODataModelBuilder`'s.
- The service side (`ODataService`, `ODataPredicateBuilder`), which most of
  `ODataPredicatePairTest.j` needs.
- A page on another origin than its service: the service has to answer
  the browser's preflights, and `ois-serve` answers OPTIONS with 405
  unless it is given a CORS stage. `Examples/Catalog` runs in a browser on
  its service's origin (its `serve.js` passes `/odata/` on), and
  `Scripts/live-check.sh` runs the store against a running `ois-serve`
  over Node's XMLHttpRequest, which has no CORS.
- A translation of ODataKit's `ODataXMLTests.m`.

## Differences from ODataKit

- An Edm.Int64 beyond 2^53 is rounded (a JavaScript number); an Edm.Decimal
  keeps its digits in a `CPDecimalNumber`. A date keeps milliseconds.
- A whole number counts as an integer where ODataKit asks a number's type.
- Blocks are functions; out-parameters are `@ref`; the classes' private
  state has accessors, there being no class extensions.
- A boolean key literal is `true`, where ODataKit's is `1`.
- What waits in ODataKit answers later here, with ODataKit's name where
  one fits: `-fetchRemoteChangesWithCompletionHandler:` (the notification,
  or the error), `-performTemporalAction:…completionHandler:` (the slices,
  or the error), and `ODataStreamTransfer`'s target and action, which are
  ODataKit's own; its `-download:`, `-uploadFile:contentType:error:` and
  `-remove:` are not here. An upload is `-uploadData:contentType:target:
  action:` (a string, a `Uint8Array`, an `ArrayBuffer` or a `Blob`), and
  `-removeWithTarget:action:` is the port's.
- The history classes subclass FreeCoreData's concrete ones and answer
  every getter themselves, as ODataKit's do; a history request's anchors
  are read by the port's public accessors, where ODataKit reads each
  platform's private ones. A batch update's `propertiesToUpdate` is keyed
  by names (a `CPDictionary`'s keys are strings).
- `ODataIncrementalStoreStreamDirectoryOption` is kept for its name and
  does nothing.
- The store's tests of capabilities, messages, grouping, computing,
  dynamic properties, streams and what is not served are ODataKit's
  `ODataServiceTests.m` cases asked of a service written down in the test
  (`Tests/ODataStoreFeaturesTest.j`, `Tests/OISScriptedTransport.j`), there
  being no `ODataService` here to ask.

## Cappuccino

What the translation found in Cappuccino's Foundation and its compiler is
fixed in the fork (`../Cappuccino-fork`, branch `patched`), which the
tests' Foundation is built from. What is not fixed there yet, or not
where the tests run, is marked `// CAPPUCCINO:` where it is worked
around, and the mark goes with the fix:

- A `CPDictionary` breaks on the key `__proto__`, and an empty `CPData`
  throws on `-length`. Both are fixed in the fork, but they are the
  Objective-J runtime's (`CFDictionary.js`, `CFData.js`), and under Node
  the runtime is the `@objj/runtime` package's own copy of those files.
- No `CPURLCredential` (`ODataConfiguration.j` has one: a user and a
  password), and no `CPURLComponents`: a URL's query is changed by hand.
- `-[CPURL path]` keeps the percent escapes `NSURL`'s resolves, and takes
  an `@` in the path for the end of a user's name:
  `…/Products/$filter(@f)/$each` has the path `/$each`. The text of the
  URL is right, and is what is sent; the tests' transport reads the path
  from it.
- The predicate parser: a key path of a variable (`$s.city`) or of a
  subquery (`SUBQUERY(…).@count`) is a key path expression whose operand
  is the variable or the subquery, where Cocoa's is a `valueForKeyPath:`
  function expression. So a key path expression is the evaluated object's
  only when its operand is (`OISIsKeyPathExpression`).
- A `CPDecimalNumber` and a plain number of the same value are not
  `-isEqual:`, so a `CPSet` counts them as two (`OISCountDistinct`).
- The compiler writes `(a ? b : c) ? d : e` as `a ? b : (c ? d : e)`, and
  a trailing `//` comment on an ivar line with `@accessors` can stop a
  file loading.

The marks in `ODataSchema.j` are of the language, not of a bug: an ivar
starts nil, a message to nil answers nil, and `a ?: b` is not `a || b`.
