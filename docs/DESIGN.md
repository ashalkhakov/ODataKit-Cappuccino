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
- **A batch request is executed with a handler.** `-[CPManagedObjectContext
  executeRequest:error:]` is to answer at once, which this store cannot,
  so a `CPBatchUpdateRequest` or a `CPBatchDeleteRequest` is executed with
  the port's `[context executeRequest:batch completionHandler:]`: the
  store is asked to prepare it (the PATCH or DELETE is sent then, and its
  result kept for the request, once), and the context executes it when it
  has. One executed without being prepared is refused. A history request needs no service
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
- **Signing in is the browser's way.** ODataKit's `ODataSignIn` signs in
  to OpenID Connect by the device flow, for apps with no browser of their
  own. A page is in a browser, and signs in by the authorization code
  flow with PKCE: `-begin` sends the page to the identity provider, which
  sends it back to `-redirectURL` with a code, and the page, loaded
  again, hands its address to `-finishWithURL:`, which exchanges the code
  for the tokens. What the exchange needs (the verifier, the state, the
  token endpoint) is kept with the tokens while the page is away. Nothing
  waits for a refresh: the provider answers with the token it has, and
  refreshes it a minute before it runs out and after the service refuses
  it. Tokens are kept in `localStorage` (`ODataSecretStore`), or any
  object answering `ODataSecretStoring`.
- **XML is read here.** Cappuccino has no XML parser and the tests run
  under Node, which has no DOMParser: `OISXML.j` has a small reader, and
  an `OISXMLParser` with NSXMLParser's delegate methods.

## Roles

| Object | Role | Knows / decides / does | Works with |
|---|---|---|---|
| `ODataIncrementalStore` | coordinator | Knows the rows, members, ETags, edit links and streams it has read, what the service does not serve of each object, and each tracked set's rows and delta link. Decides the order of a save's requests, whether a batch update or delete is one request (`$filter(@f)/$each`) or one for each object, what a failure means (a 412 or 404 is a save conflict), what the service's Capabilities let it send and what is then done here (sorting, paging, counting, grouping, computing), and what a save may not send (`Validation.*`). Prepares fetches, rows, relationships and saves, then answers Core Data from what it read; posts the service's `Core.Messages` as a notification; reads what changed at the service. | client, mapper, query builder, schema, `ODataAggregation` |
| `ODataHistoryLog` | structurer | Knows the store's transactions, in order, and the number of the last. Makes a transaction of the changes it is given (`ODataHistoryTransaction`, its `ODataHistoryChange`s and `ODataHistoryToken`: information holders). Decides which transactions a history request's anchor selects, answers them as the request's result type asks, and forgets those a purge names. | store, the port's history request |
| `ODataStreamTransfer` | service provider | One download, upload or removal of an object's stream, or a new media entity made by its stream; tells its target when it is done, with the bytes, the content type, the media ETag or the error. | store |
| `ODataOperationCall` | service provider | One call of a service's action or function, on an object, an entity's collection or the service. Finds the operation in the schema, decides where it is called and how its parameters are written, and turns what it returns into objects of the context or values; tells its target when it is done, with the result or the error. | store, schema, mapper, client |
| `ODataClient` | service provider | Sends a request with the configuration's headers and reports the response or the error to a target. Decides what is sent again: without `$expand` casts after a 400 or 501, a repeatable request that got no answer, and with refreshed credentials after a 401. Sends requests as one change set of a `$batch`, multipart or JSON, and reports a response a request, or the error of the one that failed. Makes a JSON request with its ETag. | configuration, transport, `ODataExchange`, `ODataBatchPart` |
| `ODataBatchPart` | information holder | One HTTP message of a batch: a request or a response, its headers, body and Content-ID. `ODataBatch.j`'s functions write and read the bodies. | client |
| `ODataExchange` | information holder | One request and what came of it; tells its target once. | transport, client |
| `ODataXHRTransport` | interfacer | Starts an exchange over XMLHttpRequest and finishes it. Knows which headers a browser keeps to itself, and leaves them out there. Turns the run loop after an answer. Anything answering `-startExchange:` is a transport. | `ODataExchange` |
| `ODataConfiguration` | information holder | The service root, credentials, versions and options; signs a request. | client, schema's authorizations |
| `ODataSignIn` | service provider | Knows what the service asks to be signed in with (from `$metadata`'s Authorization vocabulary), the issuer, and the tokens or the user and password it keeps. Decides whether an address the page came back with is its own (the state), and when the access token is refreshed. Sends the page to the identity provider, exchanges the code it comes back with for the tokens, refreshes them, and answers a configuration's requests for credentials. `ODataSecretStore` (an interfacer) keeps them in `localStorage`. | configuration, schema, transport, its delegate, a secret store |
| `ODataSignedTransport` | interfacer | Signs each request it is given with a configuration's credentials, as the client signs its own, and sends it on another transport. Decides whether a refusal (401) is sent once more with a fresh token. Hands every other answer back as it came. For what sends its own requests (ORMKit's `ORMFormService`). | configuration, the transport it sends on |
| `ODataSchema` and its types | information holder | What `$metadata` declares: types, sets, keys, navigation, annotations, capabilities, authorizations. | `OISXMLParser` |
| `ODataPropertyMapper` | service provider | Decides the wire name of an entity, attribute or relationship, an entity's key and set, and whether the model matches the schema. | model, schema, value coder |
| `ODataValueCoder` | service provider | Turns a Core Data value into its JSON and its URL literal, and back, by Edm type. | schema |
| `ODataGeographyPoint` | information holder | A point on the Earth (Edm.GeographyPoint): its latitude, longitude and altitude. Reads and writes itself as GeoJSON and as well-known text, and measures the great circle to another. `ODataGeographyPointTransformer` archives one for a Transformable attribute; `ODataGeoDistanceExpression` is `geo.distance` in a predicate or an ordering. | value coder, translator, builder |
| `ODataPredicateTranslator` | service provider | Turns a `CPPredicate` into a `$filter` expression, or says it cannot. | mapper, expressions |
| `ODataQueryBuilder` | service provider | Decides the query options and URL of a fetch, a read by key and a relationship. | mapper, translator, `ODataQueryOptions` |
| `ODataExpression`, `ODataQueryOptions`, `ODataApply` | structurer | The OData URL grammar: parse, hold and write expressions and options. | `OISLexer` |
| `ODataPredicateBuilder` | service provider | Turns a parsed `$filter` into a `CPPredicate` and a `$orderby` into sort descriptors, or says why not (400, 501): the translator's other half. | mapper, expressions, `ODataRegex` |
| `ODataStorePredicate` | service provider | Says a predicate the builder made, over a collection of values or a distance, in the forms FreeCoreData's SQL stores take, or that it has none. | builder, `OISValuesExpression`, `ODataGeographyPoint` |
| `ODataRegex` | structurer | A regular expression as a tree: read from and written in ECMAScript's syntax (`matchesPattern`), MATCHES' and LIKE's. Decides what one dialect cannot say of another's. | translator, builder |
| `ODataFunctionExpression`, `ODataTheseExpression`, `ODataSortDescriptor` | information holder | A service's function in a predicate or an ordering, `$these`, and an ordering by an expression: what the translator and the query builder write. | translator, query builder |
| `ODataCSDL` | service provider | Turns `$metadata` in CSDL JSON into CSDL XML and back, so the schema reads one. | `OISXML`, schema |
| `ODataModelBuilder` | service provider | Makes a managed object model from a schema, and a model document from a model. Decides a generated model's version, and whether the service's schema is still the one it was made from. | schema, mapper |
| `ODataResourceIdentifier` | information holder | An entity's set and key; its canonical path; the reference object of an object ID. | value coder |

