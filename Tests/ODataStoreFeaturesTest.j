/*
 * ODataStoreFeaturesTest.j
 * ODataKit for Cappuccino
 *
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// PORT: no file of ODataKit's. What its ODataServiceTests.m asks of the
// store against ODataKit's own server (-testClientsHearTheMessages,
// -testClientsHeedTheCapabilities, -testClientsGroupAndAggregate,
// -testIncrementalStoreComputes, -testTheClientsPropertyBag,
// -testStreamsThroughTheStore, -testTheClientKeepsWhatIsNotServed), which
// is not translated, asked here of a service written down in the test: a
// small shop, its $metadata and every exchange (OISScriptedTransport.j).
// A request the store should not make has no answer, and fails the test.
//
// OData 4.01 Part 1 sections 11.2 (requesting data), 11.4 (data
// modification) and 11.4.7-8 (media entities and streams); the
// Capabilities, Validation, Core and Aggregation vocabularies; Data
// Aggregation 4.0 section 3 ($apply).

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>
@import <CoreData/CoreData.j>

@import "../ODataKit/ODataKit.j"
@import "OISScriptedTransport.j"

var OISShopRoot = function()
{
    return [CPURL URLWithString:@"https://shop.test/odata/"];
};

var OISShopAttribute = function(/* CPString */ name, /* CPAttributeType */ type, /* CPDictionary */ userInfo)
{
    var attr = [[CPAttributeDescription alloc] init];

    [attr setName:name];
    [attr setAttributeType:type];
    [attr setOptional:YES];

    if (userInfo)
        [attr setUserInfo:userInfo];

    return attr;
};

var OISShopEntity = function(/* CPString */ name)
{
    var entity = [[CPEntityDescription alloc] init];

    [entity setName:name];
    [entity setManagedObjectClassName:@"CPManagedObject"];

    return entity;
};

// Category and its products; a product has a secret the service does not
// serve and a bag for what its open type adds; a document is a media
// entity; an entry of the ledger is what the service restricts.
var OISShopModel = function()
{
    var category = OISShopEntity(@"Category"),
        product = OISShopEntity(@"Product"),
        doc = OISShopEntity(@"Document"),
        entry = OISShopEntity(@"Entry");

    var categoryOf = [[CPRelationshipDescription alloc] init];

    [categoryOf setName:@"category"];
    [categoryOf setDestinationEntity:category];
    [categoryOf setMinCount:0];
    [categoryOf setMaxCount:1];
    [categoryOf setOptional:YES];

    var products = [[CPRelationshipDescription alloc] init];

    [products setName:@"products"];
    [products setDestinationEntity:product];
    [products setMinCount:0];
    [products setMaxCount:0];
    [products setOptional:YES];
    [categoryOf setInverseRelationship:products];
    [products setInverseRelationship:categoryOf];

    [category setProperties:[OISShopAttribute(@"id", CPInteger32AttributeType), OISShopAttribute(@"name", CPStringAttributeType), products]];
    [product setProperties:[OISShopAttribute(@"id", CPInteger32AttributeType), OISShopAttribute(@"name", CPStringAttributeType),
                            OISShopAttribute(@"price", CPDoubleAttributeType), OISShopAttribute(@"stock", CPInteger32AttributeType),
                            OISShopAttribute(@"secret", CPStringAttributeType, @{ @"OData.served": @"NO" }),
                            OISShopAttribute(@"extras", CPTransformableAttributeType, @{ @"OData.dynamicProperties": @"YES" }),
                            categoryOf]];
    [doc setProperties:[OISShopAttribute(@"id", CPInteger32AttributeType), OISShopAttribute(@"title", CPStringAttributeType)]];
    [entry setProperties:[OISShopAttribute(@"id", CPInteger32AttributeType), OISShopAttribute(@"amount", CPDoubleAttributeType),
                          OISShopAttribute(@"note", CPStringAttributeType)]];
    [entry setUserInfo:@{ @"OData.entitySet": @"Ledger" }];

    var model = [[CPManagedObjectModel alloc] init];

    [model setEntities:[category, product, doc, entry]];

    return model;
};

// The shop's $metadata: `version` is its Edmx Version, `apply` what the
// Products set's Aggregation.ApplySupported is ("" for none), `categories`
// what else the Categories set is annotated with (none when omitted).
var OISShopCSDL = function(/* CPString */ version, /* CPString */ apply, /* CPString */ categories)
{
    return @"<?xml version=\"1.0\"?>" +
    @"<edmx:Edmx xmlns:edmx=\"http://docs.oasis-open.org/odata/ns/edmx\" Version=\"" + version + @"\">" +
    @"<edmx:DataServices><Schema xmlns=\"http://docs.oasis-open.org/odata/ns/edm\" Namespace=\"Shop\" Alias=\"Self\">" +
    @"<EntityType Name=\"Category\"><Key><PropertyRef Name=\"ID\"/></Key>" +
    @"<Property Name=\"ID\" Type=\"Edm.Int32\" Nullable=\"false\"/><Property Name=\"Name\" Type=\"Edm.String\"/>" +
    @"<NavigationProperty Name=\"Products\" Type=\"Collection(Self.Product)\" Partner=\"Category\"/></EntityType>" +
    @"<EntityType Name=\"Product\" OpenType=\"true\"><Key><PropertyRef Name=\"ID\"/></Key>" +
    @"<Property Name=\"ID\" Type=\"Edm.Int32\" Nullable=\"false\"/><Property Name=\"Name\" Type=\"Edm.String\"/>" +
    @"<Property Name=\"Price\" Type=\"Edm.Double\"/>" +
    @"<Property Name=\"Stock\" Type=\"Edm.Int32\"><Annotation Term=\"Validation.MultipleOf\" Decimal=\"5\"/></Property>" +
    @"<Property Name=\"Photo\" Type=\"Edm.Stream\"/>" +
    @"<NavigationProperty Name=\"Category\" Type=\"Self.Category\" Partner=\"Products\"/></EntityType>" +
    @"<EntityType Name=\"Document\" HasStream=\"true\"><Key><PropertyRef Name=\"ID\"/></Key>" +
    @"<Property Name=\"ID\" Type=\"Edm.Int32\" Nullable=\"false\"/><Property Name=\"Title\" Type=\"Edm.String\"/></EntityType>" +
    @"<EntityType Name=\"Entry\"><Key><PropertyRef Name=\"ID\"/></Key>" +
    @"<Property Name=\"ID\" Type=\"Edm.Int32\" Nullable=\"false\"/><Property Name=\"Amount\" Type=\"Edm.Double\"/>" +
    @"<Property Name=\"Note\" Type=\"Edm.String\"/></EntityType>" +
    @"<EntityContainer Name=\"Container\">" +
    @"<EntitySet Name=\"Categories\" EntityType=\"Self.Category\"><NavigationPropertyBinding Path=\"Products\" Target=\"Products\"/>" +
    (categories || @"") + @"</EntitySet>" +
    @"<EntitySet Name=\"Products\" EntityType=\"Self.Product\"><NavigationPropertyBinding Path=\"Category\" Target=\"Categories\"/>" + apply +
    @"<Annotation Term=\"Capabilities.UpdateRestrictions\"><Record><PropertyValue Property=\"FilterSegmentSupported\" Bool=\"true\"/></Record></Annotation>" +
    @"<Annotation Term=\"Capabilities.DeleteRestrictions\"><Record><PropertyValue Property=\"FilterSegmentSupported\" Bool=\"true\"/></Record></Annotation>" +
    @"</EntitySet>" +
    @"<EntitySet Name=\"Documents\" EntityType=\"Self.Document\"/>" +
    @"<EntitySet Name=\"Ledger\" EntityType=\"Self.Entry\">" +
    @"<Annotation Term=\"Capabilities.InsertRestrictions\"><Record><PropertyValue Property=\"Insertable\" Bool=\"false\"/></Record></Annotation>" +
    @"<Annotation Term=\"Capabilities.DeleteRestrictions\"><Record><PropertyValue Property=\"Deletable\" Bool=\"false\"/></Record></Annotation>" +
    @"<Annotation Term=\"Capabilities.UpdateRestrictions\"><Record><PropertyValue Property=\"NonUpdatableProperties\">" +
    @"<Collection><PropertyPath>Note</PropertyPath></Collection></PropertyValue></Record></Annotation>" +
    @"<Annotation Term=\"Capabilities.FilterRestrictions\"><Record><PropertyValue Property=\"NonFilterableProperties\">" +
    @"<Collection><PropertyPath>Note</PropertyPath></Collection></PropertyValue></Record></Annotation>" +
    @"<Annotation Term=\"Capabilities.SortRestrictions\"><Record><PropertyValue Property=\"NonSortableProperties\">" +
    @"<Collection><PropertyPath>Amount</PropertyPath></Collection></PropertyValue></Record></Annotation>" +
    @"<Annotation Term=\"Capabilities.CountRestrictions\"><Record><PropertyValue Property=\"Countable\" Bool=\"false\"/></Record></Annotation>" +
    @"<Annotation Term=\"Capabilities.TopSupported\" Bool=\"false\"/>" +
    @"<Annotation Term=\"Capabilities.SkipSupported\" Bool=\"false\"/>" +
    @"<Annotation Term=\"Capabilities.SelectSupport\"><Record><PropertyValue Property=\"ComputeSupported\" Bool=\"false\"/></Record></Annotation>" +
    @"</EntitySet>" +
    @"</EntityContainer>" +
    @"</Schema></edmx:DataServices></edmx:Edmx>";
};

