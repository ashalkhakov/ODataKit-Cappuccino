/*
 * ODataOperationTest.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Tests/ODataOperationTests.m: its tests of
 * operation calls (those of functions inside $filter and $orderby are
 * ODataFunctionExpressionTest.j's).
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Actions and functions: the methods of a service's entities. OASIS OData
// 4.01 Part 1 section 11.5 (operations), Part 2 section 4.5 (addressing
// them) and 5.1.1.13.1 (parameter aliases), JSON Format section 17 (action
// invocation). The Zoo service's model is the one its $metadata describes,
// as a dynamic client's would be.
//
// PORT: ODataKit's tests call with -invoke: and wait; here a call is
// invoked with a target, and the snapshot transport delivers.

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>
@import <CoreData/CoreData.j>

@import "../ODataKit/ODataKit.j"
@import "ODataSnapshotTransport.j"
@import "OISCatalogModel.j"

@implementation ODataOperationTest : OJTestCase
{
    ODataSnapshotTransport _transport;
    ODataIncrementalStore  _store;
    CPManagedObjectContext _context;
    ODataOperationCall     _finished;
    CPError                _lastError;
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
    [self assert:[] equals:[_transport refusals] message:@"requests a service would refuse"];
}

/* --- port only: asking as ODataKit's tests ask ------------------------ */

- (CPManagedObject)fetchOne:(CPString)entity where:(CPString)key is:(id)value
{
    var found = nil,
        error = nil,
        request = [[CPAsynchronousFetchRequest alloc] initWithFetchRequest:[CPFetchRequest fetchRequestWithEntityName:entity] completionBlock:function(result)
        {
            var rows = [result finalResult] || [];

            error = [result operationError];

            for (var i = 0; i < rows.length; i++)
                if ([rows[i] valueForKey:key] === value)
                    found = rows[i];
        }];

    [_context executeRequest:request error:nil];
    [_transport deliver];
    [self assertNotNull:found message:[error description] || entity + @" " + value];

    return found;
}

- (void)callFinished:(ODataOperationCall)call
{
    _finished = call;
}

/* -invoke:, once the transport has delivered: the result, or nil with
   _lastError. What is refused before any request answers later
   (setTimeout), which a test does not wait for: -prepare is asked. */
- (id)invoke:(ODataOperationCall)call
{
    _finished = nil;
    _lastError = nil;

    var tried = [self copyOf:call];

    if (![tried prepare])
    {
        _lastError = [tried error];

        return nil;
    }

    [call invokeWithTarget:self action:@selector(callFinished:)];
    [self assertNull:_finished message:@"the action comes later"];
    [_transport deliver];
    [self assertTrue:_finished === call message:@"the action is sent with the call"];
    _lastError = [call error];

    return _lastError ? nil : [call result];
}

- (ODataOperationCall)copyOf:(ODataOperationCall)call
{
    var another = [[ODataOperationCall alloc] initWithName:[call name] object:[call object] entityName:[call entityName] context:[call context]];

    [another setParameters:[call parameters]];

    return another;
}

- (id)call:(CPString)name on:(CPManagedObject)object with:(CPDictionary)parameters
{
    var call = [ODataOperationCall callOfOperation:name onObject:object];

    [call setParameters:parameters];

    return [self invoke:call];
}

- (void)assertHit:(CPString)name
{
    [self assertTrue:[[_transport hits] containsObject:name] message:name + @" not among " + [[_transport hits] description]];
}

- (CPArray)names:(CPArray)objects
{
    return [objects valueForKey:@"name"];
}

/* ---------------------------------------------------------------------- */

- (void)testOperationsAreReadFromMetadata
{
    var schema = [_store schema],
        lion = [schema entityTypeNamed:@"Zoo.Lion"],
        instance = [self names:[schema operationsBoundToEntityType:lion collection:NO]];

    [self assert:[@"Age", @"Caretaker", @"CurrentHome", @"Feed", @"Move"] equals:instance message:@"a derived type has its base's methods"];
    [self assert:[@"Heaviest"] equals:[self names:[schema operationsBoundToEntityType:lion collection:YES]]];

    var admit = [schema operationNamed:@"AdmitAnimal" boundToEntityType:nil collection:NO parameterNames:nil];

    [self assertTrue:[admit isAction]];
    [self assert:@"Zoo.Admit" equals:[admit qualifiedName]];
    [self assert:@"Zoo.Animal" equals:[admit returnType] message:@"the alias resolves"];
    [self assert:[@"Edm.String", @"Zoo.Diet", @"Zoo.Keeper"] equals:[[admit callerParameters] valueForKey:@"type"]];
    [self assert:@"Animals" equals:[[[schema operationImports] objectForKey:@"AdmitAnimal"] entitySet]];

    var move = [schema operationNamed:@"Zoo.Move" boundToEntityType:lion collection:NO parameterNames:nil];

    [self assert:@"animal" equals:[[move bindingParameter] name]];
}