Controllers are the application's; nothing here presents anything.
`Examples/Catalog` is such an application, and its `README.md` says which
of its objects does what.

## Not here yet

Marked `// LATER: <what>` where it would be, and tests that need it are
kept as `later_test…`.

- Functions evaluated in memory: an `ODataFunctionExpression` is written
  into `$filter` and `$orderby`, but evaluated here it has no value, where
  ODataKit's calls the function and waits. `ODataClassWriter`
  (classes for a model's entities, with their operations as methods), and
  `+[ODataModelBuilder writeModel:toPackage:]`: a page has no files.
- In the store: tracing (OTelKit's spans, here and in the client) and
  keys the client gives. Of the
  `Validation` vocabulary the store checks `MultipleOf` and `Constraint`
  before it sends; the rest (`Minimum`, `Pattern`…) is the generated
  model's validation in ODataKit.
- Serving requests (`ODataService`, its handlers, requests and replies),
  which `ODataPredicatePairTest.j`'s grouping and expansion tests ask. A
  service answers a request from a store it reads at once, and here
  nothing waits; and a page is a client. What of that side is pure is
  here: `ODataPredicateBuilder`, with the parsers it reads from.
- Of ODataSync, only `ODataSignIn`: the sync engine, its peers and their
  trust are not here.
- A page on another origin than its service: the service has to answer
  the browser's preflights, and `ois-serve` answers OPTIONS with 405
  unless it is given a CORS stage. `Examples/Catalog` runs in a browser on
  its service's origin (its `serve.js` passes `/odata/` on), and
  `Scripts/live-check.sh` runs the store against a running `ois-serve`
  over Node's XMLHttpRequest, which has no CORS.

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
- `ODataPredicatePairTest.j` asks the builder what ODataKit's pair tests
  of collections of values ask a service: the rows decoded by the coder,
  the filter built and evaluated over them in memory, as the service
  does (`-expressionIsForMemory:…`).
- `ODataGeographyPointTransformer` is registered as the file is loaded
  (Objective-J sends no `+load`), and archives with `CPKeyedArchiver`,
  which has no secure coding: what it unarchives is checked to be points
  instead. `ODataPredicatePairTest.j` asks the builder what ODataKit's
  pair test of points asks a service.
- `ODataStorePredicate` is here though FreeCoreData for Cappuccino's
  stores answer every predicate in memory and need none of it: a page may
  hand a filter on to a store that does, and ODataKit's changes to it
  carry over. `OISValuesExpression`, which it shares with the builder, is
  a file of its own, where ODataKit has a private header.
- `ODataOperationCall` is called with a target and an action, which are
  ODataKit's own; its `-invoke:` waits and is not here, and
  `-invokeODataOperation:parameters:error:` takes a `completionHandler:`
  in place of the error.
- The client's methods that wait in ODataKit (`-JSONAtURL:error:`,
  `-sendJSONMethod:…`, `-metadataWithError:`, the store's
  `+modelForServiceAtURL:options:error:`) take a `completionHandler:`
  instead of answering.
- MATCHES is a `RegExp`'s here (with the flag `s`), not ICU's. `ODataRegex`
  reads and writes that dialect: `.` is any one code unit, classes and
  word boundaries are ASCII's, and what only ICU has (`\A`, `\z`,
  possessive repeats, `(?i)`) is refused. So `trim()`, read by the builder
  as a pattern of `\s`, is written back by the client in 4.01, which
  ODataKit's refuses.