// Contacts and their addresses (a contact ships to one of its own: a
// cycle), and customers, whose set the service does not update: new
// objects that refer to each other (ODataKit's OISCyclesModel, its cards
// left out).
var OISCyclesModel = function()
{
    var contact = OISShopEntity(@"Contact"),
        address = OISShopEntity(@"Address"),
        customer = OISShopEntity(@"Customer");

    var relationship = function(/* CPString */ name, /* CPEntityDescription */ destination, /* int */ maxCount)
    {
        var r = [[CPRelationshipDescription alloc] init];

        [r setName:name];
        [r setDestinationEntity:destination];
        [r setMinCount:0];
        [r setMaxCount:maxCount];
        [r setOptional:YES];

        return r;
    };

    var addresses = relationship(@"addresses", address, 0),
        contactOf = relationship(@"contact", contact, 1),
        shipping = relationship(@"shippingAddress", address, 1);

    [addresses setInverseRelationship:contactOf];
    [contactOf setInverseRelationship:addresses];
    [contact setProperties:[OISShopAttribute(@"id", CPInteger32AttributeType), addresses, shipping]];
    [address setProperties:[OISShopAttribute(@"id", CPInteger32AttributeType), contactOf]];
    [address setUserInfo:@{ @"OData.entitySet": @"Addresses" }];
    [customer setProperties:[OISShopAttribute(@"id", CPInteger32AttributeType), OISShopAttribute(@"name", CPStringAttributeType)]];

    var model = [[CPManagedObjectModel alloc] init];

    [model setEntities:[contact, address, customer]];

    return model;
};

var OISCyclesCSDL = function()
{
    return @"<?xml version=\"1.0\"?>" +
    @"<edmx:Edmx xmlns:edmx=\"http://docs.oasis-open.org/odata/ns/edmx\" Version=\"4.01\">" +
    @"<edmx:DataServices><Schema xmlns=\"http://docs.oasis-open.org/odata/ns/edm\" Namespace=\"Shop\" Alias=\"Self\">" +
    @"<EntityType Name=\"Contact\"><Key><PropertyRef Name=\"ID\"/></Key><Property Name=\"ID\" Type=\"Edm.Int32\" Nullable=\"false\"/>" +
    @"<NavigationProperty Name=\"Addresses\" Type=\"Collection(Self.Address)\" Partner=\"Contact\"/>" +
    @"<NavigationProperty Name=\"ShippingAddress\" Type=\"Self.Address\"/></EntityType>" +
    @"<EntityType Name=\"Address\"><Key><PropertyRef Name=\"ID\"/></Key><Property Name=\"ID\" Type=\"Edm.Int32\" Nullable=\"false\"/>" +
    @"<NavigationProperty Name=\"Contact\" Type=\"Self.Contact\" Partner=\"Addresses\"/></EntityType>" +
    @"<EntityType Name=\"Customer\"><Key><PropertyRef Name=\"ID\"/></Key><Property Name=\"ID\" Type=\"Edm.Int32\" Nullable=\"false\"/>" +
    @"<Property Name=\"Name\" Type=\"Edm.String\"/></EntityType>" +
    @"<EntityContainer Name=\"Container\">" +
    @"<EntitySet Name=\"Contacts\" EntityType=\"Self.Contact\"><NavigationPropertyBinding Path=\"Addresses\" Target=\"Addresses\"/>" +
    @"<NavigationPropertyBinding Path=\"ShippingAddress\" Target=\"Addresses\"/></EntitySet>" +
    @"<EntitySet Name=\"Addresses\" EntityType=\"Self.Address\"><NavigationPropertyBinding Path=\"Contact\" Target=\"Contacts\"/></EntitySet>" +
    @"<EntitySet Name=\"Customers\" EntityType=\"Self.Customer\">" +
    @"<Annotation Term=\"Capabilities.UpdateRestrictions\"><Record><PropertyValue Property=\"Updatable\" Bool=\"false\"/></Record></Annotation>" +
    @"</EntitySet></EntityContainer></Schema></edmx:DataServices></edmx:Edmx>";
};

// Orders, their quotes, and a quote's price currency: an entity whose
// only attribute is its key (issue #13).
var OISQuotesModel = function()
{
    var order = OISShopEntity(@"Order"),
        quote = OISShopEntity(@"Quote"),
        currency = OISShopEntity(@"Currency");

    var relationship = function(/* CPString */ name, /* CPEntityDescription */ destination, /* int */ maxCount)
    {
        var r = [[CPRelationshipDescription alloc] init];

        [r setName:name];
        [r setDestinationEntity:destination];
        [r setMinCount:0];
        [r setMaxCount:maxCount];
        [r setOptional:YES];

        return r;
    };

    var quotes = relationship(@"quotes", quote, 0),
        orderOf = relationship(@"order", order, 1),
        priceCurrency = relationship(@"priceCurrency", currency, 1);

    [quotes setInverseRelationship:orderOf];
    [orderOf setInverseRelationship:quotes];
    [order setProperties:[OISShopAttribute(@"id", CPInteger32AttributeType), quotes]];
    [quote setProperties:[OISShopAttribute(@"id", CPInteger32AttributeType), OISShopAttribute(@"amount", CPDoubleAttributeType), orderOf, priceCurrency]];
    [currency setProperties:[OISShopAttribute(@"code", CPStringAttributeType)]];
    [currency setUserInfo:@{ @"OData.entitySet": @"Currencies" }];

    var model = [[CPManagedObjectModel alloc] init];

    [model setEntities:[order, quote, currency]];

    return model;
};

var OISQuotesCSDL = function()
{
    return @"<?xml version=\"1.0\"?>" +
    @"<edmx:Edmx xmlns:edmx=\"http://docs.oasis-open.org/odata/ns/edmx\" Version=\"4.01\">" +
    @"<edmx:DataServices><Schema xmlns=\"http://docs.oasis-open.org/odata/ns/edm\" Namespace=\"Shop\" Alias=\"Self\">" +
    @"<EntityType Name=\"Order\"><Key><PropertyRef Name=\"ID\"/></Key><Property Name=\"ID\" Type=\"Edm.Int32\" Nullable=\"false\"/>" +
    @"<NavigationProperty Name=\"Quotes\" Type=\"Collection(Self.Quote)\" Partner=\"Order\"/></EntityType>" +
    @"<EntityType Name=\"Quote\"><Key><PropertyRef Name=\"ID\"/></Key><Property Name=\"ID\" Type=\"Edm.Int32\" Nullable=\"false\"/>" +
    @"<Property Name=\"Amount\" Type=\"Edm.Double\"/>" +
    @"<NavigationProperty Name=\"Order\" Type=\"Self.Order\" Partner=\"Quotes\"/>" +
    @"<NavigationProperty Name=\"PriceCurrency\" Type=\"Self.Currency\"/></EntityType>" +
    @"<EntityType Name=\"Currency\"><Key><PropertyRef Name=\"Code\"/></Key><Property Name=\"Code\" Type=\"Edm.String\" Nullable=\"false\"/></EntityType>" +
    @"<EntityContainer Name=\"Container\">" +
    @"<EntitySet Name=\"Orders\" EntityType=\"Self.Order\"><NavigationPropertyBinding Path=\"Quotes\" Target=\"Quotes\"/></EntitySet>" +
    @"<EntitySet Name=\"Quotes\" EntityType=\"Self.Quote\"><NavigationPropertyBinding Path=\"Order\" Target=\"Orders\"/>" +
    @"<NavigationPropertyBinding Path=\"PriceCurrency\" Target=\"Currencies\"/></EntitySet>" +
    @"<EntitySet Name=\"Currencies\" EntityType=\"Self.Currency\"/>" +
    @"</EntityContainer></Schema></edmx:DataServices></edmx:Edmx>";
};

var OISShopApplyAll = @"<Annotation Term=\"Aggregation.ApplySupported\"><Record/></Annotation>",
    OISShopApplySome = @"<Annotation Term=\"Aggregation.ApplySupported\"><Record><PropertyValue Property=\"Transformations\">" +
                       @"<Collection><String>filter</String><String>groupby</String><String>aggregate</String></Collection></PropertyValue></Record></Annotation>";

var OISShopContext = @"https://shop.test/odata/$metadata#";

@implementation ODataStoreFeaturesTest : OJTestCase
{
    OISScriptedTransport   _transport;
    ODataIncrementalStore  _store;
    CPManagedObjectContext _context;
    CPError                _lastError;
    CPArray                _heard;
    ODataStreamTransfer    _finished;
}

- (void)open
{
    [self openVersion:@"4.01" apply:OISShopApplyAll];
}

- (void)openVersion:(CPString)version apply:(CPString)apply
{
    [self openVersion:version apply:apply categories:nil];
}

- (void)openVersion:(CPString)version apply:(CPString)apply categories:(CPString)categories
{
    [self openModel:OISShopModel() CSDL:OISShopCSDL(version, apply, categories)];
}

- (void)openModel:(CPManagedObjectModel)model CSDL:(CPString)csdl
{
    [ODataIncrementalStore registerStore];

    _transport = [[OISScriptedTransport alloc] initWithServiceRoot:OISShopRoot()];
    [_transport on:@"metadata" request:{ "method": "GET", "path": "$metadata" }
          response:{ "status": 200, "headers": { "Content-Type": "application/xml" }, "bodyXML": csdl }];

    var psc = [[CPPersistentStoreCoordinator alloc] initWithManagedObjectModel:model],
        description = [CPPersistentStoreDescription persistentStoreDescriptionWithURL:OISShopRoot()],
        added = NO,
        error = nil;

    [description setType:[ODataIncrementalStore storeType]];
    [description setOption:_transport forKey:ODataIncrementalStoreTransportOption];
    [description setOption:YES forKey:CPPersistentHistoryTrackingKey];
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
    [self assert:[] equals:[_store metadataProblems] message:@"the model is the service's"];
    _context = [[CPManagedObjectContext alloc] initWithConcurrencyType:CPMainQueueConcurrencyType];
    [_context setPersistentStoreCoordinator:psc];
    _lastError = nil;
    _heard = [];
}

- (void)tearDown
{
    [[CPNotificationCenter defaultCenter] removeObserver:self];

    if (_transport)
        [self assert:[] equals:[_transport refusals] message:@"requests a service would refuse"];
}