- (void)testABoundFunctionIsAnInstanceMethod
{
    var zebra = [self fetchOne:@"Animal" where:@"name" is:@"Zebra"],
        age = [self call:@"Age" on:zebra with:@{ @"on": ODataDateFromString(@"2024-01-01") }];

    [self assert:8 equals:age message:[_lastError description]];
    [self assertHit:@"op-age.json"];
}

- (void)testAFunctionBoundToACollectionIsAClassMethod
{
    var heaviest = [self invoke:[ODataOperationCall callOfOperation:@"Heaviest" onEntity:@"Animal" inContext:_context]];

    [self assert:@"Lion" equals:[[heaviest entity] name] message:[_lastError description]];
    [self assert:@"Leo" equals:[heaviest valueForKey:@"name"]];
}

- (void)testACollectionParameterGoesByAliasAndResultsArePaged
{
    var ann = [self fetchOne:@"Keeper" where:@"code" is:@"K1"],
        animals = [self call:@"AnimalsIn" on:ann with:@{ @"Zones": [@"Savanna", @"Pride Rock"] }];

    [self assert:[@"Zebra", @"Leo"] equals:[self names:animals] message:[_lastError description]];
    [self assertHit:@"op-animals-in-2.json"];
}

- (void)testAnImportedFunctionIsAFunctionOfTheService
{
    var call = [ODataOperationCall callOfOperation:@"CountByDiet" inContext:_context];

    [call setParameters:@{ @"Diet": @"Herbivore" }];
    [self assert:2 equals:[self invoke:call] message:[_lastError description]];
    [self assert:@"Zoo.CountByDiet" equals:[[call operation] qualifiedName]];
}

- (void)testABoundActionTakesAndReturnsAComplexValue
{
    var zebra = [self fetchOne:@"Animal" where:@"name" is:@"Zebra"],
        to = @{ @"Zone": @"Savanna North", @"Opened": ODataDateFromString(@"2024-02-01"), @"Area": [CPDecimalNumber decimalNumberWithString:@"900"] },
        home = [self call:@"Move" on:zebra with:@{ @"To": to }];

    [self assert:to equals:home message:[_lastError description]];
}

- (void)testAnImportedActionCreatesAnObject
{
    var ann = [self fetchOne:@"Keeper" where:@"code" is:@"K1"],
        call = [ODataOperationCall callOfOperation:@"AdmitAnimal" inContext:_context];

    [call setParameters:@{ @"Name": @"Kovu", @"Diet": @"Carnivore", @"Keeper": ann }];

    var kovu = [self invoke:call];

    [self assertNotNull:kovu message:[_lastError description]];
    [self assertFalse:[[kovu objectID] isTemporaryID] message:@"already saved"];

    var before = [[_transport hits] count];

    [self assert:@"Lion" equals:[[kovu entity] name]];
    [self assert:@"Kovu" equals:[kovu valueForKey:@"name"]];
    [self assert:before equals:[[_transport hits] count] message:@"its row was kept"];
}

- (void)testAnActionCanBeCalledWithoutWaiting
{
    var leo = [self fetchOne:@"Animal" where:@"name" is:@"Leo"];

    [[ODataOperationCall callOfOperation:@"Feed" onObject:leo] invokeWithTarget:self action:@selector(callFinished:)];
    [_transport deliver];
    [self assertNotNull:_finished message:@"the action is sent"];
    [self assertNull:[_finished error]];
    [self assert:[CPNull null] equals:[_finished result] message:@"nothing returned"];
    [self assertHit:@"op-feed.json"];
}

// (Port only: an object's own call, with a function.)
- (void)testAnObjectsCallAnswersWithAFunction
{
    var zebra = [self fetchOne:@"Animal" where:@"name" is:@"Zebra"],
        age = nil,
        failure = nil;

    [zebra invokeODataOperation:@"Age" parameters:@{ @"on": ODataDateFromString(@"2024-01-01") } completionHandler:function(result, error)
    {
        age = result;
        failure = error;
    }];
    [self assertNull:age message:@"the answer comes later"];
    [_transport deliver];
    [self assert:8 equals:age message:[failure description]];
}

- (void)testWhatTheServiceDoesNotOfferIsAnError
{
    var zebra = [self fetchOne:@"Animal" where:@"name" is:@"Zebra"];

    [self assertNull:[self call:@"Roar" on:zebra with:nil]];
    [self assertTrue:[_lastError localizedDescription].indexOf(@"No operation Roar bound to Zoo.Animal") >= 0 message:[_lastError description]];

    [self assertNull:[self call:@"Age" on:zebra with:@{ @"When": 1 }]];
    [self assertTrue:[_lastError localizedDescription].indexOf(@"no parameter When") >= 0 message:[_lastError description]];

    [self assertNull:[self invoke:[ODataOperationCall callOfOperation:@"Heaviest" onEntity:@"Keeper" inContext:_context]]];
    [self assertNotNull:_lastError message:@"bound to animals, not keepers"];
}

@end
