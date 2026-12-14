/*
 * ODataHistoryTest.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Tests/ODataHistoryTests.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// What changed at the service, and Core Data's persistent history.
//
// OASIS OData 4.01 Part 1 section 11.3 (requesting changes), 8.2.8.6
// (odata.track-changes), JSON Format section 15 (delta payloads). The
// snapshot transport's state stands for time: "changed" is the Zoo after
// a change, read again; "delta" a Zoo that tracks changes.
//
// PORT: -fetchRemoteChanges: waits for the service in ODataKit; here it is
// -fetchRemoteChangesWithCompletionHandler:, answered once the snapshot
// transport has delivered.
// LATER: ODataModelBuilder - the model is +modelForServiceAtURL:'s in
// ODataKit; here it is ODataSchemaTest.j's Zoo model, built in code.
// LATER: persistent history - what each test asks of the history
// (CPPersistentHistoryChangeRequest, transactions and their tokens) is
// left out, and -testSavesAreTransactions waits whole.

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>
@import <CoreData/CoreData.j>

@import "../ODataKit/ODataKit.j"
@import "ODataSnapshotTransport.j"

// The same as ODataSchemaTest.j's, which keeps them to itself.
var OISAttribute = function(/* CPString */ name, /* CPAttributeType */ type)
{
    var attr = [[CPAttributeDescription alloc] init];

    [attr setName:name];
    [attr setAttributeType:type];
    [attr setOptional:YES];

    return attr;
};

var OISZooModel = function(/* CPArray */ extraAnimalAttributes)
{
    var animal = [[CPEntityDescription alloc] init];

    [animal setName:@"Animal"];
    [animal setManagedObjectClassName:@"CPManagedObject"];

    var lion = [[CPEntityDescription alloc] init];

    [lion setName:@"Lion"];
    [lion setManagedObjectClassName:@"CPManagedObject"];

    var keeper = [[CPEntityDescription alloc] init];

    [keeper setName:@"Keeper"];
    [keeper setManagedObjectClassName:@"CPManagedObject"];

    var keeperOf = [[CPRelationshipDescription alloc] init];

    [keeperOf setName:@"keeper"];
    [keeperOf setDestinationEntity:keeper];
    [keeperOf setMinCount:0];
    [keeperOf setMaxCount:1];
    [keeperOf setOptional:YES];

    var animals = [[CPRelationshipDescription alloc] init];

    [animals setName:@"animals"];
    [animals setDestinationEntity:animal];
    [animals setMinCount:0];
    [animals setMaxCount:0];
    [animals setOptional:YES];
    [keeperOf setInverseRelationship:animals];
    [animals setInverseRelationship:keeperOf];

    var animalProperties = [OISAttribute(@"id", CPInteger32AttributeType), OISAttribute(@"name", CPStringAttributeType),
                            OISAttribute(@"diet", CPStringAttributeType), OISAttribute(@"features", CPInteger32AttributeType),
                            OISAttribute(@"born", CPDateAttributeType), OISAttribute(@"home", CPTransformableAttributeType),
                            OISAttribute(@"nicknames", CPTransformableAttributeType),
                            OISAttribute(@"pastHomes", CPTransformableAttributeType), keeperOf];

    [animalProperties addObjectsFromArray:extraAnimalAttributes || []];
    [animal setProperties:animalProperties];
    [lion setProperties:[OISAttribute(@"maxRoar", CPInteger32AttributeType)]];
    [keeper setProperties:[OISAttribute(@"code", CPStringAttributeType), OISAttribute(@"name", CPStringAttributeType), animals]];
    [animal setSubentities:[lion]];

    var model = [[CPManagedObjectModel alloc] init];

    [model setEntities:[animal, lion, keeper]];

    return model;
};

@implementation ODataHistoryTest : OJTestCase
{
    ODataSnapshotTransport _transport;
    ODataIncrementalStore  _store;
    CPManagedObjectContext _context;
}

- (void)openWithOptions:(CPDictionary)extra
{
    [ODataIncrementalStore registerStore];

    var error = nil,
        root = [CPURL URLWithString:@"https://zoo.test/Zoo.svc/"];

    _transport = [[ODataSnapshotTransport alloc] initWithDirectory:ODataSnapshotDirectory() + @"/Zoo" serviceRoot:root error:@ref(error)];
    [self assertNotNull:_transport message:[error description]];

    var psc = [[CPPersistentStoreCoordinator alloc] initWithManagedObjectModel:OISZooModel(nil)],
        description = [CPPersistentStoreDescription persistentStoreDescriptionWithURL:root],
        keys = extra ? [extra allKeys] : [],
        added = NO;

    [description setType:[ODataIncrementalStore storeType]];
    [description setOption:_transport forKey:ODataIncrementalStoreTransportOption];

    for (var i = 0; i < keys.length; i++)
        [description setOption:[extra objectForKey:keys[i]] forKey:keys[i]];

    [psc addPersistentStoreWithDescription:description completionHandler:function(aDescription, addError)
    {
        added = YES;
        error = addError;
    }];
    [_transport deliver];
    [self assertTrue:added message:@"the store did not answer"];
    [self assertNull:error message:[error description]];

    _store = [[psc persistentStores] firstObject];
    [self assertNotNull:_store];
    _context = [[CPManagedObjectContext alloc] initWithConcurrencyType:CPMainQueueConcurrencyType];
    [_context setPersistentStoreCoordinator:psc];
}

