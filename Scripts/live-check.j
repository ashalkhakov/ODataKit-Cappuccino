/*
 * live-check.j
 * ODataKit for Cappuccino
 *
 * The store against a service that is running, over the transport a
 * browser uses (XMLHttpRequest): what the snapshot tests cannot say.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 *
 *   ../ODataKit/Server/build/ois-serve -Model Tests/Fixtures/Catalog.momd -StoreType InMemory -Port 8651 &
 *   Scripts/live-check.sh [http://127.0.0.1:8651/odata/]
 *
 * The service is ODataKit's ois-serve with the Catalog model and an empty
 * store.  Each step prints a line; the exit status is the number that
 * failed.
 */

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>
@import "../ODataKit/ODataKit.j"

var failures = 0,
    context = nil,
    store = nil;

function check(what, ok, detail)
{
    if (!ok)
        failures++;

    console.log((ok ? "ok    " : "FAIL  ") + what + (detail ? "  (" + detail + ")" : ""));
}

function finish()
{
    console.log(failures ? failures + " failed" : "all passed");
    process.exit(failures);
}

function stop(what, error)
{
    check(what, NO, [error description]);
    finish();
}

function fetch(entityName, format, sortKey, then)
{
    var request = [CPFetchRequest fetchRequestWithEntityName:entityName];

    if (format)
        [request setPredicate:[CPPredicate predicateWithFormat:format]];

    if (sortKey)
        [request setSortDescriptors:[[CPSortDescriptor sortDescriptorWithKey:sortKey ascending:YES]]];

    [context executeRequest:[[CPAsynchronousFetchRequest alloc] initWithFetchRequest:request completionBlock:function(result)
    {
        if ([result finalResult] == nil)
            return stop("fetch " + entityName, [result operationError]);

        then([result finalResult]);
    }] error:nil];
}

function save(what, then)
{
    [context saveWithCompletionHandler:function(error)
    {
        if (error != nil)
            return stop(what, error);

        check(what, YES);
        then();
    }];
}

function main(args)
{
    var root = process.env.OIS_SERVICE_URL || "http://127.0.0.1:8651/odata/",
        model = [[CPManagedObjectModel alloc] initWithContentsOfURL:[CPURL URLWithString:@"file://" + encodeURI(process.cwd()) + @"/Tests/Fixtures/Catalog.momd"]],
        coordinator = [[CPPersistentStoreCoordinator alloc] initWithManagedObjectModel:model],
        description = [CPPersistentStoreDescription persistentStoreDescriptionWithURL:[CPURL URLWithString:root]];

    [ODataIncrementalStore registerStore];
    [description setType:[ODataIncrementalStore storeType]];

    [coordinator addPersistentStoreWithDescription:description completionHandler:function(aDescription, error)
    {
        if (error != nil)
            return stop("the store opens", error);

        store = [[coordinator persistentStores] firstObject];
        check("the store opens, $metadata read", [store schema] != nil);
        check("the model matches the service", [[store metadataProblems] count] === 0, [[store metadataProblems] componentsJoinedByString:@"; "]);

        context = [[CPManagedObjectContext alloc] initWithConcurrencyType:CPMainQueueConcurrencyType];
        [context setPersistentStoreCoordinator:coordinator];

        inserts();
    }];
}

function inserts()
{
    var stamp = String(Date.now()),
        teas = [CPEntityDescription insertNewObjectForEntityForName:@"Category" inManagedObjectContext:context],
        earl = [CPEntityDescription insertNewObjectForEntityForName:@"Product" inManagedObjectContext:context],
        assam = [CPEntityDescription insertNewObjectForEntityForName:@"Product" inManagedObjectContext:context];

    [teas setValue:@"Teas " + stamp forKey:@"name"];
    [earl setValue:@"Earl Grey " + stamp forKey:@"name"];
    [earl setValue:[CPDecimalNumber decimalNumberWithString:@"4.5"] forKey:@"unitPrice"];
    [earl setValue:NO forKey:@"discontinued"];
    [earl setValue:teas forKey:@"category"];
    [assam setValue:@"Assam " + stamp forKey:@"name"];
    [assam setValue:[CPDecimalNumber decimalNumberWithString:@"6"] forKey:@"unitPrice"];
    [assam setValue:NO forKey:@"discontinued"];
    [assam setValue:teas forKey:@"category"];

    save("a category and two products of it are posted", function()
    {
        check("the new objects have the service's keys", ![[earl objectID] isTemporaryID] && ![[teas objectID] isTemporaryID], [[earl objectID] description]);
        reads(stamp);
    });
}

function reads(stamp)
{
    /* another context: nothing is in memory */
    var coordinator = [context persistentStoreCoordinator];

    context = [[CPManagedObjectContext alloc] initWithConcurrencyType:CPMainQueueConcurrencyType];
    [context setPersistentStoreCoordinator:coordinator];

    fetch(@"Product", "name ENDSWITH '" + stamp + "' AND unitPrice < 10", @"name", function(products)
    {
        check("a filtered, sorted fetch finds them", [products count] === 2 && [[products[0] valueForKey:@"name"] hasPrefix:@"Assam"], [[products valueForKey:@"name"] description]);
        check("a decimal comes back as it went", [[[products[1] valueForKey:@"unitPrice"] description] isEqual:@"4.5"], [[products[1] valueForKey:@"unitPrice"] description]);

        var category = [products[0] valueForKey:@"category"];

        check("the row names its category", category != nil);
        [category valueForKey:@"name"];

        /* its row arrives */
        setTimeout(function()
        {
            check("a fault fills when its row arrives", [[category valueForKey:@"name"] hasPrefix:@"Teas"], [category valueForKey:@"name"]);
            [category valueForKey:@"products"];

            setTimeout(function()
            {
                check("a to-many arrives", [[category valueForKey:@"products"] count] === 2, String([[category valueForKey:@"products"] count]));
                updates(products, stamp);
            }, 300);
        }, 300);
    });
}

function updates(products, stamp)
{
    [products[0] setValue:[CPDecimalNumber decimalNumberWithString:@"7.25"] forKey:@"unitPrice"];
    [products[1] setValue:[CPDecimalNumber decimalNumberWithString:@"5"] forKey:@"unitPrice"];

    save("two changes are saved (one change set)", function()
    {
        [products[0] setValue:YES forKey:@"discontinued"];

        save("a second change to the same object is saved (its ETag moved on)", function()
        {
            fetch(@"Product", "name ENDSWITH '" + stamp + "' AND unitPrice > 7", nil, function(dear)
            {
                check("the service has the new values", [dear count] === 1 && [dear[0] valueForKey:@"discontinued"] === YES, String([dear count]));
                deletions(products, stamp);
            });
        });
    });
}

function deletions(products, stamp)
{
    var category = [products[0] valueForKey:@"category"];

    [context deleteObject:products[0]];
    [context deleteObject:products[1]];

    save("the products are deleted", function()
    {
        [context deleteObject:category];

        save("and their category", function()
        {
            fetch(@"Product", "name ENDSWITH '" + stamp + "'", nil, function(left)
            {
                check("the service has none of them", [left count] === 0, String([left count]));
                finish();
            });
        });
    });
}
