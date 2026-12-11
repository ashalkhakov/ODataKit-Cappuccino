/*
 * ODataSnapshotStoreTest.j
 * ODataKit for Cappuccino
 *
 * Adapted from ODataKit's Tests/ODataSnapshotStoreTests.m: the store and
 * the client against recorded OData v4 pairs.  No live endpoint.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * PORT: ODataKit's store answers inside -executeRequest:...; this one is
 * asked to prepare first.  The tests ask as ODataKit's do, through helpers
 * that prepare, let the snapshot transport deliver, and then ask.  What
 * goes through the context is a CPAsynchronousFetchRequest and a
 * -saveWithCompletionHandler:.  The client's own tests are
 * ODataClientTest.j's.
 */

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>
@import <CoreData/CoreData.j>

@import "../ODataKit/ODataKit.j"
@import "ODataSnapshotTransport.j"
@import "OISCatalogModel.j"

var OISServiceRoot = function()
{
    return [CPURL URLWithString:@"https://odata.test/V4/Northwind.svc/"];
};

@implementation ODataSnapshotStoreTest : OJTestCase
{
    ODataSnapshotTransport _transport;
    ODataIncrementalStore  _store;
    CPManagedObjectContext _context;
    CPError                _lastError;
}

- (void)setUp
{
    var error = nil;

    _transport = [[ODataSnapshotTransport alloc] initWithDirectory:ODataSnapshotDirectory() serviceRoot:OISServiceRoot() error:@ref(error)];
    [self assertNotNull:_transport message:[error description]];

    [ODataIncrementalStore registerStore];

    var model = OISCatalogModel();

    [self assertNotNull:model message:@"Tests/Fixtures/Catalog.momd"];

    var coordinator = [[CPPersistentStoreCoordinator alloc] initWithManagedObjectModel:model],
        description = [CPPersistentStoreDescription persistentStoreDescriptionWithURL:OISServiceRoot()],
        added = NO;

    [description setType:[ODataIncrementalStore storeType]];
    [description setOption:_transport forKey:ODataIncrementalStoreTransportOption];

    [coordinator addPersistentStoreWithDescription:description completionHandler:function(aDescription, addError)
    {
        added = YES;
        error = addError;
    }];
    [self assertFalse:added message:@"$metadata has not been read"];
    [_transport deliver];
    [self assertTrue:added];
    [self assertNull:error message:[error description]];

    _store = [[coordinator persistentStores] firstObject];
    [self assertTrue:[_store isKindOfClass:[ODataIncrementalStore class]]];

    _context = [[CPManagedObjectContext alloc] initWithConcurrencyType:CPMainQueueConcurrencyType];
    [_context setPersistentStoreCoordinator:coordinator];
    _lastError = nil;
}

// Every request the store made has to be one a real service would take:
// version headers, a JSON Content-Type on a body, an Accept that admits
// the response. The snapshot transport refuses the rest.
- (void)tearDown
{
    if (_transport)
        [self assert:[] equals:[_transport refusals] message:@"requests a service would refuse"];
}

/* --- port only: asking as ODataKit's tests ask ------------------------ */

- (void)assertHit:(CPString)name
{
    [self assertTrue:[[_transport hits] containsObject:name] message:name + @" not among " + [[_transport hits] description]];
}

/* What the context asks first; NO with _lastError. */
- (BOOL)prepare:(CPPersistentStoreRequest)request
{
    var answered = NO;

    _lastError = nil;
    [_store prepareRequest:request withContext:_context completionHandler:function(error)
    {
        answered = YES;
        _lastError = error;
    }];
    [self assertFalse:answered message:@"a store answers later, never before it returns"];
    [_transport deliver];
    [self assertTrue:answered message:@"the store did not answer"];

    return _lastError == nil;
}

/* -executeRequest:withContext:error:, once the store has prepared. */
- (id)execute:(CPPersistentStoreRequest)request
{
    if (![self prepare:request])
        return nil;

    var error = nil,
        result = [_store executeRequest:request withContext:_context error:@ref(error)];

    _lastError = error;

    return result;
}