- (void)tearDown
{
    if (_transport)
        [self assert:[] equals:[_transport refusals]];
}

- (CPManagedObject)animalNamed:(CPString)name
{
    var all = nil,
        error = nil;

    [_context executeRequest:[[CPAsynchronousFetchRequest alloc] initWithFetchRequest:[CPFetchRequest fetchRequestWithEntityName:@"Animal"] completionBlock:function(result)
    {
        all = [result finalResult];
        error = [result operationError];
    }] error:nil];
    [_transport deliver];
    [self assertNotNull:all message:[error description]];

    for (var i = 0; i < all.length; i++)
        if ([[all[i] valueForKey:@"name"] isEqual:name])
            return all[i];

    return nil;
}

// PORT: -fetchRemoteChanges:, as the tests ask it; nil with the error's
// description failing the test.
- (CPNotification)remoteChanges
{
    var answer = nil,
        failure = nil,
        answered = NO;

    [_store fetchRemoteChangesWithCompletionHandler:function(notification, error)
    {
        answered = YES;
        answer = notification;
        failure = error;
    }];
    [_transport deliver];
    [self assertTrue:answered message:@"the store did not answer"];
    [self assertNotNull:answer message:[failure description]];

    return answer;
}

// The key of each changed object, by change type.
- (CPDictionary)keysIn:(CPNotification)changes
{
    var out = @{},
        kinds = [CPInsertedObjectIDsKey, CPUpdatedObjectIDsKey, CPDeletedObjectIDsKey];

    for (var k = 0; k < kinds.length; k++)
    {
        var ids = [],
            found = [[[changes userInfo] objectForKey:kinds[k]] allObjects] || [];

        for (var i = 0; i < found.length; i++)
            ids.push([[ODataResourceIdentifier identifierFromReference:[_store referenceObjectForObjectID:found[i]]] path]);

        [out setObject:ids.sort() forKey:kinds[k]];
    }

    return out;
}

- (void)testChangesAreFoundByReadingAgainWhereThereIsNoDelta
{
    [self openWithOptions:nil];

    var zebra = [self animalNamed:@"Zebra"],
        first = [self remoteChanges];

    [self assert:0 equals:[[first userInfo] count] message:@"the first read starts tracking"];

    [_transport setState:@"changed"];

    var changes = [self remoteChanges],
        keys = [self keysIn:changes];

    [self assert:[@"Animals(7)"] equals:[keys objectForKey:CPInsertedObjectIDsKey]];
    [self assert:[@"Animals(1)"] equals:[keys objectForKey:CPUpdatedObjectIDsKey]];
    [self assert:[@"Animals(3)"] equals:[keys objectForKey:CPDeletedObjectIDsKey]];
    [self assertTrue:[[_transport hits] containsObject:@"changed-animals.json"]];

    [_context mergeChangesFromContextDidSaveNotification:changes];
    [self assert:@"Zed" equals:[zebra valueForKey:@"name"] message:@"merged: the object shows the service's change"];

    // LATER: persistent history - one transaction by ODataRemoteChangesAuthor,
    // its three changes, the update's updatedProperties, nothing after its token.
}

- (void)testChangesAreReadFromTheDeltaLink
{
    [self openWithOptions:@{ ODataIncrementalStoreTrackedEntitiesOption: [@"Animal"] }];
    [_transport setState:@"delta"];

    var zebra = [self animalNamed:@"Zebra"];

    [self remoteChanges];
    [self assertTrue:[[_transport hits] containsObject:@"delta-animals.json"] message:@"asked to track changes: " + [[_transport hits] description]];

    var changes = [self remoteChanges],
        keys = [self keysIn:changes];

    [self assert:[@"Animals(7)"] equals:[keys objectForKey:CPInsertedObjectIDsKey]];
    [self assert:[@"Animals(1)", @"Animals(2)"] equals:[keys objectForKey:CPUpdatedObjectIDsKey] message:@"Leo's keeper link was taken away"];
    [self assert:[@"Animals(3)"] equals:[keys objectForKey:CPDeletedObjectIDsKey]];
    [_context mergeChangesFromContextDidSaveNotification:changes];
    [self assert:@"Zed" equals:[zebra valueForKey:@"name"]];
    [self assert:@"Herbivore" equals:[zebra valueForKey:@"diet"] message:@"a partial change keeps the rest of the row"];

    changes = [self remoteChanges];
    [self assert:0 equals:[[changes userInfo] count]];
    [self assertTrue:[[_transport hits] containsObject:@"delta-animals-2.json"] message:@"the next delta link is followed"];
}

// LATER: persistent history - CPPersistentHistoryChangeRequest, its
// transactions, changes and tokens are not in the port's master yet.
- (void)later_testSavesAreTransactions
{
}

@end