/* --- asking, as ODataSnapshotStoreTest.j asks -------------------------- */

- (void)get:(CPString)name path:(CPString)path query:(JSObject)query body:(JSObject)body
{
    [_transport on:name request:{ "method": "GET", "path": path, "query": query } response:{ "status": 200, "body": body }];
}

- (void)assertHit:(CPString)name
{
    [self assertTrue:[[_transport hits] containsObject:name] message:name + @" not among " + [[_transport hits] description]];
}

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

- (CPArray)found:(CPFetchRequest)fetch
{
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

- (CPArray)methodsSince:(int)before
{
    var requests = [_transport requests].slice(before),
        methods = [];

    for (var i = 0; i < requests.length; i++)
        methods.push([requests[i] HTTPMethod] + @" " + [[requests[i] URL] absoluteString]);

    return methods;
}

- (void)messagesReceived:(CPNotification)note
{
    _heard.push(note);
}

/* --- Core.Messages ---------------------------------------------------- */

- (void)testTheStoreHearsTheMessages
{
    [self open];
    [[CPNotificationCenter defaultCenter] addObserver:self selector:@selector(messagesReceived:)
                                                 name:ODataIncrementalStoreDidReceiveMessagesNotification object:_store];

    [self get:@"categories" path:@"Categories" query:{ "$select": "ID,Name" } body:{
        "@odata.context": OISShopContext + "Categories",
        "@Core.Messages": [{ "code": "Listed", "message": "Two categories", "severity": "info" }],
        "value": [{ "ID": 1, "Name": "Beverages" }, { "ID": 2, "Name": "Condiments" }] }];

    [self assert:2 equals:[[self found:[CPFetchRequest fetchRequestWithEntityName:@"Category"]] count]];
    [self assert:1 equals:_heard.length];

    var listed = [[[_heard[0] userInfo] objectForKey:ODataMessagesKey] firstObject];

    [self assert:@"Listed" equals:[listed code]];
    [self assertNull:[[_heard[0] userInfo] objectForKey:ODataMessagesObjectIDKey] message:@"of the collection"];
    [self assertTrue:[[[[_heard[0] userInfo] objectForKey:ODataMessagesURLKey] path] hasSuffix:@"/Categories"]];

    [_transport on:@"category-create" request:{ "method": "POST", "path": "Categories", "body": { "Name": "Teas" } }
          response:{ "status": 201, "headers": { "Location": "https://shop.test/odata/Categories(3)" }, "body": {
              "@odata.context": OISShopContext + "Categories/$entity", "ID": 3, "Name": "Teas",
              "@Org.OData.Core.V1.Messages": [{ "code": "Renamed", "message": "Capitalised", "severity": "warning", "target": "Name" }] } }];

    var teas = [CPEntityDescription insertNewObjectForEntityForName:@"Category" inManagedObjectContext:_context];

    [teas setValue:@"Teas" forKey:@"name"];
    _heard = [];
    [self save];
    [self assertHit:@"category-create"];
    [self assert:1 equals:_heard.length];

    var renamed = [[[_heard[0] userInfo] objectForKey:ODataMessagesKey] firstObject];

    [self assert:@"Renamed" equals:[renamed code]];
    [self assert:@"warning" equals:[renamed severity]];
    [self assert:@"Name" equals:[renamed target]];
    [self assert:[teas objectID] equals:[[_heard[0] userInfo] objectForKey:ODataMessagesObjectIDKey] message:@"about the category it made"];
}

/* --- Validation, before anything is sent ------------------------------ */

- (void)testValidationTermsAreCheckedBeforeSending
{
    [self open];

    var tea = [CPEntityDescription insertNewObjectForEntityForName:@"Product" inManagedObjectContext:_context];

    [tea setValue:@"Tea" forKey:@"name"];
    [tea setValue:7 forKey:@"stock"];

    var before = [[_transport requests] count],
        error = [self trySave];

    [self assertNotNull:error message:@"Stock is a multiple of 5"];
    [self assertTrue:[[error localizedDescription] rangeOfString:@"multiple of 5"].location !== CPNotFound message:[error localizedDescription]];
    [self assert:[] equals:[self methodsSince:before] message:@"not asked"];

    [tea setValue:10 forKey:@"stock"];
    [tea setValue:1.5 forKey:@"price"];
    [_transport on:@"product-create" request:{ "method": "POST", "path": "Products", "body": { "Name": "Tea", "Stock": 10, "Price": 1.5 } }
          response:{ "status": 201, "body": { "@odata.context": OISShopContext + "Products/$entity", "ID": 9, "Name": "Tea", "Stock": 10, "Price": 1.5 } }];
    // Core Data reads the new product's category, which the row left out.
    [_transport on:@"product-9-category" request:{ "method": "GET", "path": "Products(9)/Category", "query": { "$select": "ID,Name" } }
          response:{ "status": 204 }];
    [self save];
    [self assertHit:@"product-create"];
    [self assert:@"POST https://shop.test/odata/Products" equals:[self methodsSince:before][0]];
}

/* --- Capabilities ----------------------------------------------------- */

- (JSObject)ledger
{
    return { "@odata.context": OISShopContext + "Ledger", "value": [
        { "ID": 1, "Amount": 30, "Note": "rent" }, { "ID": 2, "Amount": 10, "Note": "tea" },
        { "ID": 3, "Amount": 40, "Note": "paper" }, { "ID": 4, "Amount": 20, "Note": "ink" }] };
}

// A set the service says it does not sort by Amount, page ($top, $skip),
// count, filter by Note, insert into or delete from, and whose Note it
// does not update: the store does not ask, and does itself what it can.
- (void)testTheStoreHeedsTheCapabilities
{
    [self open];
    // No $orderby, $top, $skip: the only request there is an answer to.
    [self get:@"ledger" path:@"Ledger" query:{ "$select": "Amount,ID,Note" } body:[self ledger]];

    var fetch = [CPFetchRequest fetchRequestWithEntityName:@"Entry"];

    [fetch setSortDescriptors:[[CPSortDescriptor sortDescriptorWithKey:@"amount" ascending:NO]]];
    [fetch setFetchOffset:1];
    [fetch setFetchLimit:2];
    [self assert:[30, 20] equals:[[self found:fetch] valueForKey:@"amount"] message:@"sorted, skipped and limited here"];
    [self assert:1 equals:[_transport hitsOf:@"ledger"]];

    // Counted here: no Ledger/$count.
    [_transport on:@"ledger-over-15" request:{ "method": "GET", "path": "Ledger", "query": { "$filter": "Amount gt 15", "$select": "Amount,ID,Note" } }
          response:{ "status": 200, "body": { "@odata.context": OISShopContext + "Ledger", "value": [
              { "ID": 1, "Amount": 30, "Note": "rent" }, { "ID": 3, "Amount": 40, "Note": "paper" }, { "ID": 4, "Amount": 20, "Note": "ink" }] } }];

    var count = [CPFetchRequest fetchRequestWithEntityName:@"Entry"];

    [count setPredicate:[CPPredicate predicateWithFormat:@"amount > 15"]];
    [count setResultType:CPCountResultType];
    [self assert:[3] equals:[self found:count] message:@"counted here"];

    // A filter it does not take is not sent, and not evaluated here.
    var before = [[_transport requests] count],
        byNote = [CPFetchRequest fetchRequestWithEntityName:@"Entry"];

    [byNote setPredicate:[CPPredicate predicateWithFormat:@"note == 'tea'"]];
    [self assertNull:[self fetch:byNote]];
    [self assert:ODataIncrementalStoreErrorNotAllowedByService equals:[_lastError code] message:[_lastError description]];
    [self assert:[] equals:[self methodsSince:before] message:@"not asked"];

    // Not deleted.
    var all = [self found:[CPFetchRequest fetchRequestWithEntityName:@"Entry"]],
        tea = nil;

    for (var i = 0; i < all.length; i++)
        if ([all[i] valueForKey:@"note"] === @"tea")
            tea = all[i];

    [self assertNotNull:tea];
    before = [[_transport requests] count];
    [_context deleteObject:tea];

    var error = [self trySave];

    [self assert:ODataIncrementalStoreErrorNotAllowedByService equals:[error code] message:[error description]];
    [self assert:[] equals:[self methodsSince:before] message:@"not asked"];
    [_context rollback];

    // Not inserted.
    var entry = [CPEntityDescription insertNewObjectForEntityForName:@"Entry" inManagedObjectContext:_context];

    [entry setValue:5 forKey:@"amount"];
    error = [self trySave];
    [self assert:ODataIncrementalStoreErrorNotAllowedByService equals:[error code] message:[error description]];
    [self assert:[] equals:[self methodsSince:before] message:@"not asked"];
    [_context rollback];

    // Updated, without what it does not update: Note is not in the PATCH.
    [_transport on:@"entry-patch" request:{ "method": "PATCH", "path": "Ledger(2)", "body": { "Amount": 12 } } response:{ "status": 204 }];
    [tea setValue:12 forKey:@"amount"];
    [tea setValue:@"green tea" forKey:@"note"];
    [self save];
    [self assertHit:@"entry-patch"];
}

// A category the service does not update still takes new products: the
// product's POST binds it, and the category, changed only as the inverse,
// has nothing to send. Renamed, it is refused.
- (void)testAnObjectChangedOnlyAsAnInverseIsNotUpdated
{
    [self openVersion:@"4.01" apply:OISShopApplyAll categories:
        @"<Annotation Term=\"Capabilities.UpdateRestrictions\"><Record><PropertyValue Property=\"Updatable\" Bool=\"false\"/></Record></Annotation>"];
    [self get:@"categories" path:@"Categories" query:{ "$select": "ID,Name" } body:{
        "@odata.context": OISShopContext + "Categories", "value": [{ "ID": 1, "Name": "Beverages" }] }];

    var beverages = [[self found:[CPFetchRequest fetchRequestWithEntityName:@"Category"]] firstObject],
        tea = [CPEntityDescription insertNewObjectForEntityForName:@"Product" inManagedObjectContext:_context];

    [tea setValue:@"Tea" forKey:@"name"];
    [tea setValue:beverages forKey:@"category"];
    [self assertTrue:[[_context updatedObjects] containsObject:beverages] message:@"changed as the inverse"];
    [_transport on:@"tea-post" request:{ "method": "POST", "path": "Products", "body": { "Name": "Tea", "Category@odata.bind": "Categories(1)" } }
          response:{ "status": 201, "body": { "@odata.context": OISShopContext + "Products/$entity", "ID": 9, "Name": "Tea" } }];
    // Core Data reads the new product's category, which the row left out.
    [self get:@"tea-category" path:@"Products(9)/Category" query:{ "$select": "ID,Name" }
         body:{ "@odata.context": OISShopContext + "Categories/$entity", "ID": 1, "Name": "Beverages" }];

    var before = [[_transport requests] count];

    [self save];
    [self assertHit:@"tea-post"];

    var sent = [self methodsSince:before];

    [self assert:@"POST https://shop.test/odata/Products" equals:sent[0]];
    [self assertTrue:sent.join(" ").indexOf(@"Categories(1)") === -1 message:@"the category is not written: " + sent.join(" | ")];

    [beverages setValue:@"Drinks" forKey:@"name"];
    before = [[_transport requests] count];

    var error = [self trySave];

    [self assert:ODataIncrementalStoreErrorNotAllowedByService equals:[error code] message:[error description]];

    // What Core Data reads may be asked; nothing is written.
    var asked = [self methodsSince:before];

    for (var i = 0; i < asked.length; i++)
        [self assertTrue:[asked[i] hasPrefix:@"GET "] message:@"not written: " + asked[i]];

    [_context rollback];
}

// An entity whose only attribute is its key (a currency known by its
// code), expanded under a prefetched to-many, comes with its value: its
// key-only row is its whole row, and is cached. Not asked for again, one
// request each (issue #13), whether prefetched itself or only named by
// its quote's row.
- (void)testAnEntityWhoseOnlyAttributeIsItsKeyIsCachedFromItsExpansion
{
    var paths = [[@"quotes"], [@"quotes", @"quotes.priceCurrency"]];

    for (var p = 0; p < paths.length; p++)
    {
        [self openModel:OISQuotesModel() CSDL:OISQuotesCSDL()];

        var row = { "@odata.context": OISShopContext + "Orders", "value": [{ "ID": 1,
                    "Quotes": [{ "ID": 7, "Amount": 100, "Order": { "ID": 1 }, "PriceCurrency": { "Code": "KZT" } }] }] },
            expand = paths[p].length > 1 ? "Quotes($select=Amount,ID;$expand=PriceCurrency($select=Code),Order($select=ID))"
                                         : "Quotes($select=Amount,ID;$expand=Order($select=ID),PriceCurrency($select=Code))";

        [self get:@"orders" path:@"Orders" query:{ "$select": "ID", "$expand": expand } body:row];

        var fetch = [CPFetchRequest fetchRequestWithEntityName:@"Order"];

        [fetch setRelationshipKeyPathsForPrefetching:paths[p]];

        var orders = [self found:fetch],
            before = [[_transport requests] count],
            quote = [[[orders firstObject] valueForKey:@"quotes"] anyObject],
            currency = [quote valueForKey:@"priceCurrency"];

        [self assert:@"KZT" equals:[currency valueForKey:@"code"] message:paths[p] + @": the code, at once"];
        [_transport deliver];
        [self assert:[] equals:[self methodsSince:before] message:paths[p] + @": not asked again"];
    }
}

// A save refused once its new objects' links were set aside to follow
// their POSTs (one change set): the links set aside go with it. Saved
// again without the cycle, nothing is sent for a link no longer there.
- (void)testARefusedSaveLeavesNoLinksToFollow
{
    [self openModel:OISCyclesModel() CSDL:OISCyclesCSDL()];

    var buyer = [CPEntityDescription insertNewObjectForEntityForName:@"Customer" inManagedObjectContext:_context];

    [buyer setValue:9 forKey:@"id"];
    [buyer setValue:@"Ann" forKey:@"name"];
    [_transport on:@"ann-post" request:{ "method": "POST", "path": "Customers", "body": { "ID": 9, "Name": "Ann" } }
          response:{ "status": 201, "body": { "@odata.context": OISShopContext + "Customers/$entity", "ID": 9, "Name": "Ann" } }];
    [self save];

    // A contact shipping to its own new address (a link that follows the
    // POSTs), saved with a rename the service does not take: refused.
    var person = [CPEntityDescription insertNewObjectForEntityForName:@"Contact" inManagedObjectContext:_context],
        home = [CPEntityDescription insertNewObjectForEntityForName:@"Address" inManagedObjectContext:_context];

    [person setValue:1 forKey:@"id"];
    [home setValue:1 forKey:@"id"];
    [home setValue:person forKey:@"contact"];
    [person setValue:home forKey:@"shippingAddress"];
    [buyer setValue:@"Anne" forKey:@"name"];

    var before = [[_transport requests] count],
        error = [self trySave];

    [self assert:ODataIncrementalStoreErrorNotAllowedByService equals:[error code] message:[error description]];

    // What Core Data reads may be asked; nothing is written.
    var asked = [self methodsSince:before];

    for (var i = 0; i < asked.length; i++)
        [self assertTrue:[asked[i] hasPrefix:@"GET "] message:@"not written: " + asked[i]];

    // Again, the rename dropped and no cycle: the two POSTs only.
    [_context refreshObject:buyer mergeChanges:NO];
    [person setValue:nil forKey:@"shippingAddress"];
    [_transport on:@"contact-post" request:{ "method": "POST", "path": "Contacts", "body": { "ID": 1 } }
          response:{ "status": 201, "body": { "@odata.context": OISShopContext + "Contacts/$entity", "ID": 1 } }];
    [_transport on:@"address-post" request:{ "method": "POST", "path": "Addresses", "body": { "ID": 1, "Contact@odata.bind": "Contacts(1)" } }
          response:{ "status": 201, "body": { "@odata.context": OISShopContext + "Addresses/$entity", "ID": 1 } }];
    before = [[_transport requests] count];
    [self save];

    var sent = [self methodsSince:before];

    [self assertHit:@"contact-post"];
    [self assertHit:@"address-post"];
    [self assertTrue:sent.join(" ").indexOf(@"$ref") === -1 message:@"no link set aside by the refused save: " + sent.join(" | ")];
}

/* --- grouping and aggregating ----------------------------------------- */

- (CPExpressionDescription)aggregate:(CPString)method of:(CPString)keyPath as:(CPString)name type:(int)type
{
    var description = [[CPExpressionDescription alloc] init];

    [description setName:name];
    [description setExpression:[CPExpression expressionForFunction:method arguments:[[CPExpression expressionForKeyPath:keyPath]]]];
    [description setExpressionResultType:type];

    return description;
}

- (CPFetchRequest)groupedFetch
{
    var fetch = [CPFetchRequest fetchRequestWithEntityName:@"Product"];

    [fetch setResultType:CPDictionaryResultType];
    [fetch setPropertiesToGroupBy:[@"category.name"]];
    [fetch setPropertiesToFetch:[@"category.name", [self aggregate:@"sum:" of:@"price" as:@"total" type:CPDoubleAttributeType],
                                 [self aggregate:@"count:" of:@"id" as:@"n" type:CPInteger64AttributeType],
                                 [self aggregate:@"max:" of:@"price" as:@"top" type:CPDoubleAttributeType]]];
    [fetch setSortDescriptors:[[CPSortDescriptor sortDescriptorWithKey:@"category.name" ascending:YES]]];

    return fetch;
}

- (CPString)lastQuery
{
    var query = [[[[_transport requests] lastObject] URL] query] || @"";

    return decodeURIComponent(query);
}

- (JSObject)products
{
    var beverages = { "ID": 1, "Name": "Beverages" },
        condiments = { "ID": 2, "Name": "Condiments" };

    return [{ "ID": 1, "Name": "Chai", "Price": 18, "Stock": 40, "Category": beverages },
            { "ID": 2, "Name": "Chang", "Price": 19, "Stock": 15, "Category": beverages },
            { "ID": 3, "Name": "Aniseed Syrup", "Price": 10, "Stock": 15, "Category": condiments },
            { "ID": 4, "Name": "Cajun Seasoning", "Price": 22, "Stock": 55, "Category": condiments },
            { "ID": 5, "Name": "Gumbo Mix", "Price": 21.35, "Stock": 0, "Category": condiments }];
}

- (void)apply:(CPString)apply answers:(CPArray)rows
{
    [_transport on:apply request:{ "method": "GET", "path": "Products", "query": { "$apply": apply } }
          response:{ "status": 200, "body": { "@odata.context": OISShopContext + "Products(Category(Name),total,n,top)", "value": rows } }];
}

// Every transformation; groupby, aggregate and filter only; none
// (ODataServiceTests.m's -testClientsGroupAndAggregate). What the service
// is asked is what it has an answer to; what it would not do, it answers
// without (unsorted, unpaged), and is done here.
- (void)testClientsGroupAndAggregate
{
    var modes = [@"all", @"some", @"none"],
        grouping = @"groupby((Category/Name),aggregate(Price with sum as total,$count as n,Price with max as top))",
        beverages = { "Category": { "Name": "Beverages" }, "total": 37, "n": 2, "top": 19 },
        condiments = { "Category": { "Name": "Condiments" }, "total": 53.35, "n": 3, "top": 22 };

    for (var m = 0; m < modes.length; m++)
    {
        var mode = modes[m],
            everything = mode === @"all",
            applies = mode !== @"none";

        [self openVersion:@"4.01" apply:everything ? OISShopApplyAll : (applies ? OISShopApplySome : @"")];

        if (everything)
        {
            [self apply:grouping + @"/orderby(Category/Name)" answers:[beverages, condiments]];
            [self apply:@"filter(Price lt 22)/" + grouping + @"/filter(total gt 35)/orderby(Category/Name)" answers:[beverages]];
            [self apply:grouping + @"/filter(n ge 2 and total ne null)/orderby(total desc)/skip(1)/top(1)" answers:[beverages]];
            [self apply:grouping + @"/orderby(total desc)" answers:[condiments, beverages]];
        }
        else if (applies)
        {
            // In no order: the sort is the store's.
            [self apply:grouping answers:[condiments, beverages]];
            [self apply:@"filter(Price lt 22)/" + grouping + @"/filter(total gt 35)" answers:[beverages]];
            [self apply:grouping + @"/filter(n ge 2 and total ne null)" answers:[beverages, condiments]];
        }
        else
        {
            var products = [self products];

            [self get:@"products" path:@"Products" query:{ "$expand": "Category($select=ID,Name)" }
                 body:{ "@odata.context": OISShopContext + "Products", "value": products }];
            [self get:@"products-under-22" path:@"Products" query:{ "$filter": "Price lt 22", "$expand": "Category($select=ID,Name)" }
                 body:{ "@odata.context": OISShopContext + "Products", "value": [products[0], products[1], products[2], products[4]] }];
            [self get:@"products-alone" path:@"Products" query:{ "$expand": "Category($select=ID)" }
                 body:{ "@odata.context": OISShopContext + "Products", "value": products }];
        }

        if (applies)
            [self apply:@"aggregate(Price with average as mean)" answers:[{ "mean": 18.07 }]];

        var fetch = [self groupedFetch],
            rows = [self found:fetch];

        [self assert:[@"Beverages", @"Condiments"] equals:[rows valueForKey:@"category.name"] message:mode];
        [self assert:[2, 3] equals:[rows valueForKey:@"n"] message:mode];
        [self assertTrue:Math.abs([rows[1] objectForKey:@"total"] - 53.35) < 1e-9 message:mode + @": " + [rows[1] description]];
        [self assert:22 equals:[rows[1] objectForKey:@"top"] message:mode];
        [self assert:applies equals:[self lastQuery].indexOf(@"$apply=") !== -1 message:mode + @": " + [self lastQuery]];

        // Filtered first, then kept or not by the having predicate.
        [fetch setPredicate:[CPPredicate predicateWithFormat:@"price < 22"]];
        [fetch setHavingPredicate:[CPPredicate predicateWithFormat:@"total > 35"]];
        rows = [self found:fetch];
        [self assert:[@"Beverages"] equals:[rows valueForKey:@"category.name"] message:mode];
        [self assert:applies equals:[self lastQuery].indexOf(@"/filter(total gt 35)") !== -1 message:mode + @": " + [self lastQuery]];

        // After the grouping, as far as the service lists the
        // transformations: the having predicate, the sort, the offset and
        // the limit.
        [fetch setPredicate:nil];
        [fetch setHavingPredicate:[CPPredicate predicateWithFormat:@"n >= 2 AND total != nil"]];
        [fetch setSortDescriptors:[[CPSortDescriptor sortDescriptorWithKey:@"total" ascending:NO]]];
        [fetch setFetchOffset:1];
        [fetch setFetchLimit:1];
        rows = [self found:fetch];
        [self assert:[@"Beverages"] equals:[rows valueForKey:@"category.name"] message:mode];
        [self assert:applies equals:[self lastQuery].indexOf(@"/filter(n ge 2 and total ne null)") !== -1 message:mode + @": " + [self lastQuery]];
        [self assert:everything equals:[self lastQuery].indexOf(@"/orderby(total desc)/skip(1)/top(1)") !== -1 message:mode + @": " + [self lastQuery]];

        // A having predicate the rows' filter cannot say: here, and then
        // the offset and the limit here too, after it.
        [fetch setHavingPredicate:[CPPredicate predicateWithFormat:@"category.name BEGINSWITH 'C' OR n == 2"]];
        rows = [self found:fetch];
        [self assert:[@"Beverages"] equals:[rows valueForKey:@"category.name"] message:mode];
        [self assert:-1 equals:[self lastQuery].indexOf(@"top(") message:mode + @": " + [self lastQuery]];
        [self assert:everything equals:[self lastQuery].indexOf(@"/orderby(total desc)") !== -1 message:mode + @": " + [self lastQuery]];

        // No grouping: one row for them all.
        var all = [CPFetchRequest fetchRequestWithEntityName:@"Product"];

        [all setResultType:CPDictionaryResultType];
        [all setPropertiesToFetch:[[self aggregate:@"average:" of:@"price" as:@"mean" type:CPDoubleAttributeType]]];
        rows = [self found:all];
        [self assert:1 equals:[rows count] message:mode];
        [self assertTrue:Math.abs([rows[0] objectForKey:@"mean"] - 18.07) < 1e-9 message:mode + @": " + [rows[0] description]];

        var before = [[_transport requests] count];

        [all setPropertiesToFetch:[@"name", [self aggregate:@"sum:" of:@"price" as:@"total" type:CPDoubleAttributeType]]];
        [self assertNull:[self fetch:all] message:@"what is fetched is grouped by"];
        [self assert:[] equals:[self methodsSince:before] message:@"not asked"];
    }
}

// The URL a fetch would be sent to, without sending it.
- (void)testURLForFetchRequest
{
    [self open];

    var error = nil,
        url = [_store URLForFetchRequest:[self groupedFetch] error:@ref(error)];

    [self assertNotNull:url message:[error description]];
    [self assert:@"$apply=groupby((Category/Name),aggregate(Price with sum as total,$count as n,Price with max as top))/orderby(Category/Name)"
          equals:decodeURIComponent([url query])];

    var entries = [CPFetchRequest fetchRequestWithEntityName:@"Entry"];

    [entries setPredicate:[CPPredicate predicateWithFormat:@"amount > 15"]];
    [entries setFetchLimit:2];
    url = [_store URLForFetchRequest:entries error:@ref(error)];
    [self assertNotNull:url message:[error description]];
    [self assert:@"https://shop.test/odata/Ledger?$filter=Amount gt 15&$select=Amount,ID,Note" equals:decodeURIComponent([url absoluteString])
         message:@"as the service's Capabilities let it be sent: no $top"];

    [entries setPredicate:[CPPredicate predicateWithFormat:@"note == 'tea'"]];
    [self assertNull:[_store URLForFetchRequest:entries error:@ref(error)]];
    [self assert:ODataIncrementalStoreErrorNotAllowedByService equals:[error code]];
    [self assert:1 equals:[[_transport requests] count] message:@"$metadata, and nothing since"];
}

/* --- $compute --------------------------------------------------------- */

// A value computed of each row: by the service where it speaks 4.01
// ($compute), here where it does not (ODataServiceTests.m's
// -testIncrementalStoreComputes).
- (void)testIncrementalStoreComputes
{
    var versions = [@"4.01", @"4.0"];

    for (var v = 0; v < versions.length; v++)
    {
        var version = versions[v];

        [self openVersion:version apply:@""];

        if (version === @"4.01")
            [self get:@"computed" path:@"Products"
                query:{ "$filter": "ID le 2", "$orderby": "ID", "$compute": "Price mul 2 as twice", "$select": "Name,twice", "$expand": "Category($select=Name)" }
                 body:{ "@odata.context": OISShopContext + "Products(Name,twice,Category(Name))", "value": [
                     { "Name": "Chai", "twice": 36, "Category": { "Name": "Beverages" } },
                     { "Name": "Chang", "twice": 38, "Category": { "Name": "Beverages" } }] }];
        else
        {
            // The rows, whole; and the category they name, when its name is asked.
            [self get:@"rows" path:@"Products" query:{ "$filter": "ID le 2", "$orderby": "ID", "$expand": "Category($select=ID)" }
                 body:{ "@odata.context": OISShopContext + "Products", "value": [
                     { "ID": 1, "Name": "Chai", "Price": 18, "Stock": 40, "Category": { "ID": 1 } },
                     { "ID": 2, "Name": "Chang", "Price": 19, "Stock": 15, "Category": { "ID": 1 } }] }];
            [self get:@"category-1" path:@"Categories(1)" query:{ "$select": "ID,Name" }
                 body:{ "@odata.context": OISShopContext + "Categories/$entity", "ID": 1, "Name": "Beverages" }];
        }

        var twice = [[CPExpressionDescription alloc] init];

        [twice setName:@"twice"];
        [twice setExpression:[CPExpression expressionWithFormat:@"price * 2"]];
        [twice setExpressionResultType:CPDoubleAttributeType];

        var fetch = [CPFetchRequest fetchRequestWithEntityName:@"Product"];

        [fetch setResultType:CPDictionaryResultType];
        [fetch setPropertiesToFetch:[@"name", @"category.name", twice]];
        [fetch setPredicate:[CPPredicate predicateWithFormat:@"id <= 2"]];
        [fetch setSortDescriptors:[[CPSortDescriptor sortDescriptorWithKey:@"id" ascending:YES]]];

        var rows = [self found:fetch];

        [self assert:2 equals:[rows count] message:version];
        [self assert:[@"Chai", @"Chang"] equals:[rows valueForKey:@"name"] message:version];
        [self assert:@"Beverages" equals:[rows[0] objectForKey:@"category.name"] message:version + @": " + [rows description]];
        [self assert:36 equals:[rows[0] objectForKey:@"twice"] message:version];
        [self assert:38 equals:[rows[1] objectForKey:@"twice"] message:version];
        [self assertHit:(version === @"4.01") ? @"computed" : @"rows"];

        if (version !== @"4.01")
            [self assertHit:@"category-1"];
    }
}

/* --- an open type's dynamic properties -------------------------------- */

- (CPArray)writesSince:(int)before
{
    var requests = [_transport requests].slice(before),
        writes = [];

    for (var i = 0; i < requests.length; i++)
        if ([requests[i] HTTPMethod] !== @"GET")
            writes.push([requests[i] HTTPMethod] + @" " + [[requests[i] URL] absoluteString] + @" " + ([requests[i] HTTPBody] || @""));

    return writes;
}

// (ODataServiceTests.m's -testTheClientsPropertyBag.)
- (void)testTheClientsPropertyBag
{
    [self open];
    [self get:@"products" path:@"Products" query:{ "$orderby": "Name,ID", "$expand": "Category($select=ID)" }
         body:{ "@odata.context": OISShopContext + "Products", "value": [
             { "ID": 1, "Name": "Chai", "Price": 18, "Stock": 40, "Category": { "ID": 1 }, "Size": 2, "Note": "kept", "Listed": true,
               "Reviewed@odata.type": "#DateTimeOffset", "Reviewed": "2025-03-01T12:00:00Z", "Prices": { "Chang": 19 } },
             { "ID": 2, "Name": "Chang", "Price": 19, "Stock": 15, "Category": { "ID": 1 }, "Size": 3 }] }];

    var fetch = [CPFetchRequest fetchRequestWithEntityName:@"Product"];

    [fetch setSortDescriptors:[[CPSortDescriptor sortDescriptorWithKey:@"name" ascending:YES]]];

    var rows = [self found:fetch];

    [self assert:2 equals:[rows count]];
    [self assert:-1 equals:[self lastQuery].indexOf(@"select=Name") message:@"no $select can name them: " + [self lastQuery]];

    var chai = rows[0],
        dynamic = [chai valueForKey:@"extras"];

    [self assert:2 equals:[dynamic objectForKey:@"Size"]];
    [self assert:ODataDateFromString(@"2025-03-01T12:00:00Z") equals:[dynamic objectForKey:@"Reviewed"] message:@"a date, as its annotation says"];
    [self assert:19 equals:[[dynamic objectForKey:@"Prices"] objectForKey:@"Chang"]];
    [self assert:@"kept" equals:[dynamic objectForKey:@"Note"]];
    [self assert:YES equals:[dynamic objectForKey:@"Listed"]];
    [self assertNull:[dynamic objectForKey:@"Name"] message:@"a declared property is no dynamic one"];
    [self assertNull:[dynamic objectForKey:@"Category"] message:@"nor a navigation property"];
    [self assert:@"Chai" equals:[chai valueForKey:@"name"]];

    // Filtered by one: the service is asked.
    [self get:@"big" path:@"Products" query:{ "$filter": "Size ge 3", "$expand": "Category($select=ID)" }
         body:{ "@odata.context": OISShopContext + "Products", "value": [
             { "ID": 2, "Name": "Chang", "Price": 19, "Stock": 15, "Category": { "ID": 1 }, "Size": 3 }] }];

    var big = [CPFetchRequest fetchRequestWithEntityName:@"Product"];

    [big setPredicate:[CPPredicate predicateWithFormat:@"%K >= 3", @"extras.Size"]];
    [self assert:[@"Chang"] equals:[[self found:big] valueForKey:@"name"]];
    [self assertHit:@"big"];

    // One asked for in a dictionary result: $select names it.
    [self get:@"sizes" path:@"Products" query:{ "$orderby": "Name,ID", "$select": "Name,Size" }
         body:{ "@odata.context": OISShopContext + "Products(Name,Size)", "value": [{ "Name": "Chai", "Size": 2 }, { "Name": "Chang", "Size": 3 }] }];

    var sizes = [CPFetchRequest fetchRequestWithEntityName:@"Product"],
        size = [[CPExpressionDescription alloc] init];

    [size setName:@"size"];
    [size setExpression:[CPExpression expressionForKeyPath:@"extras.Size"]];
    [size setExpressionResultType:CPUndefinedAttributeType];
    [sizes setResultType:CPDictionaryResultType];
    [sizes setPropertiesToFetch:[@"name", size]];
    [sizes setSortDescriptors:[fetch sortDescriptors]];
    [self assert:[2, 3] equals:[[self found:sizes] valueForKey:@"size"]];
    [self assertHit:@"sizes"];

    // Changed: what changed; one removed, null.
    var changed = [dynamic mutableCopy],
        before = [[_transport requests] count];

    [changed removeObjectForKey:@"Note"];
    [changed setObject:4 forKey:@"Size"];
    [changed setObject:@"blue" forKey:@"Colour"];
    [_transport on:@"bag-patch" request:{ "method": "PATCH", "path": "Products(1)", "body": { "Note": null, "Size": 4, "Size@odata.type": "#Int32", "Colour": "blue" } }
          response:{ "status": 204 }];
    [chai setValue:changed forKey:@"extras"];
    [self save];
    [self assert:1 equals:[_transport hitsOf:@"bag-patch"] message:[[self writesSince:before] description]];

    // Inserted: each one, beside the declared properties.
    [_transport on:@"bag-post" request:{ "method": "POST", "path": "Products", "body": { "Name": "Mate", "Mood": "calm", "Listed": false } }
          response:{ "status": 201, "body": { "@odata.context": OISShopContext + "Products/$entity", "ID": 9, "Name": "Mate", "Mood": "calm", "Listed": false } }];
    [_transport on:@"product-9-category" request:{ "method": "GET", "path": "Products(9)/Category", "query": { "$select": "ID,Name" } }
          response:{ "status": 204 }];

    var mate = [CPEntityDescription insertNewObjectForEntityForName:@"Product" inManagedObjectContext:_context];

    [mate setValue:@"Mate" forKey:@"name"];
    [mate setValue:@{ @"Mood": @"calm", @"Listed": NO } forKey:@"extras"];
    before = [[_transport requests] count];
    [self save];
    [self assert:1 equals:[_transport hitsOf:@"bag-post"] message:[[self writesSince:before] description]];
    [self assert:@"calm" equals:[[mate valueForKey:@"extras"] objectForKey:@"Mood"] message:@"read back from the row the service answered with"];
}

/* --- what the service does not serve ---------------------------------- */

// (ODataServiceTests.m's -testTheClientKeepsWhatIsNotServed.)
- (void)testTheClientKeepsWhatIsNotServed
{
    [self open];

    var row = { "@odata.context": OISShopContext + "Products/$entity", "ID": 1, "Name": "Chai", "Price": 18, "Stock": 40, "Category": { "ID": 1 } };

    [self get:@"chai" path:@"Products" query:{ "$filter": "ID eq 1", "$expand": "Category($select=ID)" }
         body:{ "@odata.context": OISShopContext + "Products", "value": [row] }];

    var fetch = [CPFetchRequest fetchRequestWithEntityName:@"Product"];

    [fetch setPredicate:[CPPredicate predicateWithFormat:@"id == 1"]];

    var chai = [[self found:fetch] firstObject];

    [self assert:@"Chai" equals:[chai valueForKey:@"name"]];
    [self assertNull:[chai valueForKey:@"secret"]];

    // Changed alone: nothing to write.
    var before = [[_transport requests] count];

    [chai setValue:@"10 boxes" forKey:@"secret"];
    [self save];
    [self assert:[] equals:[self writesSince:before]];

    // Changed with the rest: the rest is sent.
    [_transport on:@"chai-patch" request:{ "method": "PATCH", "path": "Products(1)", "body": { "Name": "Chai tea" } } response:{ "status": 204 }];
    [chai setValue:@"20 boxes" forKey:@"secret"];
    [chai setValue:@"Chai tea" forKey:@"name"];
    [self save];
    [self assert:1 equals:[_transport hitsOf:@"chai-patch"] message:[[self writesSince:before] description]];

    // Kept, as saved, when the row is read again.
    [self get:@"chai-again" path:@"Products(1)" query:{ "$expand": "Category($select=ID)" }
         body:{ "@odata.context": OISShopContext + "Products/$entity", "ID": 1, "Name": "Chai tea", "Price": 18, "Stock": 40, "Category": { "ID": 1 } }];
    [_store discardCachedRowsForObjectIDs:nil];
    [_context refreshObject:chai mergeChanges:NO];
    [_store prepareValuesForObjectWithID:[chai objectID] withContext:_context completionHandler:function(error)
    {
        _lastError = error;
    }];
    [_transport deliver];
    [self assertNull:_lastError message:[_lastError description]];
    [self assertHit:@"chai-again"];
    [self assert:@"Chai tea" equals:[chai valueForKey:@"name"]];
    [self assert:@"20 boxes" equals:[chai valueForKey:@"secret"]];

    // The service has none of it to filter by.
    var boxed = [CPFetchRequest fetchRequestWithEntityName:@"Product"];

    [boxed setPredicate:[CPPredicate predicateWithFormat:@"secret == '20 boxes'"]];
    [self assertNull:[self fetch:boxed]];
    [self assertTrue:[[_lastError localizedDescription] rangeOfString:@"OData.served NO"].location !== CPNotFound message:[_lastError localizedDescription]];

    // A new one: posted without it.
    [_transport on:@"tea-post" request:{ "method": "POST", "path": "Products", "body": { "ID": 40, "Name": "Green tea" } }
          response:{ "status": 201, "body": { "@odata.context": OISShopContext + "Products/$entity", "ID": 40, "Name": "Green tea" } }];
    [_transport on:@"product-40-category" request:{ "method": "GET", "path": "Products(40)/Category", "query": { "$select": "ID,Name" } }
          response:{ "status": 204 }];

    var tea = [CPEntityDescription insertNewObjectForEntityForName:@"Product" inManagedObjectContext:_context];

    [tea setValue:40 forKey:@"id"];
    [tea setValue:@"Green tea" forKey:@"name"];
    [tea setValue:@"1 tin" forKey:@"secret"];
    before = [[_transport requests] count];
    [self save];
    [self assert:1 equals:[_transport hitsOf:@"tea-post"] message:[[self writesSince:before] description]];
    [self assert:@"1 tin" equals:[tea valueForKey:@"secret"] message:@"and kept"];
}


/* --- streams and media entities --------------------------------------- */

- (void)transferDidFinish:(ODataStreamTransfer)transfer
{
    _finished = transfer;
}

// A transfer, to its end: the transport's answers, and what the transfer
// puts off to a later turn of the run loop (the tests have none: the
// timers are kept, and run here).
- (ODataStreamTransfer)finish:(Function)start
{
    var timers = [],
        original = setTimeout;

    _finished = nil;
    setTimeout = function(aFunction)
    {
        timers.push(aFunction);
    };

    try
    {
        start();
        [self assertNull:_finished message:@"the action comes later, never before the transfer is started"];

        for (var turn = 0; turn < 10 && _finished == nil; turn++)
        {
            [_transport deliver];

            while (timers.length)
                timers.shift()();
        }
    }
    finally
    {
        setTimeout = original;
    }

    [self assertNotNull:_finished message:@"the transfer did not end"];

    return _finished;
}

- (ODataStreamTransfer)download:(CPString)stream of:(CPManagedObject)object
{
    return [self finish:function()
    {
        [[[ODataStreamTransfer alloc] initWithObject:object stream:stream] downloadWithTarget:self action:@selector(transferDidFinish:)];
    }];
}

// (ODataServiceTests.m's -testStreamsThroughTheStore. A stream is its
// bytes here, where ODataKit's is a file; the snapshot transport's bytes
// are text.)
- (void)testStreamsThroughTheStore
{
    [self open];

    // A new media entity, made by its stream; the rest saved after.
    [_transport on:@"document-post"
           request:{ "method": "POST", "path": "Documents", "rawBody": "PDF pretend", "headers": { "Content-Type": "application/pdf", "Prefer": "return=representation" } }
          response:{ "status": 201, "headers": { "Location": "https://shop.test/odata/Documents(1)" }, "body": {
              "@odata.context": OISShopContext + "Documents/$entity", "@odata.mediaContentType": "application/pdf", "@odata.mediaEtag": "W/\"m1\"",
              "@odata.mediaReadLink": "Documents(1)/$value", "ID": 1, "Title": null } }];

    var create = [self finish:function()
    {
        [[[ODataStreamTransfer alloc] initWithEntityName:@"Document" context:_context] uploadData:@"PDF pretend" contentType:@"application/pdf"
                                                                                         target:self action:@selector(transferDidFinish:)];
    }];

    [self assertNull:[create error] message:[[create error] description]];
    [self assertHit:@"document-post"];

    var doc = [create object];

    [self assert:1 equals:[doc valueForKey:@"id"]];
    [self assert:@"application/pdf" equals:[create contentType]];
    [self assert:@"W/\"m1\"" equals:[create mediaETag]];

    [_transport on:@"document-patch" request:{ "method": "PATCH", "path": "Documents(1)", "body": { "Title": "Report" } } response:{ "status": 204 }];
    [doc setValue:@"Report" forKey:@"title"];
    [self save];
    [self assertHit:@"document-patch"];

    // Downloaded once, then kept while its media ETag is current.
    [_transport on:@"document-value" request:{ "method": "GET", "path": "Documents(1)/$value", "headers": { "Accept": "*/*" } }
          response:{ "status": 200, "headers": { "Content-Type": "application/pdf", "ETag": "W/\"m1\"" }, "body": "PDF pretend" }];

    var media = [self download:nil of:doc];

    [self assertNull:[media error] message:[[media error] description]];
    [self assert:@"PDF pretend" equals:[media data]];
    [self assert:@"application/pdf" equals:[media contentType]];

    var before = [[_transport requests] count];

    [self assert:@"PDF pretend" equals:[[self download:nil of:doc] data]];
    [self assert:[] equals:[self methodsSince:before] message:@"not asked again"];

    // A stream property, by its name in $metadata (in any case).
    [self get:@"chai" path:@"Products" query:{ "$filter": "ID eq 1", "$expand": "Category($select=ID)" }
         body:{ "@odata.context": OISShopContext + "Products", "value": [
             { "ID": 1, "Name": "Chai", "Price": 18, "Stock": 40, "Category": { "ID": 1 },
               "Photo@odata.mediaEtag": "W/\"p1\"", "Photo@odata.mediaContentType": "image/png" }] }];

    var fetch = [CPFetchRequest fetchRequestWithEntityName:@"Product"];

    [fetch setPredicate:[CPPredicate predicateWithFormat:@"id == 1"]];

    var chai = [[self found:fetch] firstObject];

    [_transport on:@"photo-put"
           request:{ "method": "PUT", "path": "Products(1)/Photo", "rawBody": "GIF pretend", "headers": { "Content-Type": "image/gif", "If-Match": "W/\"p1\"" } }
          response:{ "status": 204, "headers": { "ETag": "W/\"p2\"" } }];

    var photo = [self finish:function()
    {
        [[[ODataStreamTransfer alloc] initWithObject:chai stream:@"photo"] uploadData:@"GIF pretend" contentType:@"image/gif"
                                                                             target:self action:@selector(transferDidFinish:)];
    }];

    [self assertNull:[photo error] message:[[photo error] description]];
    [self assertHit:@"photo-put"];
    [self assert:@"W/\"p2\"" equals:[photo mediaETag]];
    [self assert:@"image/gif" equals:[photo contentType]];

    // What was put is what is there.
    before = [[_transport requests] count];

    var later = [self download:@"Photo" of:chai];

    [self assertNull:[later error] message:[[later error] description]];
    [self assert:@"GIF pretend" equals:[later data]];
    [self assert:@"image/gif" equals:[later contentType]];
    [self assert:[] equals:[self methodsSince:before] message:@"not asked"];

    // Removed, with the ETag it was put at; and then there is none.
    [_transport on:@"photo-delete" request:{ "method": "DELETE", "path": "Products(1)/Photo", "headers": { "If-Match": "W/\"p2\"" } }
          response:{ "status": 204 }];
    [_transport on:@"photo-none" request:{ "method": "GET", "path": "Products(1)/Photo", "headers": { "Accept": "*/*", "If-None-Match": null } }
          response:{ "status": 204 }];

    var removed = [self finish:function()
    {
        [[[ODataStreamTransfer alloc] initWithObject:chai stream:@"Photo"] removeWithTarget:self action:@selector(transferDidFinish:)];
    }];

    [self assertNull:[removed error] message:[[removed error] description]];
    [self assertHit:@"photo-delete"];

    var none = [self download:@"Photo" of:chai];

    [self assertNull:[none data]];
    [self assert:ODataIncrementalStoreErrorNoStream equals:[[none error] code] message:[[none error] description]];
    [self assertHit:@"photo-none"];

    // What is no stream is not asked for.
    before = [[_transport requests] count];

    var whole = [self finish:function()
    {
        [[[ODataStreamTransfer alloc] initWithObject:doc stream:nil] removeWithTarget:self action:@selector(transferDidFinish:)];
    }];

    [self assertNotNull:[whole error] message:@"a media entity is deleted whole"];
    [self assert:ODataIncrementalStoreErrorNoStream equals:[[[self download:@"Nothing" of:chai] error] code]];
    [self assert:ODataIncrementalStoreErrorNoStream equals:[[[self download:nil of:chai] error] code] message:@"a product is no media entity"];

    var unsaved = [CPEntityDescription insertNewObjectForEntityForName:@"Product" inManagedObjectContext:_context];

    [self assertNotNull:[[self download:@"Photo" of:unsaved] error] message:@"a stream is of a saved object"];
    [self assert:[] equals:[self methodsSince:before] message:@"not asked"];
    [_context rollback];
}

/* --- the Temporal vocabulary's actions -------------------------------- */

- (void)testTemporalActionsSendDeltaTimeslices
{
    [self open];
    [_transport on:@"temporal-update"
           request:{ "method": "POST", "path": "Ledger/Org.OData.Temporal.V1.Update",
                     "body": { "deltaTimeslices": [{ "Timeslice": { "ID": 2, "Amount": 12.5 } }] } }
          response:{ "status": 200, "body": { "@odata.context": OISShopContext + "Collection(Org.OData.Temporal.V1.TimesliceWithPeriod)",
                                              "value": [{ "Timeslice": { "ID": 2, "Amount": 12.5, "Note": "tea" } }] } }];

    var slices = nil,
        failure = nil;

    [_store performTemporalAction:@"Update" onEntityNamed:@"Entry" deltaTimeslices:[@{ @"id": 2, @"amount": 12.5 }] context:_context
                completionHandler:function(found, error)
    {
        slices = found;
        failure = error;
    }];
    [_transport deliver];
    [self assertNotNull:slices message:[failure description]];
    [self assertHit:@"temporal-update"];
    [self assert:1 equals:[slices count]];
    [self assert:12.5 equals:[slices[0] objectForKey:@"amount"]];
    [self assert:@"tea" equals:[slices[0] objectForKey:@"note"]];

    var before = [[_transport requests] count];

    slices = @"unanswered";
    [_store performTemporalAction:@"Rewind" onEntityNamed:@"Entry" deltaTimeslices:[] context:_context completionHandler:function(found, error)
    {
        slices = found;
        failure = error;
    }];
    [_transport deliver];
    [self assertNull:slices];
    [self assert:ODataIncrementalStoreErrorUnsupportedRequest equals:[failure code]];
    [self assert:[] equals:[self methodsSince:before] message:@"not asked"];
}

/* --- batch updates and deletes ---------------------------------------- */

// The result, or nil with _lastError.
- (id)batch:(CPPersistentStoreRequest)request
{
    var answered = NO,
        result = nil;

    _lastError = nil;
    [_context executeRequest:request completionHandler:function(answer, error)
    {
        answered = YES;
        result = answer;
        _lastError = error;
    }];
    [_transport deliver];
    [self assertTrue:answered message:@"the store did not answer"];

    return result;
}

- (CPArray)sortedProducts
{
    var rows = [self products];

    for (var i = 0; i < rows.length; i++)
        rows[i]["Category"] = { "ID": rows[i]["Category"]["ID"] };

    [self get:@"products" path:@"Products" query:{ "$orderby": "ID", "$expand": "Category($select=ID)" }
         body:{ "@odata.context": OISShopContext + "Products", "value": rows }];

    var fetch = [CPFetchRequest fetchRequestWithEntityName:@"Product"];

    [fetch setSortDescriptors:[[CPSortDescriptor sortDescriptorWithKey:@"id" ascending:YES]]];

    return [self found:fetch];
}

// Core Data's batch requests, through the client: one PATCH or DELETE of
// each member a filter segment selects, with the objects' IDs back and
// their rows kept, merged into a context as a store's batch results are;
// what a filter segment cannot say, each object fetched and written
// (ODataServiceTests.m's -testClientBatchUpdatesAndDeletes).
- (void)testClientBatchUpdatesAndDeletes
{
    [self open];

    var products = [self sortedProducts];

    [self assert:5 equals:[products count]];

    [_transport on:@"update-each"
           request:{ "method": "PATCH", "path": "Products/$filter(@f)/$each", "query": { "@f": "Price gt 20" },
                     "body": { "Stock": 5, "Name": "Hot" }, "headers": { "Prefer": "return=representation" } }
          response:{ "status": 200, "body": { "@odata.context": OISShopContext + "Products", "value": [
              { "ID": 4, "Name": "Hot", "Price": 22, "Stock": 5 }, { "ID": 5, "Name": "Hot", "Price": 21.35, "Stock": 5 }] } }];

    var update = [CPBatchUpdateRequest batchUpdateRequestWithEntityName:@"Product"];

    [update setPredicate:[CPPredicate predicateWithFormat:@"price > 20"]];
    [update setPropertiesToUpdate:@{ @"stock": [CPExpression expressionForConstantValue:5], @"name": @"Hot" }];
    [update setResultType:CPUpdatedObjectIDsResultType];

    var updated = [self batch:update];

    [self assertNotNull:updated message:[_lastError description]];
    [self assertHit:@"update-each"];
    [self assert:2 equals:[[updated result] count]];
    [self assert:CPUpdatedObjectIDsResultType equals:[updated resultType]];
    [CPManagedObjectContext mergeChangesFromRemoteContextSave:@{ CPUpdatedObjectsKey: [updated result] } intoContexts:[_context]];
    [self assert:[40, 15, 15, 5, 5] equals:[products valueForKey:@"stock"]];
    [self assert:@"Hot" equals:[products[4] valueForKey:@"name"]];

    // The update is a transaction of the store's history.
    var error = nil,
        history = [[_context executeRequest:[CPPersistentHistoryChangeRequest fetchHistoryAfterToken:nil] error:@ref(error)] result];

    [self assert:1 equals:[history count] message:[error description]];
    [self assert:2 equals:[[history[0] changes] count]];
    [self assert:[@"name", @"stock"] equals:[[[[[[history[0] changes] firstObject] updatedProperties] allObjects] valueForKey:@"name"] sortedArrayUsingSelector:@selector(compare:)]];

    // Prepared once, answered once.
    [self assertNull:[_context executeRequest:update error:@ref(error)]];
    [self assert:ODataIncrementalStoreErrorUnsupportedRequest equals:[error code]];

    // The objects deleted, known by the keys in the removed entries.
    [_transport on:@"delete-each"
           request:{ "method": "DELETE", "path": "Products/$filter(@f)/$each", "query": { "@f": "Stock eq 5" }, "headers": { "Prefer": "return=representation" } }
          response:{ "status": 200, "body": { "@odata.context": OISShopContext + "Products/$delta", "value": [
              { "@removed": { "reason": "deleted" }, "@id": "Products(4)", "ID": 4 },
              { "@removed": { "reason": "deleted" }, "@id": "Products(5)", "ID": 5 }] } }];

    var few = [CPFetchRequest fetchRequestWithEntityName:@"Product"];

    [few setPredicate:[CPPredicate predicateWithFormat:@"stock == 5"]];

    var remove = [[CPBatchDeleteRequest alloc] initWithFetchRequest:few];

    [remove setResultType:CPBatchDeleteResultTypeObjectIDs];

    var deleted = [self batch:remove];

    [self assertNotNull:deleted message:[_lastError description]];
    [self assertHit:@"delete-each"];
    [self assert:[CPSet setWithArray:[[products[3] objectID], [products[4] objectID]]] equals:[CPSet setWithArray:[deleted result]]];
    [CPManagedObjectContext mergeChangesFromRemoteContextSave:@{ CPDeletedObjectsKey: [deleted result] } intoContexts:[_context]];
    [self assertTrue:[products[4] isDeleted] || [products[4] managedObjectContext] == nil message:@"merged: gone from the context"];

    // By object ID (SELF IN them: a filter too).
    [_transport on:@"delete-by-id"
           request:{ "method": "DELETE", "path": "Products/$filter(@f)/$each", "query": { "@f": "ID eq 2" } }
          response:{ "status": 200, "body": { "value": [{ "@removed": { "reason": "deleted" }, "@id": "Products(2)", "ID": 2 }] } }];

    var byID = [[CPBatchDeleteRequest alloc] initWithObjectIDs:[[products[1] objectID]]];

    [byID setResultType:CPBatchDeleteResultTypeCount];
    [self assert:1 equals:[[self batch:byID] result] message:[_lastError description]];
    [self assertHit:@"delete-by-id"];

    // A limit, which a filter segment cannot say: the object fetched,
    // then deleted at its own URL.
    [self get:@"last" path:@"Products" query:{ "$orderby": "ID desc", "$top": "1", "$expand": "Category($select=ID)" }
         body:{ "@odata.context": OISShopContext + "Products", "value": [{ "ID": 3, "Name": "Aniseed Syrup", "Price": 10, "Stock": 15, "Category": { "ID": 2 } }] }];
    [_transport on:@"delete-3" request:{ "method": "DELETE", "path": "Products(3)" } response:{ "status": 204 }];

    var last = [CPFetchRequest fetchRequestWithEntityName:@"Product"];

    [last setSortDescriptors:[[CPSortDescriptor sortDescriptorWithKey:@"id" ascending:NO]]];
    [last setFetchLimit:1];

    var limited = [[CPBatchDeleteRequest alloc] initWithFetchRequest:last];

    [limited setResultType:CPBatchDeleteResultTypeCount];
    [self assert:1 equals:[[self batch:limited] result] message:[_lastError description]];
    [self assertHit:@"delete-3"];

    // A value computed from each row is no value to send.
    var before = [[_transport requests] count];

    [update setPropertiesToUpdate:@{ @"price": [CPExpression expressionWithFormat:@"price * 2"] }];
    [self assertNull:[self batch:update]];
    [self assert:ODataIncrementalStoreErrorUnsupportedRequest equals:[_lastError code]];

    // Nor is a relationship one.
    [update setPropertiesToUpdate:@{ @"category": [CPNull null] }];
    [self assertNull:[self batch:update]];
    [self assert:ODataIncrementalStoreErrorUnsupportedRequest equals:[_lastError code]];

    // What the service says it does not delete is not asked for.
    var entries = [[CPBatchDeleteRequest alloc] initWithFetchRequest:[CPFetchRequest fetchRequestWithEntityName:@"Entry"]];

    [self assertNull:[self batch:entries]];
    [self assert:ODataIncrementalStoreErrorNotAllowedByService equals:[_lastError code]];
    [self assert:[] equals:[self methodsSince:before] message:@"not asked"];

    // Four transactions: the update and the three deletes.
    [self assert:4 equals:[_store _lastHistoryTransactionNumber]];
}

// A 4.0 service has no filter segment: the objects are fetched, and each
// is written, in one change set.
- (void)testBatchUpdatesWriteEachObjectWhereThereIsNoFilterSegment
{
    [self openVersion:@"4.0" apply:@""];

    var products = [self sortedProducts];

    // Read, so that they are no faults for the rows to fill later.
    [self assert:[40, 15, 15, 55, 0] equals:[products valueForKey:@"stock"]];

    [self get:@"over-20" path:@"Products" query:{ "$filter": "Price gt 20", "$expand": "Category($select=ID)" }
         body:{ "@odata.context": OISShopContext + "Products", "value": [
             { "ID": 4, "Name": "Cajun Seasoning", "Price": 22, "Stock": 55, "Category": { "ID": 2 } },
             { "ID": 5, "Name": "Gumbo Mix", "Price": 21.35, "Stock": 0, "Category": { "ID": 2 } }] }];
    [_transport on:@"patch-4" request:{ "method": "PATCH", "path": "Products(4)", "body": { "Stock": 5 } } response:{ "status": 204 }];
    [_transport on:@"patch-5" request:{ "method": "PATCH", "path": "Products(5)", "body": { "Stock": 5 } }
          response:{ "status": 200, "body": { "@odata.context": OISShopContext + "Products/$entity", "ID": 5, "Name": "Gumbo Mix", "Price": 21.35, "Stock": 5 } }];

    var update = [CPBatchUpdateRequest batchUpdateRequestWithEntityName:@"Product"];

    [update setPredicate:[CPPredicate predicateWithFormat:@"price > 20"]];
    [update setPropertiesToUpdate:@{ @"stock": 5 }];
    [update setResultType:CPUpdatedObjectsCountResultType];

    var updated = [self batch:update];

    [self assertNotNull:updated message:[_lastError description]];
    [self assert:2 equals:[updated result]];
    [self assertHit:@"patch-4"];
    [self assertHit:@"patch-5"];
    [self assert:[2] equals:[_transport batches] message:@"one change set of the two"];
    [self assert:55 equals:[products[3] valueForKey:@"stock"] message:@"no context is changed"];
}

@end