- (CPIncrementalStoreNode)valuesFor:(CPManagedObjectID)objectID
{
    var node = [_store newValuesForObjectWithID:objectID withContext:_context error:nil];

    if (node != nil)
        return node;

    _lastError = nil;
    [_store prepareValuesForObjectWithID:objectID withContext:_context completionHandler:function(error)
    {
        _lastError = error;
    }];
    [_transport deliver];

    return [_store newValuesForObjectWithID:objectID withContext:_context error:nil];
}

- (id)valueFor:(CPRelationshipDescription)relationship of:(CPManagedObjectID)objectID
{
    var value = [_store newValueForRelationship:relationship forObjectWithID:objectID withContext:_context error:nil];

    if (value != nil)
        return value;

    _lastError = nil;
    [_store prepareValueForRelationship:relationship forObjectWithID:objectID withContext:_context completionHandler:function(error)
    {
        _lastError = error;
    }];
    [_transport deliver];

    return [_store newValueForRelationship:relationship forObjectWithID:objectID withContext:_context error:nil];
}

/* Through the context: the objects, or nil with _lastError. */
- (CPArray)fetch:(CPFetchRequest)fetch
{
    var found = nil;

    _lastError = nil;
    [_context executeRequest:[[CPAsynchronousFetchRequest alloc] initWithFetchRequest:fetch completionBlock:function(result)
    {
        found = [result finalResult];
        _lastError = [result operationError];
    }] error:nil];
    [_transport deliver];

    return found;
}

- (CPArray)fetch:(CPString)entityName where:(CPPredicate)predicate
{
    var fetch = [CPFetchRequest fetchRequestWithEntityName:entityName];

    [fetch setPredicate:predicate];

    var rows = [self fetch:fetch];

    [self assertNotNull:rows message:[_lastError description]];

    return rows;
}

/* nil when saved, or the error. */
- (CPError)trySave
{
    var answer = @"nothing";

    [_context saveWithCompletionHandler:function(error)
    {
        answer = error;
    }];
    [_transport deliver];
    [self assertFalse:answer === @"nothing" message:@"the save did not end"];

    return answer;
}

- (void)save
{
    var error = [self trySave];

    [self assertNull:error message:[error description]];
}

- (CPEntityDescription)productEntity
{
    return [[[[_store persistentStoreCoordinator] managedObjectModel] entitiesByName] objectForKey:@"Product"];
}

- (CPFetchRequest)productFetch
{
    var fetch = [CPFetchRequest fetchRequestWithEntityName:@"Product"];

    [fetch setEntity:[self productEntity]];
    [fetch setReturnsObjectsAsFaults:YES];

    return fetch;
}

/* unitPrice > 20 AND discontinued == NO, by name, at most 25: Products(4)
   and (6), the filter snapshot. */
- (CPFetchRequest)filterFetch
{
    var fetch = [self productFetch];

    [fetch setPredicate:[CPPredicate predicateWithFormat:@"unitPrice > 20 AND discontinued == NO"]];
    [fetch setSortDescriptors:[[CPSortDescriptor sortDescriptorWithKey:@"name" ascending:YES]]];
    [fetch setFetchLimit:25];

    return fetch;
}

- (CPArray)filteredIDs
{
    var fetch = [self filterFetch];

    [fetch setResultType:CPManagedObjectIDResultType];

    return [self execute:fetch];
}

- (CPArray)filteredProducts
{
    var rows = [self fetch:[self filterFetch]];

    [self assert:2 equals:[rows count] message:[_lastError description]];

    return rows;
}

- (CPManagedObject)productFour
{
    return [self filteredProducts][0];
}

- (CPManagedObject)categoryWithID:(int)categoryID
{
    var categories = [self fetch:@"Category" where:nil];

    for (var index = 0; index < categories.length; index++)
        if ([[categories[index] valueForKey:@"id"] intValue] === categoryID)
            return categories[index];

    [self fail:@"no Categories(" + categoryID + @")"];

    return nil;
}

- (CPManagedObject)newProductNamed:(CPString)name
{
    var product = [CPEntityDescription insertNewObjectForEntityForName:@"Product" inManagedObjectContext:_context];

    [product setValue:name forKey:@"name"];

    return product;
}

/* --- reads ------------------------------------------------------------ */

- (void)testMetadataSnapshotIsRequiredToOpen
{
    [self assertNotNull:[[_store metadata] objectForKey:CPStoreTypeKey]];
    [self assertHit:@"metadata.json"];
}