- A generated model's entities are of `CPManagedObject`, and the model is
  not written to a package.
- `ODataSignIn` signs in by the authorization code flow with PKCE, not by
  the device flow: `-signIn:showCode:page:completePage:` is not here, and
  `-finishWithURL:`, `-redirectURL`, `-scope` and `-openPage:` are the
  port's. It asks for `openid profile` unless `-scope` says otherwise,
  where ODataKit always asks for `offline_access` too: an offline refresh
  token outlives signing out, and Keycloak refuses one to a user without
  its role. Its `-accessTokenForAuthorization:refresh:` answers with the
  token it has and refreshes it meanwhile, where ODataKit's waits for the
  fresh one; asked after a refusal, it answers with the token it keeps
  when that is good and another than the one it last gave (refreshed
  meanwhile: the configuration still had the one before), so the request
  is sent again at once. A refresh token the provider refuses is told to
  the delegate as a failure. Its SHA-256 (for the PKCE challenge) is written out, the
  browser's being asynchronous. What it asks the identity provider is
  asked without the headers `CPURLRequest` gives every request
  (`If-Modified-Since`, `X-Requested-With`, `Cache-Control`): the provider
  is on another origin, and its CORS does not allow them. Its delegate is told at once, there being
  one thread. Its tests are ODataKit's `ODataSignInTests`, with the device
  flow's turned into the authorization code flow's, and the sync signed
  in with the tokens turned into a configuration's request.
- `ODataSignedTransport` is the port's: a transport that signs each
  request with a configuration's credentials and sends a refused one once
  more with a fresh token, as the client does for its own requests. It is
  for what sends its own requests through a transport, as ORMKit for
  Cappuccino's `ORMFormService` does; ODataKit's apps have no such sender.
  Its tests are the port's (`Tests/ODataSignedTransportTest.j`).
- `ODataXMLTest.j` holds OISXML to what NSXML read (a fixture,
  `Scripts/nsxml-trees.m`), not to NSXML itself.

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
  `…/Products/$filter(@f)/$each` has the path `/$each`. The second is
  fixed in the fork, in the runtime's `CFURL.js`, which under Node is
  again the package's own copy. The text of the URL is right, and is
  what is sent; the tests' transport reads the path from it.
- The predicate parser: a key path of a variable (`$s.city`) or of a
  subquery (`SUBQUERY(…).@count`) is a key path expression whose operand
  is the variable or the subquery, where Cocoa's is a `valueForKeyPath:`
  function expression. So a key path expression is the evaluated object's
  only when its operand is (`OISIsKeyPathExpression`).
- A `CPDecimalNumber` and a plain number of the same value are
  `-isEqual:` in the fork, but keep their `UID`s, which is what a `CPSet`
  keeps its members by: it still counts them as two
  (`OISCountDistinct`).
- A predicate's format writes nil as `null`, where Cocoa writes `nil`.
- The compiler writes `(a ? b : c) ? d : e` as `a ? b : (c ? d : e)`, and
  a trailing `//` comment on an ivar line with `@accessors` can stop a
  file loading.

Found here and fixed in the fork since, their workarounds gone:
`lowercase:` and `uppercase:` among `CPExpression`'s functions; `add:to:`
and the other arithmetic functions joining a `CPDecimalNumber`'s text to
the other number's; a decimal 18 not `-isEqual:` to 18, so that
`unitPrice == 18` selected no Decimal 18; LIKE read as a regular
expression (`ODataRegex` keeps NSPredicate's meaning of a LIKE pattern
for what is sent to a service); `-sortUsingDescriptors:` never asking a
descriptor to compare (`OISValueSortDescriptor`, `ODataSortDescriptor`
sort an array as they are); `CPCountedSet` missing from `Foundation.j`;
`+[CPExpression expressionWithFormat:]`; and dictionaries not equal when
a value of one is 0 and the other's a decimal 0.

The marks in `ODataSchema.j` are of the language, not of a bug: an ivar
starts nil, a message to nil answers nil, and `a ?: b` is not `a || b`.
