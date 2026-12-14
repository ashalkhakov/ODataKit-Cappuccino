/*
 * ODataFunctionExpressionTest.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Tests/ODataOperationTests.m: its tests of
 * functions inside $filter and $orderby.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// A service's functions as computed properties: filtered by, sorted by.
// The Zoo service's model is the one its $metadata describes, as a
// dynamic client's would be.
//
// LATER: operation calls (ODataOperationCall), which the rest of
// ODataOperationTests.m is of, and with them
// -testAFunctionEvaluatedInMemoryCallsTheService.

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>
@import <CoreData/CoreData.j>

@import "../ODataKit/ODataKit.j"
@import "ODataSnapshotTransport.j"
@import "OISCatalogModel.j"

var OISCompare = function(left, type, value)
{
    return [CPComparisonPredicate predicateWithLeftExpression:left rightExpression:[CPExpression expressionForConstantValue:value]
                                                     modifier:CPDirectPredicateModifier type:type options:0];
};

@implementation ODataFunctionExpressionTest : OJTestCase
{
    ODataSnapshotTransport _transport;
    ODataIncrementalStore  _store;
    CPManagedObjectContext _context;
}

- (void)setUp
{
    [ODataIncrementalStore registerStore];

    var error = nil,
        root = [CPURL URLWithString:@"https://zoo.test/Zoo.svc/"],
        model = nil;

    _transport = [[ODataSnapshotTransport alloc] initWithDirectory:OISSnapshotDirectory() + @"/Zoo" serviceRoot:root error:@ref(error)];
    [self assertNotNull:_transport message:[error description]];

    var options = [CPDictionary dictionaryWithObject:_transport forKey:ODataIncrementalStoreTransportOption];

    [ODataIncrementalStore modelForServiceAtURL:root options:options completionHandler:function(aModel, modelError)
    {
        model = aModel;
        error = modelError;
    }];
    [_transport deliver];
    [self assertNotNull:model message:[error description]];

    // PORT: the store is added with a description; its answer comes once
    // the transport has delivered $metadata.
    var psc = [[CPPersistentStoreCoordinator alloc] initWithManagedObjectModel:model],
        description = [CPPersistentStoreDescription persistentStoreDescriptionWithURL:root],
        failure = nil;

    [description setType:[ODataIncrementalStore storeType]];
    [description setOption:_transport forKey:ODataIncrementalStoreTransportOption];
    [psc addPersistentStoreWithDescription:description completionHandler:function(aDescription, addError)
    {
        failure = addError;
    }];
    [_transport deliver];
    _store = [[psc persistentStores] firstObject];
    [self assertNotNull:_store message:[failure description]];
    _context = [[CPManagedObjectContext alloc] initWithConcurrencyType:CPMainQueueConcurrencyType];
    [_context setPersistentStoreCoordinator:psc];
}

- (void)tearDown
{
    [self assert:[] equals:[_transport refusals]];
}

// PORT: [rows, error].
- (Array)fetch:(CPString)entity predicate:(CPPredicate)predicate sort:(CPArray)sort
{
    var fetch = [CPFetchRequest fetchRequestWithEntityName:entity],
        rows = nil,
        error = nil;

    [fetch setPredicate:predicate];
    [fetch setSortDescriptors:sort];
    [_context executeRequest:[[CPAsynchronousFetchRequest alloc] initWithFetchRequest:fetch completionBlock:function(result)
    {
        rows = [result finalResult];
        error = [result operationError];
    }] error:nil];
    [_transport deliver];

    return [rows, error];
}

- (void)testAFunctionIsFilteredByAsAComputedProperty
{
    var age = [ODataFunctionExpression expressionForFunction:@"Age" onKeyPath:nil
                                                  parameters:@{ @"on": ODataDateFromString(@"2024-01-01") } resultKeyPath:nil],
        old = [self fetch:@"Animal" predicate:OISCompare(age, CPGreaterThanPredicateOperatorType, 5) sort:nil];

    [self assert:2 equals:[old[0] count] message:[old[1] description]];
    [self assertTrue:[[_transport hits] containsObject:@"fn-filter-age.json"]];
}

- (void)testAPathGoesOnIntoAFunctionsResult
{
    var caretaker = [ODataFunctionExpression expressionForFunction:@"Caretaker" onKeyPath:nil parameters:nil resultKeyPath:@"name"],
        opened = [ODataFunctionExpression expressionForFunction:@"CurrentHome" onKeyPath:nil parameters:nil resultKeyPath:@"opened"],
        both = [CPCompoundPredicate andPredicateWithSubpredicates:[
            OISCompare(caretaker, CPEqualToPredicateOperatorType, @"Ann"),
            OISCompare(opened, CPLessThanPredicateOperatorType, ODataDateFromString(@"2016-01-01"))]],
        found = [self fetch:@"Animal" predicate:both sort:nil];

    [self assert:[@"Zebra"] equals:[found[0] valueForKey:@"name"] message:[found[1] description]];
}

- (void)testAFunctionOfACollectionIsReachedThroughARelationship
{
    var heaviest = [ODataFunctionExpression expressionForFunction:@"Heaviest" onKeyPath:@"animals" parameters:nil resultKeyPath:@"name"],
        keepers = [self fetch:@"Keeper" predicate:OISCompare(heaviest, CPEqualToPredicateOperatorType, @"Leo") sort:nil];

    [self assert:1 equals:[keepers[0] count] message:[keepers[1] description]];
    [self assertTrue:[[_transport hits] containsObject:@"fn-filter-collection.json"]];
}

- (void)testAFunctionIsSortedBy
{
    var age = [ODataFunctionExpression expressionForFunction:@"Age" onKeyPath:nil
                                                  parameters:@{ @"On": ODataDateFromString(@"2024-01-01") } resultKeyPath:nil],
        sorted = [self fetch:@"Animal" predicate:nil sort:[[ODataSortDescriptor sortDescriptorWithExpression:age ascending:NO]]];

    [self assert:[@"Leo", @"Zebra", @"Okapi"] equals:[sorted[0] valueForKey:@"name"] message:[sorted[1] description]];
}

- (void)testWhatIsNoFunctionIsAnError
{
    var move = [ODataFunctionExpression expressionForFunction:@"Move" onKeyPath:nil parameters:nil resultKeyPath:nil],
        rows = [self fetch:@"Animal" predicate:OISCompare(move, CPEqualToPredicateOperatorType, 1) sort:nil];

    [self assertNull:rows[0]];
    [self assertTrue:([rows[1] localizedDescription] || @"").indexOf(@"Move is no function bound to Zoo.Animal") != -1 message:[rows[1] description]];
}

// PORT only: the expressions as values, and a sort in memory by one.
- (void)testExpressionsDescribeAndCompareThemselves
{
    var age = [ODataFunctionExpression expressionForFunction:@"Age" onKeyPath:@"keeper" parameters:@{ @"On": 1, @"By": @"x" } resultKeyPath:@"years"],
        same = [ODataFunctionExpression expressionForFunction:@"Age" onKeyPath:@"keeper" parameters:@{ @"On": 1, @"By": @"x" } resultKeyPath:@"years"],
        other = [ODataFunctionExpression expressionForFunction:@"Age" onKeyPath:nil parameters:nil resultKeyPath:nil];

    [self assert:@"keeper.Age(By=x,On=1).years" equals:[age description]];
    [self assert:@"Age()" equals:[other predicateFormat]];
    [self assertTrue:[age isEqual:same]];
    [self assertFalse:[age isEqual:other]];
    [self assert:CPFunctionExpressionType equals:[age expressionType]];
    [self assert:@"Age" equals:[age function]];
    [self assertNull:[other bindingKeyPath]];
    [self assert:0 equals:[[other parameters] count]];

    var sum = [ODataTheseExpression expressionForAggregate:@"sum" keyPath:@"amount"],
        count = [ODataTheseExpression expressionForCount];

    [self assert:@"$these.sum(amount)" equals:[sum description]];
    [self assert:@"$these.@count" equals:[count description]];
    [self assertTrue:[sum isEqual:[ODataTheseExpression expressionForAggregate:@"sum" keyPath:@"amount"]]];
    [self assertFalse:[sum isEqual:count]];
    [self assertNull:[count method]];

    var byLength = [ODataSortDescriptor sortDescriptorWithExpression:[CPExpression expressionForKeyPath:@"length"] ascending:YES],
        words = [@"ccc", @"a", @"bb"];

    [self assert:[@"a", @"bb", @"ccc"] equals:[words sortedArrayUsingDescriptors:[byLength]]];
    [self assert:[@"ccc", @"bb", @"a"] equals:[words sortedArrayUsingDescriptors:[[byLength reversedSortDescriptor]]]];
    [self assert:@"(length, ascending)" equals:[byLength description]];
}

// $these, in memory: the entity's objects in the object's context.
- (void)testTheseIsAggregatedInMemory
{
    var animals = [self fetch:@"Animal" predicate:nil sort:nil][0],
        count = [ODataTheseExpression expressionForCount],
        names = [ODataTheseExpression expressionForAggregate:@"countdistinct" keyPath:@"name"],
        least = [ODataTheseExpression expressionForAggregate:@"min" keyPath:@"id"],
        most = [ODataTheseExpression expressionForAggregate:@"max" keyPath:@"id"],
        ids = [animals valueForKey:@"id"];

    [self assert:3 equals:[animals count]];
    [self assert:3 equals:[count expressionValueWithObject:animals[0] context:nil]];
    [self assert:3 equals:[names expressionValueWithObject:animals[0] context:nil]];
    [self assert:Math.min.apply(null, ids) equals:[least expressionValueWithObject:animals[0] context:nil]];
    [self assert:Math.max.apply(null, ids) equals:[most expressionValueWithObject:animals[0] context:nil]];
    [self assertNull:[count expressionValueWithObject:@"no managed object" context:nil]];
}

@end