- (void)testAStoreAddedAtOnceOpensWithoutAsking
{
    var coordinator = [[CPPersistentStoreCoordinator alloc] initWithManagedObjectModel:OISCatalogModel()],
        before = [[_transport hits] count],
        error = nil,
        store = [coordinator addPersistentStoreWithType:[ODataIncrementalStore storeType] configuration:nil URL:OISServiceRoot()
                                                options:@{ ODataIncrementalStoreTransportOption: _transport } error:@ref(error)];

    [self assertNotNull:store message:[error description]];
    [self assert:before equals:[[_transport hits] count]];
    [self assert:0 equals:[_transport deliver]];
}

- (void)testFetchedRowsNeedNoFurtherRequests
{
    var products = [self fetch:[self filterFetch]],
        before = [[_transport hits] count];

    [self assert:2 equals:[products count] message:[_lastError description]];

    for (var index = 0; index < products.length; index++)
    {
        [self assertNotNull:[products[index] valueForKey:@"name"]];
        // The row named its category (Category($select=CategoryID)), so the
        // relationship is known without asking.
        [self assertNotNull:[[products[index] valueForKey:@"category"] objectID]];
    }

    [self assert:0 equals:[_transport deliver] message:@"firing the faults asked the service"];
    [self assert:before equals:[[_transport hits] count] message:@"firing the faults went back to the service"];
}

- (void)testFetchFilterHitsCollectionSnapshot
{
    var ids = [self filteredIDs];

    [self assertNull:_lastError message:[_lastError description]];
    [self assert:2 equals:[ids count]];
    [self assertHit:@"products-filter.json"];
}

- (void)testCountUsesPlainTextSnapshot
{
    var fetch = [self productFetch];

    [fetch setResultType:CPCountResultType];
    [fetch setPredicate:[CPPredicate predicateWithFormat:@"discontinued == NO"]];

    var result = [self execute:fetch];

    [self assertNull:_lastError message:[_lastError description]];
    [self assert:5 equals:result[0]];
    [self assertHit:@"products-count.json"];
}

- (void)testDictionarySelect
{
    var fetch = [self productFetch];

    [fetch setResultType:CPDictionaryResultType];
    [fetch setPropertiesToFetch:[@"name", @"unitPrice"]];

    var rows = [self execute:fetch];

    [self assertNull:_lastError message:[_lastError description]];
    [self assert:2 equals:[rows count]];
    [self assert:@"Chai" equals:[rows[0] objectForKey:@"name"]];
    [self assertHit:@"products-select.json"];
}

- (void)testFaultFulfillmentHitsEntityByKey
{
    // An object ID the store has no row for, as a URI or another context
    // could hand it: firing its fault is a GET by key.
    var four = [[ODataResourceIdentifier alloc] initWithEntitySet:@"Products" keys:@{ @"ProductID": 4 }],
        oid = [_store newObjectIDForEntity:[self productEntity] referenceObject:[four data]];

    [self assertNull:[_store newValuesForObjectWithID:oid withContext:_context error:nil] message:@"not read yet"];

    var node = [self valuesFor:oid];

    [self assertNull:_lastError message:[_lastError description]];
    [self assertNotNull:node];
    [self assert:@"Chef Anton's Cajun Seasoning"
          equals:[node valueForPropertyDescription:[[[self productEntity] attributesByName] objectForKey:@"name"]]];
    [self assertHit:@"product-by-key.json"];
}

- (void)testAFaultOfTheContextFillsWhenItsRowArrives
{
    var four = [[ODataResourceIdentifier alloc] initWithEntitySet:@"Products" keys:@{ @"ProductID": 4 }],
        oid = [_store newObjectIDForEntity:[self productEntity] referenceObject:[four data]],
        product = [_context objectWithID:oid];

    [self assertNull:[product valueForKey:@"name"] message:@"its row has not arrived"];
    [_transport deliver];
    [self assert:@"Chef Anton's Cajun Seasoning" equals:[product valueForKey:@"name"]];
    [self assertHit:@"product-by-key.json"];
}

