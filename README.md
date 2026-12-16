# ODataKit for Cappuccino

Core Data over an OData v4 service, in the browser: ODataKit's client
translated into Objective-J, as a store of
[FreeCoreData for Cappuccino](https://github.com/ashalkhakov/FreeCoreData-Cappuccino).

A fetch request becomes `$filter`, `$orderby`, `$top`, `$skip`, `$select`
and `$expand`; a save becomes POST, PATCH, DELETE and `$ref` requests, with
ETags sent as `If-Match` and a 412 reported as a save conflict; a save of
several requests is one `$batch` change set, atomic at the service. The
service's `$metadata` says what the model leaves unsaid.

![Catalog, the sample application: categories and their products from an OData service](docs/images/catalog.png)

## Using it

A browser cannot wait for the network, so the store is one that takes its
time: it is added with a description, fetched from with an asynchronous
fetch request, and saved to with a completion handler. A fault reads empty
until its row arrives, and then tells its observers.

```objj
@import <CoreData/CoreData.j>
@import <ODataKit/ODataKit.j>

[ODataIncrementalStore registerStore];

var description = [CPPersistentStoreDescription persistentStoreDescriptionWithURL:
        [CPURL URLWithString:@"https://services.example/V4/Northwind.svc/"]];

[description setType:[ODataIncrementalStore storeType]];
[coordinator addPersistentStoreWithDescription:description completionHandler:function(description, error)
{
    // $metadata has been read; fetch.
}];

[context executeRequest:[[CPAsynchronousFetchRequest alloc] initWithFetchRequest:fetch completionBlock:function(result)
{
    var products = [result finalResult];
}] error:nil];

[context saveWithCompletionHandler:function(error)
{
    // nil: the service has it
}];
```

The model says how it maps to the service in its `userInfo` (`OData.entitySet`,
`OData.key`, `OData.name`, …), as ODataKit's does; `Tests/Fixtures/Catalog.momd`
is ODataKit's Catalog example compiled with FreeCoreData's `momc`.

## A sample

[Examples/Catalog](Examples/Catalog) is a Cappuccino application on it:
categories and their products from a running service, searched, changed
and saved in a browser.

```sh
Examples/Catalog/setup.sh && Examples/Catalog/run.sh    # then open http://127.0.0.1:8660/
```

## Building and testing

It is built beside its neighbours: checkouts of
[FreeCoreData for Cappuccino](https://github.com/ashalkhakov/FreeCoreData-Cappuccino)
(set up as its README says) and of
[ODataKit](https://github.com/ashalkhakov/ODataKit), whose recorded
exchanges the tests read, in the same directory as this one.

```sh
Scripts/setup.sh        # links Foundation, CoreData and the tools from ../FreeCoreData-Cappuccino
Scripts/run-tests.sh    # every Tests/*Test.j under Node; -v shows the failures
npx jake                # the framework for a browser, in Build/Release/ODataKit
```

The tests run against ODataKit's recorded requests and responses
(`../ODataKit/Tests/Snapshots`, or `OIS_SNAPSHOTS`); no service is needed.

Against a service that is running, over XMLHttpRequest as in a browser:

```sh
../ODataKit/Server/build/ois-serve -Model Tests/Fixtures/Catalog.momd -StoreType InMemory -Port 8651 &
Scripts/live-check.sh     # posts, fetches, changes and deletes a category and two products
```

## What is here, and what is not yet

See [docs/DESIGN.md](docs/DESIGN.md). In short: the store (fetch, faults,
relationships, save, conflicts), the client and transport, the schema
reader (CSDL in XML and in JSON), values (collections of them, and
points on the Earth with `geo.distance`), the property mapper, the
predicate translator and its other half, the predicate builder (a `$filter`
read back into a predicate), regular expressions, the query builder, and a
model made from a schema; a save is one `$batch` change set. The store
heeds the service's Capabilities, groups and aggregates (`$apply`, or here
where the service has none), computes (`$compute`), keeps an open type's
dynamic properties, transfers streams and media entities
(`ODataStreamTransfer`), and reads what changed at the service (delta
links); it does batch updates and deletes (`-executeRequest:completionHandler:`), and keeps Core Data's persistent history of its saves and of
the service's changes. A service's functions and actions are called from
the store's context (`ODataOperationCall`). Not yet: serving requests,
tracing.

## Licence

LGPL-2.1-or-later, as ODataKit: see [LICENSE](LICENSE).