- (void)testRelationshipNavigation
{
    var ids = [self filteredIDs],
        rel = [[[self productEntity] relationshipsByName] objectForKey:@"category"];

    /* PORT: the row named its category, so ODataKit's store would not
       ask either were it not asked directly; forget what the row said. */
    [_store discardCachedRowsForObjectIDs:[ids[0]]];

    var value = [self valueFor:rel of:ids[0]];

    [self assertNull:_lastError message:[_lastError description]];
    [self assertTrue:[value isKindOfClass:[CPManagedObjectID class]]];
    [self assertHit:@"product-category.json"];
}

- (void)testExpandPrefetch
{
    var fetch = [self productFetch];

    [fetch setRelationshipKeyPathsForPrefetching:[@"category"]];
    [fetch setResultType:CPManagedObjectIDResultType];

    var ids = [self execute:fetch];

    [self assertNull:_lastError message:[_lastError description]];
    [self assert:1 equals:[ids count]];
    [self assertHit:@"products-expand.json"];
}

- (void)testFetchFollowsNextLinks
{
    var fetch = [self productFetch];

    [fetch setPredicate:[CPPredicate predicateWithFormat:@"unitPrice < 10"]];
    [fetch setResultType:CPManagedObjectIDResultType];

    var ids = [self execute:fetch];

    [self assertNull:_lastError message:[_lastError description]];
    [self assert:3 equals:[ids count]];
    [self assertHit:@"products-page-1.json"];
    [self assertHit:@"products-page-2.json"];
}

- (CPManagedObjectID)categoryOfFirstFilteredProduct
{
    var ids = [self filteredIDs],
        rel = [[[self productEntity] relationshipsByName] objectForKey:@"category"];

    return [self valueFor:rel of:ids[0]];
}

- (void)testToManyRelationshipFollowsNextLinks
{
    var category = [self categoryOfFirstFilteredProduct];

    [self assertTrue:[category isKindOfClass:[CPManagedObjectID class]]];

    var products = [[[category entity] relationshipsByName] objectForKey:@"products"],
        ids = [self valueFor:products of:category];

    [self assertNull:_lastError message:[_lastError description]];
    [self assert:2 equals:[ids count]];
    [self assertHit:@"category-products-page-2.json"];
}

- (void)testPredicateComparesObjectsByKey
{
    var category = [self categoryOfFirstFilteredProduct],
        fetch = [self productFetch];

    [fetch setPredicate:[CPPredicate predicateWithFormat:@"category == %@", category]];
    [fetch setResultType:CPManagedObjectIDResultType];

    var ids = [self execute:fetch];

    [self assertNull:_lastError message:[_lastError description]];
    [self assert:2 equals:[ids count]];
    [self assertHit:@"products-by-category.json"];
}

- (void)testFailedFetchIsAnErrorNotAnEmptyResult
{
    var fetch = [self productFetch];

    [fetch setPredicate:[CPPredicate predicateWithFormat:@"unitPrice > 999"]];

    [self assertNull:[self execute:fetch]];
    [self assertNotNull:_lastError];
}

- (void)testAFailedFetchOfTheContextIsItsError
{
    var fetch = [self productFetch];

    [fetch setPredicate:[CPPredicate predicateWithFormat:@"unitPrice > 999"]];

    [self assertNull:[self fetch:fetch]];
    [self assertNotNull:_lastError];
}

- (void)testServiceErrorBecomesTheError
{
    var fetch = [self productFetch];

    [fetch setPredicate:[CPPredicate predicateWithFormat:@"unitPrice > 5000"]];

    [self assertNull:[self execute:fetch]];
    [self assert:ODataIncrementalStoreErrorHTTP + 400 equals:[_lastError code]];
    [self assert:@"The filter is not valid." equals:[_lastError localizedDescription]];
    [self assert:400 equals:[[_lastError userInfo] objectForKey:ODataErrorHTTPStatusKey]];
    [self assert:@"InvalidFilter" equals:[[_lastError userInfo] objectForKey:ODataErrorCodeKey]];
    [self assert:@"$filter" equals:[[_lastError userInfo] objectForKey:ODataErrorTargetKey]];

    var details = [[_lastError userInfo] objectForKey:ODataErrorDetailsKey];

    [self assert:1 equals:[details count]];
    [self assert:@"UnitPrice" equals:[details[0] objectForKey:@"target"]];
}

- (void)testFetchBatchSizeAsksForThatPageSize
{
    var fetch = [self productFetch];

    [fetch setPredicate:[CPPredicate predicateWithFormat:@"unitPrice > 100"]];
    [fetch setFetchBatchSize:2];
    [fetch setResultType:CPManagedObjectIDResultType];

    var ids = [self execute:fetch];

    [self assertNull:_lastError message:[_lastError description]];
    [self assert:1 equals:[ids count]];
    [self assertHit:@"products-page-size.json"];
}

- (void)testDiscardedRowsAreReadAgain
{
    var product = [self productFour],
        before = [[_transport hits] count];

    [self assertNotNull:[_store newValuesForObjectWithID:[product objectID] withContext:_context error:nil]];
    [self assert:before equals:[[_transport hits] count] message:@"the fetched row serves the fault"];

    [_store discardCachedRowsForObjectIDs:[[product objectID]]];
    [self assertNull:[_store newValuesForObjectWithID:[product objectID] withContext:_context error:nil]];
    [self assertNotNull:[self valuesFor:[product objectID]] message:[_lastError description]];
    [self assert:@"product-by-key.json" equals:[[_transport hits] lastObject]];
}

/* --- writes, asked of the store ---------------------------------------- */

- (void)testInsertPostsEntity
{
    var object = [self newProductNamed:@"New Blend"];

    [object setValue:9.5 forKey:@"unitPrice"];
    [object setValue:NO forKey:@"discontinued"];

    /* PORT: the POST is the save's; ODataKit posts in
       -obtainPermanentIDsForObjects:error:, which here answers from it. */
    var save = [[CPSaveChangesRequest alloc] initWithInsertedObjects:[CPSet setWithObject:object] updatedObjects:nil deletedObjects:nil lockedObjects:nil];

    [self assertNull:[_store obtainPermanentIDsForObjects:[object] error:nil] message:@"not posted yet"];
    [self assertTrue:[self prepare:save] message:[_lastError description]];

    /* as a context does: the IDs, then the request */
    var ids = [_store obtainPermanentIDsForObjects:[object] error:nil];

    [self assert:1 equals:[ids count]];
    [self assertFalse:[ids[0] isTemporaryID]];
    [self assertHit:@"product-create.json"];
}

- (void)testPatchSendsIfMatch
{
    var oids = [self filteredIDs];

    [self assertNull:_lastError message:[_lastError description]];

    var object = [_context objectWithID:oids[0]];

    // Filter snapshot already has UnitPrice 22 on Products(4).
    [object setValue:23 forKey:@"unitPrice"];

    var save = [[CPSaveChangesRequest alloc] initWithInsertedObjects:nil updatedObjects:[CPSet setWithObject:object] deletedObjects:nil lockedObjects:nil],
        result = [self execute:save];

    [self assertNull:_lastError message:[_lastError description]];
    [self assert:[] equals:result];
    [self assertHit:@"product-patch.json"];
}

- (void)testDelete
{
    var oids = [self filteredIDs],
        object = [_context objectWithID:oids[0]],
        save = [[CPSaveChangesRequest alloc] initWithInsertedObjects:nil updatedObjects:nil deletedObjects:[CPSet setWithObject:object] lockedObjects:nil],
        result = [self execute:save];

    [self assertNull:_lastError message:[_lastError description]];
    [self assert:[] equals:result];
    [self assertHit:@"product-delete.json"];
}

- (void)testNewObjectsArePostedInDependencyOrder
{
    var category = [CPEntityDescription insertNewObjectForEntityForName:@"Category" inManagedObjectContext:_context];

    [category setValue:@"Teas" forKey:@"name"];

    var product = [self newProductNamed:@"Earl Grey"];

    [product setValue:category forKey:@"category"];

    // The product comes first here; the category has to be posted first.
    var save = [[CPSaveChangesRequest alloc] initWithInsertedObjects:[CPSet setWithArray:[product, category]] updatedObjects:nil deletedObjects:nil lockedObjects:nil];

    [self assertTrue:[self prepare:save] message:[_lastError description]];

    var ids = [_store obtainPermanentIDsForObjects:[product, category] error:nil];

    [self assert:2 equals:[ids count]];

    var categoryAt = [[_transport hits] indexOfObject:@"category-create.json"],
        productAt = [[_transport hits] indexOfObject:@"product-create-in-new-category.json"];

    [self assertTrue:categoryAt !== CPNotFound];
    [self assertTrue:productAt !== CPNotFound];
    [self assertTrue:categoryAt < productAt];
    [self assert:@"Product" equals:[[ids[0] entity] name]];
}

/* --- writes through the context ---------------------------------------- */

- (void)testETagsGoBackExactlyAsGiven
{
    var pears = [self fetch:@"Product" where:[CPPredicate predicateWithFormat:@"name == %@", @"Uncle Bob's Organic Dried Pears"]][0];

    [pears setValue:[CPDecimalNumber decimalNumberWithString:@"31"] forKey:@"unitPrice"];
    [self save];
    [self assertHit:@"product-opaque-patch-1.json"];

    // The next write sends the ETag the first one came back with.
    [pears setValue:[CPDecimalNumber decimalNumberWithString:@"32"] forKey:@"unitPrice"];
    [self save];
    [self assertHit:@"product-opaque-patch-2.json"];
}

- (void)testNoETagMeansNoIfMatch
{
    var tofu = [self fetch:@"Product" where:[CPPredicate predicateWithFormat:@"name == %@", @"Tofu"]][0];

    [tofu setValue:[CPDecimalNumber decimalNumberWithString:@"24"] forKey:@"unitPrice"];
    [self save];
    [self assertHit:@"product-untagged-patch.json"];
}

- (void)testToOneChangePutsTheReference
{
    var product = [self productFour];

    [product setValue:[self categoryWithID:1] forKey:@"category"];
    [self save];
    [self assertHit:@"product-rebind.json"];
    // The reference changed the entity; its ETag is read back.
    [self assert:@"product-by-key.json" equals:[[_transport hits] lastObject]];
}

- (void)testClearingToOneDeletesTheReference
{
    var product = [self productFour];

    [self assertNotNull:[product valueForKey:@"category"]];
    [product setValue:nil forKey:@"category"];
    [self save];
    [self assertHit:@"product-unbind.json"];
}

- (void)testInsertBindsToOne
{
    var category = [self categoryWithID:2],
        product = [self newProductNamed:@"Bound Blend"];

    [product setValue:[CPDecimalNumber decimalNumberWithString:@"5"] forKey:@"unitPrice"];
    [product setValue:category forKey:@"category"];
    [self save];
    [self assertHit:@"product-create-bound.json"];
    [self assertFalse:[[product objectID] isTemporaryID]];
}

- (void)testInsertAnsweredWith204ReadsLocation
{
    [self newProductNamed:@"Quiet Blend"];
    [self save];
    [self assertHit:@"product-create-204.json"];
    [self assertHit:@"product-79.json"];
}

- (void)testClientChosenKeyIsSent
{
    var product = [self newProductNamed:@"Keyed Blend"];

    [product setValue:90 forKey:@"id"];
    [self save];
    [self assertHit:@"product-create-keyed.json"];
}

- (void)testManyToManyChangesAreReferences
{
    var product = [self productFour],
        suppliers = [self fetch:@"Supplier" where:nil],
        exotic = nil,
        cajun = nil;

    for (var index = 0; index < suppliers.length; index++)
    {
        if ([[suppliers[index] valueForKey:@"id"] intValue] === 1)
            exotic = suppliers[index];

        if ([[suppliers[index] valueForKey:@"id"] intValue] === 2)
            cajun = suppliers[index];
    }

    /* PORT: the members are asked for when first read, and arrive. */
    [product valueForKey:@"suppliers"];
    [_transport deliver];
    [self assertTrue:[[product valueForKey:@"suppliers"] containsObject:cajun]];

    var members = [product mutableSetValueForKey:@"suppliers"];

    [members addObject:exotic];
    [members removeObject:cajun];
    [self save];

    // Product sorts before Supplier, so only the Product side is written.
    [self assert:[2] equals:[_transport batches]];
    [self assertHit:@"product-suppliers-ref-add.json"];
    [self assertHit:@"product-suppliers-ref-remove.json"];
}

- (void)testWritesGoToTheEditLink
{
    var ikura = [self fetch:@"Product" where:[CPPredicate predicateWithFormat:@"name == %@", @"Ikura"]][0];

    [ikura setValue:[CPDecimalNumber decimalNumberWithString:@"32"] forKey:@"unitPrice"];
    [self save];
    [self assertHit:@"product-edit-link-patch.json"];
}

/* --- atomic saves ------------------------------------------------------ */

- (void)testSaveOfSeveralRequestsIsOneChangeSet
{
    var products = [self filteredProducts];

    [products[0] setValue:[CPDecimalNumber decimalNumberWithString:@"23"] forKey:@"unitPrice"];
    [products[1] setValue:[CPDecimalNumber decimalNumberWithString:@"26"] forKey:@"unitPrice"];
    [self save];
    [self assert:[2] equals:[_transport batches]];
    [self assertHit:@"product-patch.json"];
    [self assertHit:@"product-6-patch.json"];
    [self assertFalse:[_context hasChanges]];
}

- (void)testFailedChangeSetFailsTheSave
{
    var products = [self filteredProducts];

    [products[0] setValue:[CPDecimalNumber decimalNumberWithString:@"23"] forKey:@"unitPrice"];
    // No service would accept this one: there is no snapshot for it.
    [products[1] setValue:[CPDecimalNumber decimalNumberWithString:@"99"] forKey:@"unitPrice"];

    [self assertNotNull:[self trySave]];
    [self assert:[2] equals:[_transport batches]];
    [self assertTrue:[_context hasChanges] message:@"what was not saved is still to save"];
}

- (void)testServiceWithoutBatchGetsRequestsOneAtATime
{
    [_transport setRefusesBatches:YES];

    var products = [self filteredProducts];

    [products[0] setValue:[CPDecimalNumber decimalNumberWithString:@"23"] forKey:@"unitPrice"];
    [products[1] setValue:[CPDecimalNumber decimalNumberWithString:@"26"] forKey:@"unitPrice"];
    [self save];
    [self assert:[] equals:[_transport batches]];
    [self assertHit:@"product-patch.json"];
    [self assertHit:@"product-6-patch.json"];
}

/* PORT: the store's own PATCH, refused with 412: a save conflict, as a
   context has them.  (Numbers as numbers, as product-precondition.json
   was recorded.) */
- (void)testAStaleRowIsASaveConflict
{
    var coordinator = [[CPPersistentStoreCoordinator alloc] initWithManagedObjectModel:OISCatalogModel()],
        description = [CPPersistentStoreDescription persistentStoreDescriptionWithURL:OISServiceRoot()];

    [description setType:[ODataIncrementalStore storeType]];
    [description setOption:_transport forKey:ODataIncrementalStoreTransportOption];
    [description setOption:NO forKey:ODataIncrementalStoreIEEE754CompatibleOption];
    [coordinator addPersistentStoreWithDescription:description completionHandler:nil];
    [_transport deliver];

    var store = [[coordinator persistentStores] firstObject],
        context = [[CPManagedObjectContext alloc] initWithConcurrencyType:CPMainQueueConcurrencyType],
        four = [[ODataResourceIdentifier alloc] initWithEntitySet:@"Products" keys:@{ @"ProductID": 4 }],
        product = nil,
        answer = @"nothing";

    [context setPersistentStoreCoordinator:coordinator];
    product = [context objectWithID:[store newObjectIDForEntity:[[[coordinator managedObjectModel] entitiesByName] objectForKey:@"Product"] referenceObject:[four data]]];
    [product valueForKey:@"name"];
    [_transport deliver];
    [self assert:@"Chef Anton's Cajun Seasoning" equals:[product valueForKey:@"name"]];

    /* The service's row has moved on: its ETag is no longer the one the
       read gave. */
    [store rememberETag:@"W/\"stale\"" forObjectID:[product objectID]];
    [product setValue:[CPDecimalNumber decimalNumberWithString:@"1"] forKey:@"unitPrice"];
    [context saveWithCompletionHandler:function(error)
    {
        answer = error;
    }];
    [_transport deliver];

    [self assertNotNull:answer];
    [self assertTrue:[[_transport hits] containsObject:@"product-precondition.json"] message:[answer description]];
    [self assert:CPPersistentStoreSaveConflictsError equals:[answer code] message:[answer description]];
    [self assertTrue:[[[answer userInfo] objectForKey:@"conflictList"] count] === 1];
}

@end
