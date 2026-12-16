/*
 * ODataPredicatePairTest.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Tests/ODataPredicatePairTests.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// The client's ODataPredicateTranslator and the server's
// ODataPredicateBuilder, each against the other, over the same rows.
//
// Both ways:
//   - what a client fetches: predicate -> $filter -> predicate, the two
//     predicates selecting the same rows;
//   - what a service reads: $filter -> predicate -> $filter -> predicate,
//     the same.
// Rows, not text: tolower(Name) eq 'chai' comes back as name ==[c] 'chai',
// and writes back as tolower(ProductName) eq 'chai', and all of them are
// the same question. Each case runs over an in-memory store, and writes
// both OData 4.0 and 4.01; the rows it should select are the in-memory
// store's for the predicate it starts from.
//
// PORT: ODataKit runs each case over SQLite and FreeCoreData's SQL
// backends too (CD_TEST_POSTGRES_URL, CD_TEST_MYSQL_URL). FreeCoreData for
// Cappuccino has the in-memory store alone, so that is the one store here.
//
// A $filter the service reads and the client cannot write is listed, with
// why (and "4.0: " before the why for one it cannot write in 4.0 only): the
// test checks that the client refuses it cleanly, and fails when it no
// longer does, so the list stays true.
//
// LATER: ODataService (ODataEntitySetHandler, ODataRequest, ODataReply),
// which the grouping and expansion tests ask: serving requests is not
// translated (docs/DESIGN.md), and the two are kept as later_test...

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>
@import <CoreData/CoreData.j>

@import "../ODataKit/ODataError.j"
@import "../ODataKit/ODataValue.j"
@import "../ODataKit/ODataExpression.j"
@import "../ODataKit/ODataTransport.j"
@import "../ODataKit/ODataPropertyMapper.j"
@import "../ODataKit/ODataPredicateTranslator.j"
@import "../ODataKit/ODataPredicateBuilder.j"
@import "../ODataKit/ODataStorePredicate.j"
@import "OISCatalogModel.j"

// LATER: ODataService
@class ODataService
@class OISPairGroupingHandler

var OISPairAttribute = function(/* CPString */ name, /* int */ type)
{
    var attribute = [[CPAttributeDescription alloc] init];

    [attribute setName:name];
    [attribute setAttributeType:type];
    [attribute setOptional:![name isEqualToString:@"id"]];

    return attribute;
};

// A point's composite attribute: its latitude, longitude and altitude, each
// a column.
var OISPairComposite = function(/* CPString */ name)
{
    var attribute = [[CPCompositeAttributeDescription alloc] init],
        elements = [],
        names = [@"latitude", @"longitude", @"altitude"];

    [attribute setName:name];
    [attribute setOptional:YES];

    for (var i = 0; i < [names count]; i++)
        [elements addObject:OISPairAttribute(names[i], CPDoubleAttributeType)];

    [attribute setElements:elements];

    return attribute;
};

// Places, each where it is: a Transformable attribute holding an
// ODataGeographyPoint, kept through its own transformer; or a composite
// attribute of its coordinates.
var OISPairPlacesModel = function(/* BOOL */ composite)
{
    var place = [[CPEntityDescription alloc] init];

    [place setName:@"Place"];
    [place setManagedObjectClassName:@"CPManagedObject"];
    [place setUserInfo:@{ ODataUserInfoEntitySet: @"Places" }];

    var identifier = OISPairAttribute(@"id", CPInteger32AttributeType);

    [identifier setUserInfo:@{ @"OData.property": @"PlaceID", @"OData.key": @"YES" }];

    var location = composite ? OISPairComposite(@"location") : OISPairAttribute(@"location", CPTransformableAttributeType);

    if (!composite)
        [location setValueTransformerName:ODataGeographyPointTransformerName];

    [location setUserInfo:@{ ODataUserInfoType: @"Edm.GeographyPoint" }];
    [place setProperties:[identifier, OISPairAttribute(@"name", CPStringAttributeType), location]];

    var model = [[CPManagedObjectModel alloc] init];

    [model setEntities:[place]];

    return model;
};

// Notes, each with its lists: Transformable attributes holding arrays,
// their OData.type a Collection(...); marked, as FreeCoreData's SQL stores
// want them to ask inside one (CDArrayElementType).
var OISPairNotesModel = function(/* BOOL */ marked)
{
    var note = [[CPEntityDescription alloc] init];

    [note setName:@"Note"];
    [note setManagedObjectClassName:@"CPManagedObject"];
    [note setUserInfo:@{ @"OData.entitySet": @"Notes" }];

    var identifier = OISPairAttribute(@"id", CPInteger32AttributeType);

    [identifier setUserInfo:@{ @"OData.key": @"YES", @"OData.property": @"NoteID" }];

    var properties = [identifier, OISPairAttribute(@"title", CPStringAttributeType)],
        lists = @{ @"tags": @"Collection(Edm.String)", @"scores": @"Collection(Edm.Int64)", @"ratios": @"Collection(Edm.Double)",
                   @"flags": @"Collection(Edm.Boolean)", @"dates": @"Collection(Edm.DateTimeOffset)" },
        kept = @{ @"tags": @"String", @"scores": @"Integer 64", @"ratios": @"Double", @"flags": @"Boolean", @"dates": @"Date" },
        names = [[lists allKeys] sortedArrayUsingSelector:@selector(compare:)];

    for (var i = 0; i < [names count]; i++)
    {
        var list = OISPairAttribute(names[i], CPTransformableAttributeType),
            info = @{ @"OData.type": [lists objectForKey:names[i]] };

        if (marked)
            [info setObject:[kept objectForKey:names[i]] forKey:@"CDArrayElementType"];

        [list setUserInfo:info];
        [properties addObject:list];
    }

    [note setProperties:properties];

    var model = [[CPManagedObjectModel alloc] init];

    [model setEntities:[note]];

    return model;
};

var OISMakeStaffModel = function()
{
    var employee = [[CPEntityDescription alloc] init];

    [employee setName:@"Employee"];
    [employee setManagedObjectClassName:@"CPManagedObject"];
    [employee setUserInfo:@{ @"OData.type": @"Default.Employee", @"OData.entitySet": @"Employees" }];

    var manager = [[CPEntityDescription alloc] init];

    [manager setName:@"Manager"];
    [manager setManagedObjectClassName:@"CPManagedObject"];
    [manager setUserInfo:@{ @"OData.type": @"Default.Manager" }];

    var identifier = OISPairAttribute(@"id", CPInteger32AttributeType);

    [identifier setUserInfo:@{ @"OData.key": @"YES" }];

    var boss = [[CPRelationshipDescription alloc] init];

    [boss setName:@"manager"];
    [boss setDestinationEntity:employee];
    [boss setMaxCount:1];
    [boss setOptional:YES];

    var reports = [[CPRelationshipDescription alloc] init];

    [reports setName:@"reports"];
    [reports setDestinationEntity:employee];
    [reports setOptional:YES];
    [boss setInverseRelationship:reports];
    [reports setInverseRelationship:boss];
    [employee setProperties:[identifier, OISPairAttribute(@"name", CPStringAttributeType), OISPairAttribute(@"hired", CPDateAttributeType), boss, reports]];
    [manager setProperties:[OISPairAttribute(@"budget", CPDecimalAttributeType)]];
    [employee setSubentities:[manager]];

    var model = [[CPManagedObjectModel alloc] init];

    [model setEntities:[employee, manager]];

    return model;
};

// Employees, managers among them, each with a manager and reports. One
// model, so that its entities are the same in every store's predicates.
var OISStaffModelCached = nil,
    OISStaffModel = function()
    {
        if (!OISStaffModelCached)
            OISStaffModelCached = OISMakeStaffModel();

        return OISStaffModelCached;
    };

// LATER: ODataService. Counts the groupings a service asks the store for:
//
// @implementation OISPairGroupingHandler : ODataEntitySetHandler
// {
//     unsigned _groupings @accessors(property=groupings);
// }
//
// - (CPArray)groupedRowsForFetchRequest:(CPFetchRequest)fetchRequest request:(ODataRequest)request reply:(ODataReply)reply
// {
//     _groupings = (_groupings || 0) + 1;
//
//     return [super groupedRowsForFetchRequest:fetchRequest request:request reply:reply];
// }
//
// @end

// Signals when an exchange finishes.
// PORT: nothing may wait, so where ODataKit's waits on a semaphore this
// one resolves a promise, which the test awaits.
@implementation OISPairWaiter : CPObject
{
    Function _finished;
    Promise  _exchange;
}

- (id)init
{
    if (self = [super init])
        _exchange = new Promise(function(resolve)
        {
            _finished = resolve;
        });

    return self;
}

- (void)exchangeDidFinish:(ODataExchange)exchange
{
    _finished(YES);
}

- (Promise)waitForExchange
{
    return Promise.race([_exchange, new Promise(function(resolve)
    {
        setTimeout(function()
        {
            resolve(NO);
        }, 10000);
    })]);
}

@end

// A GET of a service over a context's store: the response's JSON, or its
// status when it is not 200.
var OISPairGET = async function(/* ODataService */ service, /* CPString */ path)
{
    var encoded = encodeURI(path),
        url = [CPURL URLWithString:@"http://example.test/odata/" + encoded],
        waiter = [[OISPairWaiter alloc] init],
        exchange = [[ODataExchange alloc] initWithRequest:[CPURLRequest requestWithURL:url] target:waiter action:@selector(exchangeDidFinish:)];

    [service startExchange:exchange];

    if (!(await [waiter waitForExchange]))
        return @"timed out";

    var status = [[exchange URLResponse] statusCode];

    if (status != 200)
        return [CPString stringWithFormat:@"%d %@", status, [exchange data]];

    return JSON.parse([exchange data]);
};

var OISWithoutETags = function(/* id */ json)
{
    if (Array.isArray(json))
        return json.map(OISWithoutETags);

    if (json === null || typeof json !== "object")
        return json;

    var out = {};

    for (var key in json)
    {
        if (json.hasOwnProperty(key) && key !== @"@odata.etag")
            out[key] = OISWithoutETags(json[key]);
    }

    return out;
};

@implementation ODataPredicatePairTest : OJTestCase
{
    ODataPropertyMapper _mapper;
}

- (void)setUp
{
    [super setUp];
    _mapper = [[ODataPropertyMapper alloc] init];
}

- (void)tearDown
{
    // PORT: no files and no schemas to drop: the in-memory store alone.
    [super tearDown];
}

#pragma mark Rows

// In-memory first: it is what the others are compared with.
- (CPArray)storeTypes
{
    return [CPInMemoryStoreType];
}

- (CPManagedObjectContext)contextForModel:(CPManagedObjectModel)model storeType:(CPString)storeType
{
    var coordinator = [[CPPersistentStoreCoordinator alloc] initWithManagedObjectModel:model],
        error = nil,
        store = [coordinator addPersistentStoreWithType:storeType configuration:nil URL:nil options:nil error:@ref(error)];

    [self assertNotNull:store message:storeType + @": " + error];

    var context = [[CPManagedObjectContext alloc] init];

    [context setPersistentStoreCoordinator:coordinator];

    return context;
}

- (CPManagedObject)insert:(CPString)entity into:(CPManagedObjectContext)context values:(CPDictionary)values
{
    var object = [CPEntityDescription insertNewObjectForEntityForName:entity inManagedObjectContext:context],
        keys = [values allKeys];

    for (var i = 0; i < [keys count]; i++)
    {
        var key = keys[i],
            value = [values objectForKey:key];

        if ([value isKindOfClass:[CPArray class]])
            [[object mutableSetValueForKey:key] addObjectsFromArray:value];
        else if (value !== [CPNull null])
            [object setValue:value forKey:key];
    }

    return object;
}

// Products with nulls, mixed case, no category, several suppliers or none.
- (CPManagedObjectContext)catalogIn:(CPString)storeType
{
    var context = [self contextForModel:OISCatalogModel() storeType:storeType],
        none = [CPNull null],
        beverages = [self insert:@"Category" into:context values:@{ @"id": 1, @"name": @"Beverages" }],
        condiments = [self insert:@"Category" into:context values:@{ @"id": 2, @"name": @"Condiments" }];

    [self insert:@"Category" into:context values:@{ @"id": 3, @"name": @"Produce" }];

    var exotic = [self insert:@"Supplier" into:context values:@{ @"id": 1, @"companyName": @"Exotic Liquids", @"city": @"London", @"country": @"UK" }],
        cajun = [self insert:@"Supplier" into:context values:@{ @"id": 2, @"companyName": @"New Orleans Cajun Delights", @"city": @"New Orleans", @"country": @"USA" }],
        tokyo = [self insert:@"Supplier" into:context values:@{ @"id": 3, @"companyName": @"Tokyo Traders", @"city": @"Tokyo", @"country": @"Japan" }],
        rows = [
            [1, @"Chai", @"18", NO, beverages, [exotic], @"10 boxes x 20 bags"],
            [2, @"Chang", @"19", NO, beverages, [exotic], @"24 - 12 oz bottles"],
            [3, @"Aniseed Syrup", @"10", NO, condiments, [exotic], none],
            [4, @"Chef Anton's Cajun Seasoning", @"22", NO, condiments, [cajun], @"48 - 6 oz jars"],
            [5, @"Chef Anton's Gumbo Mix", @"21.35", YES, condiments, [cajun], none],
            [6, @"Ikura", @"31", NO, none, [tokyo, exotic], @"12 - 200 ml jars"],
            [7, @"chai latte", @"4.5", none, beverages, [], none],
            [8, @"Mystery", none, YES, none, [], none],
            [9, @" Pavlova ", @"17.45", NO, condiments, [tokyo], @"32 - 500 g boxes"]
        ];

    for (var i = 0; i < [rows count]; i++)
    {
        var row = rows[i];

        [self insert:@"Product" into:context values:@{
            @"id": row[0], @"name": row[1],
            @"unitPrice": row[2] === none ? row[2] : [CPDecimalNumber decimalNumberWithString:row[2]],
            @"discontinued": row[3], @"category": row[4], @"suppliers": row[5], @"quantityPerUnit": row[6] }];
    }

    var error = nil;

    [self assertTrue:[context save:@ref(error)] message:[error description]];
    [context reset];

    return context;
}

- (CPManagedObjectContext)staffIn:(CPString)storeType
{
    var context = [self contextForModel:OISStaffModel() storeType:storeType],
        ann = [self insert:@"Manager" into:context values:@{ @"id": 1, @"name": @"Ann", @"budget": [CPDecimalNumber decimalNumberWithString:@"5000"],
                                                             @"hired": ODataDateFromString(@"2019-06-01T09:00:00Z") }],
        bob = [self insert:@"Manager" into:context values:@{ @"id": 2, @"name": @"Bob", @"budget": [CPDecimalNumber decimalNumberWithString:@"800"],
                                                             @"manager": ann, @"hired": ODataDateFromString(@"2024-12-31T23:30:00Z") }];

    [self insert:@"Employee" into:context values:@{ @"id": 3, @"name": @"Cy", @"manager": bob, @"hired": ODataDateFromString(@"2025-01-01T00:00:00Z") }];
    [self insert:@"Employee" into:context values:@{ @"id": 4, @"name": @"Di", @"manager": bob }];

    var error = nil;

    [self assertTrue:[context save:@ref(error)] message:[error description]];
    [context reset];

    return context;
}

- (CPArray)idsOf:(CPString)entity where:(CPPredicate)predicate in:(CPManagedObjectContext)context
{
    var fetch = [CPFetchRequest fetchRequestWithEntityName:entity],
        error = nil,
        objects = nil;

    [fetch setPredicate:predicate];

    try
    {
        objects = [context executeFetchRequest:fetch error:@ref(error)];
    }
    catch (exception)
    {
        return [[CPString stringWithFormat:@"raised %@", exception]];
    }

    if (!objects)
        return [[CPString stringWithFormat:@"failed %@", error]];

    return [[objects valueForKey:@"id"] sortedArrayUsingSelector:@selector(compare:)];
}

- (CPString)storeOf:(CPManagedObjectContext)context
{
    return [[[[context persistentStoreCoordinator] persistentStores] firstObject] type];
}

#pragma mark The two sides

- (ODataPredicateBuilder)builderForModel:(CPManagedObjectModel)model
{
    var builder = [[ODataPredicateBuilder alloc] initWithMapper:_mapper],
        types = [CPMutableDictionary dictionary],
        entities = [model entities];

    for (var i = 0; i < [entities count]; i++)
    {
        var name = [_mapper qualifiedTypeForEntity:entities[i]];

        if (name)
            [types setObject:entities[i] forKey:name];
    }

    [builder setEntitiesByTypeName:types];

    return builder;
}

- (CPString)write:(CPPredicate)predicate entity:(CPEntityDescription)entity version:(CPString)version error:(@ref)error
{
    var translator = [[ODataPredicateTranslator alloc] initWithMapper:_mapper entity:entity];

    [translator setVersion:version];
    [translator setWritesAggregates:YES];  // as ODataService has it

    return [translator translatePredicate:predicate error:error];
}

// With the context the rows are read from, for the span of month() and
// the rest.
- (CPPredicate)read:(CPString)filter entity:(CPEntityDescription)entity context:(CPManagedObjectContext)context error:(@ref)error
{
    var expression = [ODataExpression expressionWithString:filter error:error];

    if (!expression)
        return nil;

    return [[self builderForModel:[entity managedObjectModel]] predicateForExpression:expression entity:entity aliases:nil
                                                                              context:context error:error];
}

// predicate -> $filter -> predicate: the same rows.
- (void)assertClientPredicates:(CPArray)formats entity:(CPString)entityName contexts:(CPArray)contexts
{
    var reference = [contexts firstObject];

    for (var c = 0; c < [contexts count]; c++)
    {
        var context = contexts[c],
            entity = [[[[context persistentStoreCoordinator] managedObjectModel] entitiesByName] objectForKey:entityName],
            store = [self storeOf:context];

        for (var i = 0; i < [formats count]; i++)
        {
            try
            {
                [self assertClientPredicate:formats[i] entity:entity entityName:entityName store:store context:context reference:reference];
            }
            catch (exception)
            {
                // An assertion's failure is the test's; anything else is the case's.
                if (exception && exception.name === "AssertionFailedError")
                    throw exception;

                [self fail:store + @": " + formats[i] + @" raised " + exception];
            }
        }
    }
}

- (void)assertClientPredicate:(id)format entity:(CPEntityDescription)entity entityName:(CPString)entityName store:(CPString)store
                      context:(CPManagedObjectContext)context reference:(CPManagedObjectContext)reference
{
    var predicate = [format isKindOfClass:[CPPredicate class]] ? format : [CPPredicate predicateWithFormat:format],
        expected = [self idsOf:entityName where:predicate in:reference],
        versions = [@"4.0", @"4.01"];

    for (var v = 0; v < [versions count]; v++)
    {
        var version = versions[v],
            error = nil,
            filter = [self write:predicate entity:entity version:version error:@ref(error)];

        if (!filter)
        {
            [self fail:store + @" " + version + @": the client cannot write " + format + @": " + error];
            continue;
        }

        var read = [self read:filter entity:entity context:context error:@ref(error)];

        if (!read)
        {
            [self fail:store + @" " + version + @": the service cannot read " + filter + @" (from " + format + @"): " + error];
            continue;
        }

        var got = [self idsOf:entityName where:read in:context];

        [self assert:expected equals:got message:store + @" " + version + @": " + format + @" -> " + filter + @" -> " + read];
    }
}

// $filter -> predicate -> $filter -> predicate: the same rows. What the
// client cannot write, it refuses, as the list says.
- (void)assertServiceFilters:(CPArray)filters clientCannotWrite:(CPDictionary)gaps
                      entity:(CPString)entityName contexts:(CPArray)contexts
{
    var reference = [contexts firstObject],
        all = [filters arrayByAddingObjectsFromArray:[gaps allKeys]],
        versions = [@"4.0", @"4.01"];

    for (var c = 0; c < [contexts count]; c++)
    {
        var context = contexts[c],
            entity = [[[[context persistentStoreCoordinator] managedObjectModel] entitiesByName] objectForKey:entityName],
            store = [self storeOf:context];

        for (var i = 0; i < [all count]; i++)
        {
            var filter = all[i],
                error = nil,
                read = [self read:filter entity:entity context:context error:@ref(error)];

            if (!read)
            {
                [self fail:store + @": the service cannot read " + filter + @": " + error];
                continue;
            }

            var expected = [self idsOf:entityName where:read in:reference];

            [self assert:expected equals:[self idsOf:entityName where:read in:context] message:store + @": " + filter + @" read as " + read];

            for (var v = 0; v < [versions count]; v++)
            {
                var version = versions[v],
                    written = [self write:read entity:entity version:version error:@ref(error)],
                    why = [gaps objectForKey:filter],
                    gap = why && (![why hasPrefix:@"4.0: "] || [version isEqualToString:@"4.0"]);

                if (gap)
                {
                    [self assertNull:written message:store + @" " + version + @": the client now writes " + filter + @" (" + written +
                                                     @"), which the list says it cannot (" + why + @"): take it off the list"];

                    if (!written)
                        [self assertNotNull:error message:filter + @": a refusal says why"];

                    continue;
                }

                if (!written)
                {
                    [self fail:store + @" " + version + @": the client cannot write " + filter + @" (read as " + read + @"): " + error];
                    continue;
                }

                var again = [self read:written entity:entity context:context error:@ref(error)];

                if (!again)
                {
                    [self fail:store + @" " + version + @": the service cannot read what the client wrote, " + written + @" (from " + filter + @"): " + error];
                    continue;
                }

                [self assert:expected equals:[self idsOf:entityName where:again in:context]
                     message:store + @" " + version + @": " + filter + @" -> " + read + @" -> " + written];
            }
        }
    }
}

- (CPArray)catalogs
{
    var contexts = [CPMutableArray array],
        types = [self storeTypes];

    for (var i = 0; i < [types count]; i++)
        [contexts addObject:[self catalogIn:types[i]]];

    return contexts;
}

- (CPArray)staffs
{
    var contexts = [CPMutableArray array],
        types = [self storeTypes];

    for (var i = 0; i < [types count]; i++)
        [contexts addObject:[self staffIn:types[i]]];

    return contexts;
}

#pragma mark Cases

// Points kept by every store and read back whole, as an archive and as
// coordinates; geo.distance filters and orders the same over each: measured
// here, or by a store that keeps the coordinates and says it does.
// LATER: ODataService, which reads, pages, writes and plans the queries
// here (testGeographyPointsInTheBuilder asks the builder the same).
- (void)later_testGeographyPointsInEveryStore
{
}

// The ids of the rows a query selects, as the service reads them: the
// filter built and evaluated over the rows, sorted by the order's
// descriptors, then $skip and $top. Of a point kept as its coordinates,
// the filter's form for a store (ODataStorePredicate) selects the same.
- (CPArray)idsOf:(CPArray)all query:(CPString)query builder:(ODataPredicateBuilder)builder entity:(CPEntityDescription)entity
           stored:(BOOL)stored message:(CPString)how
{
    var parameters = @{},
        pairs = query.split(@"&"),
        error = nil;

    for (var j = 0; j < pairs.length; j++)
    {
        var at = pairs[j].indexOf(@"=");

        [parameters setObject:pairs[j].substring(at + 1) forKey:pairs[j].substring(0, at)];
    }

    var options = [ODataQueryOptions optionsWithQuery:parameters error:@ref(error)];

    [self assertNotNull:options message:how + @": " + query + @": " + error];

    var rows = all;

    if ([options filter])
    {
        var predicate = [builder predicateForExpression:[options filter] entity:entity aliases:nil error:@ref(error)];

        [self assertNotNull:predicate message:how + @": " + query + @": " + error];
        rows = [rows filteredArrayUsingPredicate:predicate];

        if (stored)
        {
            var form = [ODataStorePredicate storePredicateForPredicate:predicate entity:entity];

            [self assertNotNull:form message:how + @": " + query + @" has no form for a store"];
            [self assert:[[rows valueForKey:@"id"] sortedArrayUsingSelector:@selector(compare:)]
                  equals:[[[all filteredArrayUsingPredicate:form] valueForKey:@"id"] sortedArrayUsingSelector:@selector(compare:)]
                 message:how + @": " + query + @" as " + form];
        }
    }

    if ([[options orderBy] count])
    {
        var inMemory = NO,
            descriptors = [builder sortDescriptorsForOrderBy:[options orderBy] entity:entity computed:nil inMemory:@ref(inMemory) error:@ref(error)];

        [self assertNotNull:descriptors message:how + @": " + query + @": " + error];
        rows = [rows sortedArrayUsingDescriptors:descriptors];
    }

    var skip = [options skip] != nil ? MIN([options skip], [rows count]) : 0,
        top = [options top] != nil ? MIN([options top], [rows count] - skip) : [rows count] - skip;

    return [[rows subarrayWithRange:CPMakeRange(skip, top)] valueForKey:@"id"];
}

// PORT: ODataKit's testGeographyPointsInEveryStore asks a service; here
// the builder, as the service does (-idsOf:query:...).
- (void)testGeographyPointsInTheBuilder
{
    var seattle = @"geography'SRID=4326;POINT(-122.3321 47.6062)'",
        expected = @{
            @"$filter=geo.distance(Location, %@) lt 200000&$orderby=PlaceID": [1, 3],
            @"$filter=geo.distance(Location, %@) gt 200000 and Name ne 'Sydney'&$orderby=PlaceID": [2],
            @"$filter=geo.distance(Location, %@) eq null": [4],
            @"$filter=geo.distance(Location, %@) ne null and Name ne 'Sydney'&$orderby=PlaceID": [1, 2, 3],
            @"$filter=not (geo.distance(Location, %@) lt 200000)&$orderby=PlaceID": [2, 4, 5],
            @"$filter=geo.distance(Location, %@) lt 200000 or Name eq 'Nowhere'&$orderby=PlaceID": [1, 3, 4],
            @"$filter=geo.distance(Location, %@) ne 0&$orderby=PlaceID": [2, 3, 4, 5],
        },
        ranked = @{
            @"$filter=Location ne null&$orderby=geo.distance(Location, %@) desc": [5, 2, 3, 1],
            @"$orderby=geo.distance(Location, %@)&$top=3": [4, 1, 3],
            @"$orderby=geo.distance(Location, %@)&$skip=1&$top=2": [1, 3],
            @"$filter=geo.distance(Location, %@) lt 300000&$orderby=geo.distance(Location, %@) desc,Name&$top=2": [2, 3],
            @"$orderby=Name desc,geo.distance(Location, %@)&$top=2": [3, 5],
        },
        storeTypes = [self storeTypes];

    for (var c = 0; c < 2; c++)
    {
        var composite = c == 1,
            kept = function(point) { return composite ? [point coordinates] : point; };

        for (var s = 0; s < [storeTypes count]; s++)
        {
            var storeType = storeTypes[s],
                how = storeType + @", " + (composite ? @"composite" : @"archived"),
                model = OISPairPlacesModel(composite),
                place = [[model entitiesByName] objectForKey:@"Place"],
                builder = [self builderForModel:model],
                context = [self contextForModel:model storeType:storeType],
                portland = [ODataGeographyPoint pointWithLatitude:45.5152 longitude:-122.6784 altitude:15];

            [self insert:@"Place" into:context values:@{ @"id": 1, @"name": @"Seattle", @"location": kept([ODataGeographyPoint pointWithLatitude:47.6062 longitude:-122.3321]) }];
            [self insert:@"Place" into:context values:@{ @"id": 2, @"name": @"Portland", @"location": kept(portland) }];
            [self insert:@"Place" into:context values:@{ @"id": 3, @"name": @"Vancouver", @"location": kept([ODataGeographyPoint pointWithLatitude:49.2827 longitude:-123.1207]) }];
            [self insert:@"Place" into:context values:@{ @"id": 4, @"name": @"Nowhere" }];
            [self insert:@"Place" into:context values:@{ @"id": 5, @"name": @"Sydney", @"location": kept([ODataGeographyPoint pointWithLatitude:-33.8688 longitude:151.2093]) }];

            var error = nil;

            [self assertTrue:[context save:@ref(error)] message:how + @": " + error];
            [context reset];

            // From the store, not this context's objects.
            var fetch = [CPFetchRequest fetchRequestWithEntityName:@"Place"];

            [fetch setPredicate:[CPPredicate predicateWithFormat:@"id == 2"]];

            var two = [[context executeFetchRequest:fetch error:@ref(error)] firstObject];

            [self assert:kept(portland) equals:[two valueForKey:@"location"] message:how + @": " + error];
            [self assert:@{ @"type": @"Point", @"coordinates": [-122.6784, 45.5152, 15] }
                  equals:[[_mapper values] JSONForCoreDataValue:[two valueForKey:@"location"] attribute:[[place attributesByName] objectForKey:@"location"]]
                 message:how];
            [context reset];

            var all = [context executeFetchRequest:[CPFetchRequest fetchRequestWithEntityName:@"Place"] error:@ref(error)],
                sets = [expected, ranked];

            for (var q = 0; q < 2; q++)
            {
                var formats = [sets[q] allKeys];

                for (var i = 0; i < [formats count]; i++)
                {
                    var query = formats[i].split(@"%@").join(seattle),
                        stored = composite && query.indexOf(@"$filter=Location ne null") < 0;

                    [self assert:[sets[q] objectForKey:formats[i]] equals:[self idsOf:all query:query builder:builder entity:place stored:stored message:how]
                         message:how + @": " + query];
                }
            }

            // Whether there is a point, of coordinates, is any store's.
            var none = [ODataExpression expressionWithString:@"Location eq null" error:@ref(error)],
                nowhere = [builder predicateForExpression:none entity:place aliases:nil error:@ref(error)];

            [self assert:[4] equals:[[all filteredArrayUsingPredicate:nowhere] valueForKey:@"id"] message:how];

            if (composite)
                [self assertFalse:[ODataStorePredicate predicateReadsInsideValues:nowhere] message:[nowhere description]];
        }
    }
}

- (void)testWhatTheClientWrites
{
    [self assertClientPredicates:[
        @"unitPrice == 18", @"unitPrice != 18", @"unitPrice > 20", @"unitPrice >= 21.35", @"unitPrice < 10", @"unitPrice <= 10",
        @"discontinued == YES", @"discontinued == NO", @"name == nil", @"unitPrice == nil", @"unitPrice != nil", @"quantityPerUnit == nil",
        @"name == 'Chai'", @"name ==[c] 'chai'", @"name !=[c] 'chai'",
        @"name BEGINSWITH 'Chef'", @"name BEGINSWITH[c] 'chai'", @"name ENDSWITH 'Mix'", @"name CONTAINS 'Anton'", @"name CONTAINS[c] 'CHAI'",
        @"unitPrice > 10 AND discontinued == NO", @"unitPrice < 10 OR unitPrice > 30", @"NOT (unitPrice > 20)",
        @"NOT (name BEGINSWITH 'C') AND (unitPrice >= 10 OR discontinued == YES)",
        @"id IN {1, 3, 5}", @"name IN {'Chai', 'Ikura'}", @"unitPrice BETWEEN {10, 20}",
        @"category.name == 'Beverages'", @"category == nil", @"category != nil", @"category.id == 2",
        @"ANY suppliers.city == 'London'", @"ANY suppliers.country IN {'Japan', 'USA'}",
        @"SUBQUERY(suppliers, $s, $s.city == 'London' AND $s.country == 'UK').@count > 0",
        @"ALL suppliers.country == 'UK'", @"suppliers.@count == 0", @"suppliers.@count > 1",
        @"TRUEPREDICATE", @"FALSEPREDICATE"
    ] entity:@"Product" contexts:[self catalogs]];
}

- (void)testWhatTheServiceReads
{
    [self assertServiceFilters:[
        @"UnitPrice eq 18", @"UnitPrice gt 20 and Discontinued eq false", @"not (UnitPrice gt 20)", @"UnitPrice eq null",
        @"ProductName eq 'Chai'", @"tolower(ProductName) eq 'chai'", @"toupper(ProductName) eq 'CHAI'",
        @"startswith(ProductName,'Chef')", @"endswith(ProductName,'Mix')", @"contains(ProductName,'Anton')",
        @"contains(tolower(ProductName),'chai')",
        @"ProductID in (1,3,5)", @"UnitPrice add 1 gt 20", @"UnitPrice mul 2 lt 30",
        @"Category/CategoryName eq 'Beverages'", @"Category eq null", @"Category ne null",
        @"Suppliers/any(s:s/City eq 'London')", @"Suppliers/all(s:s/Country eq 'UK')", @"Suppliers/any()",
        @"Suppliers/$count gt 1", @"Suppliers/any(s:s/City eq 'London' and s/Country eq 'UK')",
        @"true", @"false", @"Discontinued",
        // Read as ranges of their argument, written back as those ranges.
        @"floor(UnitPrice) eq 21", @"round(UnitPrice) gt 19", @"ceiling(UnitPrice) le 19"
    ] clientCannotWrite:@{
        @"matchesPattern(ProductName,'^Ch')": @"4.0: matchesPattern is 4.01's",
        @"not matchesPattern(QuantityPerUnit,'jars')": @"4.0: matchesPattern is 4.01's",
        // Read as MATCHES, which the client writes as matchesPattern.
        @"length(ProductName) gt 10": @"4.0: length() is read as a pattern, and 4.0 has no matchesPattern",
        @"length(QuantityPerUnit) le 16": @"4.0: as length(ProductName)"
    } entity:@"Product" contexts:[self catalogs]];
}

// A navigation's aggregate (Data Aggregation section 3.6.1): a key path's
// collection operator, products.@sum.unitPrice, in each store, which the
// client writes back as aggregate().
- (void)testAggregatesOfNavigations
{
    [self assertServiceFilters:[
        @"Products/aggregate($count) gt 2",
        @"Products/aggregate(UnitPrice with sum) gt 40",
        @"Products/aggregate(UnitPrice with average) lt 20",
        @"Products/aggregate(UnitPrice with max) ge 30",
        @"Products/aggregate(UnitPrice with min) le 10",
        @"Products/aggregate(UnitPrice with max) gt Products/aggregate(UnitPrice with min)"
    ] clientCannotWrite:@{} entity:@"Category" contexts:[self catalogs]];
}

// substring, trim, indexof and concat compared with a literal: each read
// as a pattern the property matches (which the client writes back as
// matchesPattern, 4.01 only), or, for concat, as equality.
- (void)testStringFunctions
{
    // PORT: trim's pattern is of Unicode's white space in ODataKit (ICU's
    // \\s), which no ECMAScript pattern says, so its client writes it in no
    // version. A RegExp's \\s is ECMAScript's own, so here 4.01 writes it.
    var pattern = @"4.0: read as a pattern, and 4.0 has no matchesPattern",
        whitespace = pattern;

    [self assertServiceFilters:[
        @"concat(ProductName,' tea') eq 'Chai tea'", @"concat('The ',ProductName) eq 'The Ikura'",
        @"concat(ProductName,' tea') ne 'Chai tea'", @"concat(ProductName,'x') eq 'x'"
    ] clientCannotWrite:@{
        @"substring(ProductName,1) eq 'hai'": pattern,
        @"substring(ProductName,0,4) eq 'Chef'": pattern,
        @"substring(ProductName,1,2) ne 'ha'": pattern,
        @"substring(ProductName,20) eq ''": pattern,
        @"trim(ProductName) eq 'Pavlova'": whitespace,
        @"trim(QuantityPerUnit) ne '48 - 6 oz jars'": whitespace,
        @"indexof(ProductName,'a') eq 2": pattern,
        @"indexof(ProductName,'Anton') ge 5": pattern,
        @"indexof(ProductName,'z') eq -1": pattern,
        @"indexof(QuantityPerUnit,'oz') lt 10": pattern,
        @"length(ProductName) eq 4": pattern,
        @"length(ProductName) ne 4": pattern
    } entity:@"Product" contexts:[self catalogs]];
}

// matchesPattern is ECMAScript's (Part 2 section 5.1.1.5.4), read into
// MATCHES, which is ICU's: where the two read a pattern differently, the
// service reads it as ECMAScript does. Each pair is a pattern and the
// strings it is found in, among these.
- (void)testMatchesPatternIsECMAScripts
{
    var strings = [@"ab", @"a\nb", @"a\r\nb", @"b\na", @"x٣", @"x3", @"\r\nz", @"tab\tx"],
        found = @{
            @"^b": [@"b\na"],                            // the start of the string, not of a line
            @"a$": [@"b\na"],                            // the end, not before a line break
            @"a.b": [],                                  // . is not a line terminator
            @"a[\\s\\S]b": [@"a\nb"],
            @"a\\r\\nb": [@"a\r\nb"],
            @"x\\d": [@"x3"],                            // \d is ASCII
            @"\\w$": [@"ab", @"a\nb", @"a\r\nb", @"b\na", @"x3", @"\r\nz", @"tab\tx"],
            @"^\\nz": [],
            @"\\nz": [@"\r\nz"],                         // found after the \r of a \r\n
            @"t.b": [@"tab\tx"]
        },
        product = [[OISCatalogModel() entitiesByName] objectForKey:@"Product"],
        patterns = [found allKeys];

    for (var i = 0; i < [patterns count]; i++)
    {
        var pattern = patterns[i],
            filter = [CPString stringWithFormat:@"matchesPattern(ProductName,'%@')", pattern],
            error = nil,
            read = [self read:filter entity:product context:nil error:@ref(error)];

        [self assertNotNull:read message:filter + @": " + error];

        var got = [CPMutableArray array];

        for (var s = 0; s < [strings count]; s++)
        {
            if ([read evaluateWithObject:@{ @"name": strings[s] }])
                [got addObject:strings[s]];
        }

        [self assert:[found objectForKey:pattern] equals:got message:filter + @" read as " + read];
    }
}

// $apply's groupby and aggregate, which the store does where it can do
// them exactly (SQLite on Apple; every store on GNUstep, FreeCoreData's SQL
// backends in SQL): the same groups, each with the same values, as the
// service makes in memory.
- (async void)assertGroupings:(CPArray)paths inStore:(CPArray)storePaths
                     contexts:(CPArray)contexts entitySet:(CPString)set entity:(CPString)entityName
{
    var expected = {};

    for (var c = 0; c < [contexts count]; c++)
    {
        var coordinator = [contexts[c] persistentStoreCoordinator],
            store = [self storeOf:contexts[c]],
            service = [[ODataService alloc] initWithPersistentStoreCoordinator:coordinator
                                                                   serviceRoot:[CPURL URLWithString:@"http://example.test/odata/"]],
            handler = [[OISPairGroupingHandler alloc] initWithEntity:[[[coordinator managedObjectModel] entitiesByName] objectForKey:entityName]],
            groups = YES;

        [service setHandler:handler forEntitySet:set];

        for (var i = 0; i < [paths count]; i++)
        {
            var path = paths[i],
                before = [handler groupings] || 0,
                got = await OISPairGET(service, path),
                answered = got !== null && typeof got === "object";

            [self assertTrue:answered message:store + @": " + path + @" answered " + got];

            if (!answered)
                continue;

            // PORT: the rows as a set, each by its JSON text.
            var rows = got["value"].map(function(row)
                {
                    return JSON.stringify(row);
                }).sort();

            if (expected.hasOwnProperty(path))
                [self assert:expected[path] equals:rows message:store + @": " + path];
            else
                expected[path] = rows;

            var inStore = groups && [storePaths containsObject:path];

            [self assert:(inStore ? 1 : 0) equals:([handler groupings] || 0) - before
                 message:store + @": " + path + @" grouped " + (inStore ? @"here" : @"by the store")];
        }
    }
}

// LATER: ODataService
- (async void)later_testGroupingInTheStore
{
    var inStore = [
            @"Products?$apply=groupby((Category/CategoryName),aggregate($count as N))",
            @"Products?$apply=groupby((Category/CategoryName,Discontinued),aggregate(ProductID with sum as S,ProductID with average as A,ProductID with min as Lo,ProductID with max as Hi,$count as N))",
            @"Products?$apply=aggregate(ProductID with sum as S,ProductID with average as A,$count as N)",
            @"Products?$apply=filter(ProductID gt 100)/aggregate(ProductID with sum as S,ProductID with average as A,ProductID with min as Lo,$count as N)",
            @"Products?$apply=filter(UnitPrice gt 15)/groupby((Discontinued))",
            @"Products?$apply=groupby((Category/CategoryName),aggregate(ProductID with sum as S))/filter(S gt 5)&$orderby=S desc&$count=true",
            @"Products?$apply=groupby((Category/CategoryID),aggregate(ProductID with average as A))/compute(A mul 2 as B)/groupby((B),aggregate($count as N))"
        ],
        inMemory = [
            @"Products?$apply=groupby((Category/CategoryName),aggregate(UnitPrice with sum as T))",
            @"Products?$apply=groupby((Category/CategoryName),aggregate(ProductID with countdistinct as D))",
            @"Products?$apply=groupby((Category/CategoryName),aggregate(ProductName with max as Last))",
            @"Products?$apply=compute(ProductID mul 2 as Twice)/aggregate(Twice with sum as S)"
        ];

    await [self assertGroupings:[inStore arrayByAddingObjectsFromArray:inMemory] inStore:inStore contexts:[self catalogs] entitySet:@"Products" entity:@"Product"];

    var staff = [
            @"Employees?$apply=aggregate(Hired with min as First,Hired with max as Last,$count as N)",
            @"Employees?$apply=groupby((Manager/Name),aggregate(Id with sum as S,Hired with max as Last))"
        ];

    await [self assertGroupings:staff inStore:staff contexts:[self staffs] entitySet:@"Employees" entity:@"Employee"];
}

// $expand of a to-many relationship, fetched for all the parents on a
// page at once, with its filter and ordering in the store: the same
// members, in the same order, as over the in-memory store.
- (async void)assertExpansions:(CPArray)paths contexts:(CPArray)contexts
{
    var expected = {};

    for (var c = 0; c < [contexts count]; c++)
    {
        var coordinator = [contexts[c] persistentStoreCoordinator],
            store = [self storeOf:contexts[c]],
            service = [[ODataService alloc] initWithPersistentStoreCoordinator:coordinator
                                                                   serviceRoot:[CPURL URLWithString:@"http://example.test/odata/"]];

        for (var i = 0; i < [paths count]; i++)
        {
            var path = paths[i],
                got = await OISPairGET(service, path),
                answered = got !== null && typeof got === "object";

            [self assertTrue:answered message:store + @": " + path + @" answered " + got];

            if (!answered)
                continue;

            // ETags are the store's own; the rest is the same everywhere.
            var value = JSON.stringify(OISWithoutETags(got["value"]));

            if (expected.hasOwnProperty(path))
                [self assert:expected[path] equals:value message:store + @": " + path];
            else
                expected[path] = value;
        }
    }
}

// LATER: ODataService
- (async void)later_testExpansionsInTheStore
{
    await [self assertExpansions:[
        @"Categories?$expand=Products($select=ProductName)&$orderby=CategoryID",
        @"Categories?$expand=Products($filter=UnitPrice gt 15;$orderby=UnitPrice desc;$select=ProductName,UnitPrice)&$orderby=CategoryID",
        @"Categories?$expand=Products($filter=startswith(ProductName,'Ch');$top=1;$skip=1;$count=true;$select=ProductName)&$orderby=CategoryID",
        @"Categories?$expand=Products($search=chef;$select=ProductName)&$orderby=CategoryID",
        @"Categories?$expand=Products/$count&$orderby=CategoryID",
        @"Categories?$expand=Products($filter=length(ProductName) gt 5;$select=ProductName;$expand=Suppliers($select=CompanyName;$orderby=CompanyName))&$orderby=CategoryID",
        @"Categories?$filter=CategoryID eq 2&$expand=Products($orderby=ProductName desc;$select=ProductName)",
        @"Suppliers?$expand=Products($select=ProductName;$orderby=ProductID)&$orderby=SupplierID"
    ] contexts:[self catalogs]];
    await [self assertExpansions:[
        @"Employees?$expand=Reports($select=Name;$orderby=Name desc)&$orderby=Id",
        @"Employees?$expand=Reports($levels=max;$select=Name)&$orderby=Id",
        @"Employees?$filter=Id eq 1&$expand=Reports($filter=Name ne 'Cy';$expand=Reports($select=Name);$select=Name)"
    ] contexts:[self staffs]];
}

// $filter's logic is three-valued (URL conventions 5.1.1.1.7-9): a
// function of a null is null (5.1.1.4), as are a null Boolean, has of a
// null, and any or all over a null collection (5.1.1.15); not null is null,
// and null is left out. A comparison is never null: null eq a value is
// false, null ne a value true, null gt a value false (5.1.1.1.1-6), so its
// not keeps the row. Each with the rows the spec gives, in every store,
// and written back by the client to the same rows.
- (void)assertFilter:(CPString)filter entity:(CPString)entityName selects:(CPArray)ids contexts:(CPArray)contexts
{
    for (var c = 0; c < [contexts count]; c++)
    {
        var context = contexts[c],
            entity = [[[[context persistentStoreCoordinator] managedObjectModel] entitiesByName] objectForKey:entityName],
            store = [self storeOf:context],
            error = nil,
            read = [self read:filter entity:entity context:context error:@ref(error)];

        [self assert:ids equals:[self idsOf:entityName where:read in:context] message:store + @": " + filter + @" read as " + read + @" (" + error + @")"];
    }
}

- (void)testNotIsThreeValued
{
    // Products: QuantityPerUnit null for 3, 5, 7, 8; Discontinued null for 7,
    // true for 5 and 8; UnitPrice null for 8. "jars" in 4 and 6's.
    var catalogs = [self catalogs],
        products = @{
            @"not contains(QuantityPerUnit,'jars')": [1, 2, 9],
            @"not Discontinued": [1, 2, 3, 4, 6, 9],
            @"not (contains(QuantityPerUnit,'jars') or Discontinued)": [1, 2, 9],
            @"not (contains(QuantityPerUnit,'jars') and UnitPrice gt 20)": [1, 2, 3, 7, 8, 9],
            @"not not contains(QuantityPerUnit,'jars')": [4, 6],
            @"contains(QuantityPerUnit,'jars') or not contains(QuantityPerUnit,'jars')": [1, 2, 4, 6, 9],
            @"not startswith(QuantityPerUnit,'1') and not endswith(QuantityPerUnit,'jars')": [2, 9],
            // Comparisons are two-valued: their not keeps the null rows.
            @"not (UnitPrice gt 20)": [1, 2, 3, 7, 8, 9],
            @"not (QuantityPerUnit eq '48 - 6 oz jars')": [1, 2, 3, 5, 6, 7, 8, 9],
            @"QuantityPerUnit ne '48 - 6 oz jars'": [1, 2, 3, 5, 6, 7, 8, 9],
            @"not (Discontinued eq true)": [1, 2, 3, 4, 6, 7, 9]
        },
        filters = [products allKeys];

    for (var i = 0; i < [filters count]; i++)
        [self assertFilter:filters[i] entity:@"Product" selects:[products objectForKey:filters[i]] contexts:catalogs];

    // Categories: Beverages' products 1, 2, 7 (7's QuantityPerUnit null),
    // Condiments' 3, 4, 5, 9 (3 and 5's null), Produce none.
    var categories = @{
            @"not Products/any(p:contains(p/QuantityPerUnit,'ml'))": [3],
            @"Products/any(p:not contains(p/QuantityPerUnit,'ml'))": [1, 2],
            @"not Products/all(p:contains(p/QuantityPerUnit,'jars'))": [1, 2],
            @"Products/all(p:not contains(p/QuantityPerUnit,'ml'))": [3]
        };

    filters = [categories allKeys];

    for (var i = 0; i < [filters count]; i++)
        [self assertFilter:filters[i] entity:@"Category" selects:[categories objectForKey:filters[i]] contexts:catalogs];

    // Staff: Ann (1) has no manager, so Manager/Reports is null for her; Cy
    // and Di are no Managers, so the cast is null for them.
    var staffs = [self staffs],
        employees = @{
            @"not Manager/Reports/any()": [],
            @"not Manager/Reports/any(r:r/Name eq 'Cy')": [2],
            @"not Manager/Reports/all(r:r/Name eq 'Cy')": [2, 3, 4],
            @"not (Default.Manager/Budget gt 1000)": [2, 3, 4],
            @"not (Default.Manager/Budget eq 800)": [1, 3, 4]
        };

    filters = [employees allKeys];

    for (var i = 0; i < [filters count]; i++)
        [self assertFilter:filters[i] entity:@"Employee" selects:[employees objectForKey:filters[i]] contexts:staffs];

    // And each written back by the client, to the same rows.
    [self assertServiceFilters:[products allKeys] clientCannotWrite:@{} entity:@"Product" contexts:catalogs];
    [self assertServiceFilters:[categories allKeys] clientCannotWrite:@{} entity:@"Category" contexts:catalogs];
    [self assertServiceFilters:[employees allKeys] clientCannotWrite:@{} entity:@"Employee" contexts:staffs];

    // Core Data's NOT is two-valued: NOT of a function of nil is true. The
    // client writes it so that the service, three-valued, selects the same.
    [self assertClientPredicates:[
        @"NOT (quantityPerUnit CONTAINS 'jars')", @"NOT (quantityPerUnit BEGINSWITH '1' OR discontinued == YES)",
        @"NOT (quantityPerUnit ENDSWITH 'jars' AND unitPrice > 20)", @"NOT NOT (quantityPerUnit CONTAINS 'oz')",
        @"NOT (quantityPerUnit CONTAINS[c] 'JARS')",
        @"NOT (SUBQUERY(suppliers, $s, NOT ($s.city CONTAINS 'o')).@count > 0)"
    ] entity:@"Product" contexts:catalogs];
    // Through a nil to-one the stores differ (Apple's count nil, FreeCoreData
    // 0, and ANY raises on one of them), so the members' nulls are what is
    // asked here; the to-one's are in the service's filters above.
    [self assertClientPredicates:[
        @"NOT (ANY products.quantityPerUnit CONTAINS 'ml')",
        @"SUBQUERY(products, $p, $p.quantityPerUnit CONTAINS 'ml').@count == 0",
        @"SUBQUERY(products, $p, NOT ($p.quantityPerUnit CONTAINS 'jars')).@count == 0",
        @"NOT (SUBQUERY(products, $p, $p.quantityPerUnit ENDSWITH 'jars').@count > 0)"
    ] entity:@"Category" contexts:catalogs];
}

- (void)testTypesAndDates
{
    [self assertServiceFilters:[
        @"Name eq 'Ann'",
        @"Manager/Name eq 'Ann'",
        @"Reports/any(r:r/Name eq 'Cy')",
        // Through a to-one that may be null (Ann has no manager): null there.
        @"Manager/Reports/any()", @"Manager/Reports/any(r:r/Name eq 'Cy')", @"not Manager/Reports/any()",
        @"Manager/Reports/$count gt 1", @"Manager/Reports/$count eq 0", @"Manager/Reports/all(r:r/Name eq 'Cy')",
        @"isof(Default.Manager)", @"not isof(Default.Manager)", @"isof(Manager,Default.Manager)",
        @"Default.Manager/Budget gt 1000", @"Default.Manager/Budget eq null", @"Manager/Default.Manager/Budget lt 1000",
        @"Reports/any(r:isof(r,Default.Manager))", @"Reports/Default.Manager/any(m:m/Budget lt 1000)",
        @"year(Hired) eq 2025", @"year(Hired) ne 2025", @"date(Hired) eq 2024-12-31",
        @"year(Hired) in (2019,2025)", @"year(Hired) lt 2024",
        // A range in each year (month) or month (day) the dates span.
        // (hour() over these six years would be more ranges than a store takes.)
        @"month(Hired) eq 12", @"month(Hired) ne 6", @"month(Hired) ge 6", @"day(Hired) eq 1"
    ] clientCannotWrite:@{} entity:@"Employee" contexts:[self staffs]];

    var staffs = [self staffs];

    for (var c = 0; c < [staffs count]; c++)
    {
        var context = staffs[c],
            entity = [[[[context persistentStoreCoordinator] managedObjectModel] entitiesByName] objectForKey:@"Employee"],
            error = nil,
            read = [self read:@"Manager/Reports/any()" entity:entity context:context error:@ref(error)];

        [self assert:[2, 3, 4] equals:[self idsOf:@"Employee" where:read in:context] message:[read description]];
        // Ann's Manager/Reports is null (5.1.1.15): no comparison of it, nor
        // all, holds, so she is left out.
        read = [self read:@"Manager/Reports/all(r:r/Name eq 'Cy')" entity:entity context:context error:@ref(error)];
        [self assert:[] equals:[self idsOf:@"Employee" where:read in:context] message:[read description]];
        read = [self read:@"Manager/Reports/$count eq 0" entity:entity context:context error:@ref(error)];
        [self assert:[] equals:[self idsOf:@"Employee" where:read in:context] message:[read description]];
        read = [self read:@"Manager/Reports/$count gt 1" entity:entity context:context error:@ref(error)];
        [self assert:[3, 4] equals:[self idsOf:@"Employee" where:read in:context] message:[read description]];
        // not null is null (5.1.1.1.9): she is left out of its not too.
        read = [self read:@"not Manager/Reports/any()" entity:entity context:context error:@ref(error)];
        [self assert:[] equals:[self idsOf:@"Employee" where:read in:context] message:[read description]];
    }

    var entities = [OISStaffModel() entitiesByName],
        employee = [entities objectForKey:@"Employee"],
        manager = [entities objectForKey:@"Manager"];

    [self assertClientPredicates:[
        [CPPredicate predicateWithFormat:@"entity == %@", manager],
        [CPPredicate predicateWithFormat:@"entity == %@", employee],
        [CPPredicate predicateWithFormat:@"entity != %@", employee],
        [CPPredicate predicateWithFormat:@"entity IN %@", [employee, manager]],
        [CPPredicate predicateWithFormat:@"manager.entity == %@", manager],
        [CPPredicate predicateWithFormat:@"entity == %@ AND budget > 1000", manager],
        [CPPredicate predicateWithFormat:@"SUBQUERY(reports, $r, $r.entity == %@).@count > 0", manager]
    ] entity:@"Employee" contexts:[self staffs]];
}

// PORT: ODataKit compares each store with the in-memory one, and its
// service's tests ask for rows. Here there is one store and no service,
// so a predicate that selects the wrong rows would select them on both
// sides of every comparison above: these say which rows a $filter the
// builder reads selects (the catalog's and the staff's, as -catalogIn:
// and -staffIn: make them).
- (void)testWhatTheServiceReadsSelects
{
    var catalogs = [self catalogs],
        products = @{
            @"UnitPrice eq 18": [1],
            @"UnitPrice gt 20 and Discontinued eq false": [4, 6],
            @"UnitPrice eq null": [8],
            @"tolower(ProductName) eq 'chai'": [1],
            @"contains(tolower(ProductName),'chai')": [1, 7],
            @"tolower(ProductName) eq toupper(ProductName)": [],
            @"ProductID in (1,3,5)": [1, 3, 5],
            @"UnitPrice in (18,19.0,4.5)": [1, 2, 7],
            @"UnitPrice add 1 gt 20": [4, 5, 6],
            @"UnitPrice mul 2 lt 30": [3, 7],
            @"ProductID mod 2 eq 0": [2, 4, 6, 8],
            @"-ProductID lt -7": [8, 9],
            @"ProductID lt 2.5": [1, 2],
            @"ProductID eq 2.5": [],
            @"Category/CategoryName eq 'Beverages'": [1, 2, 7],
            @"Category eq null": [6, 8],
            @"Suppliers/any(s:s/City eq 'London')": [1, 2, 3, 6],
            @"Suppliers/all(s:s/Country eq 'UK')": [1, 2, 3, 7, 8],
            @"Suppliers/any()": [1, 2, 3, 4, 5, 6, 9],
            @"Suppliers/$count gt 1": [6],
            @"Suppliers/$count($filter=City eq 'Tokyo') eq 1": [6, 9],
            @"Discontinued": [5, 8],
            @"floor(UnitPrice) eq 21": [5],
            @"round(UnitPrice) gt 19": [4, 5, 6],
            @"round(UnitPrice) eq 5": [7],
            @"ceiling(UnitPrice) le 19": [1, 2, 3, 7, 9],
            @"floor(ProductID) eq 2": [2],
            @"matchesPattern(ProductName,'^Ch')": [1, 2, 4, 5],
            @"not matchesPattern(QuantityPerUnit,'jars')": [1, 2, 9],
            @"length(ProductName) gt 10": [3, 4, 5],
            @"length(QuantityPerUnit) le 16": [4, 6, 9],
            @"length(ProductName) ne 4": [2, 3, 4, 5, 6, 7, 8, 9],
            @"concat(ProductName,' tea') eq 'Chai tea'": [1],
            @"concat('The ',ProductName) eq 'The Ikura'": [6],
            @"substring(ProductName,1) eq 'hai'": [1],
            @"substring(ProductName,0,4) eq 'Chef'": [4, 5],
            @"substring(ProductName,1,2) ne 'ha'": [3, 4, 5, 6, 8, 9],
            @"substring(ProductName,20) eq ''": [1, 2, 3, 6, 7, 8, 9],
            @"trim(ProductName) eq 'Pavlova'": [9],
            @"trim(QuantityPerUnit) ne '48 - 6 oz jars'": [1, 2, 3, 5, 6, 7, 8, 9],
            @"indexof(ProductName,'a') eq 2": [1, 2, 7, 9],
            @"indexof(ProductName,'Anton') ge 5": [4, 5],
            @"indexof(ProductName,'z') eq -1": [1, 2, 3, 4, 5, 6, 7, 8, 9],
            @"indexof(QuantityPerUnit,'oz') lt 10": [1, 2, 4, 6, 9]
        },
        filters = [products allKeys];

    for (var i = 0; i < [filters count]; i++)
        [self assertFilter:filters[i] entity:@"Product" selects:[products objectForKey:filters[i]] contexts:catalogs];

    // Beverages' prices 18, 19 and 4.5; Condiments' 10, 22, 21.35 and
    // 17.45; Produce has no products.
    var categories = @{
            @"Products/aggregate($count) gt 2": [1, 2],
            @"Products/aggregate(UnitPrice with sum) gt 41": [1, 2],
            @"Products/aggregate(UnitPrice with sum) gt 42": [2],
            @"Products/aggregate(UnitPrice with average) lt 15": [1],
            @"Products/aggregate(UnitPrice with max) ge 22": [2],
            @"Products/aggregate(UnitPrice with min) le 5": [1],
            @"Products/aggregate(UnitPrice with max) gt Products/aggregate(UnitPrice with min)": [1, 2]
        };

    filters = [categories allKeys];

    for (var i = 0; i < [filters count]; i++)
        [self assertFilter:filters[i] entity:@"Category" selects:[categories objectForKey:filters[i]] contexts:catalogs];

    // Ann (1) and Bob (2) are Managers, Bob Ann's report, Cy (3) and Di (4)
    // Bob's; hired 2019-06-01, 2024-12-31, 2025-01-01, and Di never.
    var employees = @{
            @"Manager/Name eq 'Ann'": [2],
            @"Reports/any(r:r/Name eq 'Cy')": [2],
            @"isof(Default.Manager)": [1, 2],
            @"not isof(Default.Manager)": [3, 4],
            @"isof(Manager,Default.Manager)": [2, 3, 4],
            @"Default.Manager/Budget gt 1000": [1],
            @"Default.Manager/Budget eq null": [3, 4],
            @"Manager/Default.Manager/Budget lt 1000": [3, 4],
            @"Reports/any(r:isof(r,Default.Manager))": [1],
            @"Reports/Default.Manager/any(m:m/Budget lt 1000)": [1],
            @"Reports/Default.Manager/$count eq 1": [1],
            @"year(Hired) eq 2025": [3],
            @"year(Hired) ne 2025": [1, 2, 4],
            @"date(Hired) eq 2024-12-31": [2],
            @"year(Hired) in (2019,2025)": [1, 3],
            @"year(Hired) lt 2024": [1],
            @"month(Hired) eq 12": [2],
            @"month(Hired) ne 6": [2, 3, 4],
            @"month(Hired) ge 6": [1, 2],
            @"day(Hired) eq 1": [1, 3],
            @"day(Hired) eq 31": [2],
            @"Hired lt now()": [1, 2, 3]
        },
        staffs = [self staffs];

    filters = [employees allKeys];

    for (var i = 0; i < [filters count]; i++)
        [self assertFilter:filters[i] entity:@"Employee" selects:[employees objectForKey:filters[i]] contexts:staffs];

    // What has no predicate is refused with the status a service answers.
    var employee = [[OISStaffModel() entitiesByName] objectForKey:@"Employee"],
        refused = @{
            @"Nothing eq 1": 400,
            @"Reports eq 1": 400,
            @"hour(Hired) eq 9": 501,     // more hours in six years than a store takes ranges
            @"time(Hired) eq 09:00:00": 501,
            @"Default.Nobody/Budget gt 1": 400
        };

    filters = [refused allKeys];

    for (var i = 0; i < [filters count]; i++)
    {
        var error = nil,
            read = [self read:filters[i] entity:employee context:staffs[0] error:@ref(error)];

        [self assertNull:read message:filters[i]];
        [self assert:ODataServiceErrorDomain equals:[error domain] message:filters[i]];
        [self assert:[refused objectForKey:filters[i]] equals:[error code] message:filters[i] + @": " + [error localizedDescription]];
    }
}

// $orderby as sort descriptors, and a path of wire names as a key path.
// PORT: ODataKit's service tests ask these of a service; here of the
// builder itself.
- (void)testOrderingsAndKeyPaths
{
    var model = OISCatalogModel(),
        product = [[model entitiesByName] objectForKey:@"Product"],
        builder = [self builderForModel:model],
        error = nil,
        price = [ODataExpression expressionWithString:@"UnitPrice" error:@ref(error)],
        category = [ODataExpression expressionWithString:@"Category/CategoryName" error:@ref(error)],
        twice = [ODataExpression expressionWithString:@"ProductID mul -1" error:@ref(error)],
        descriptors = [builder sortDescriptorsForOrderBy:[[ODataOrderItem itemWithExpression:category descending:NO],
                                                          [ODataOrderItem itemWithExpression:price descending:YES]]
                                                  entity:product error:@ref(error)];

    [self assert:2 equals:[descriptors count] message:[error description]];
    [self assert:@"category.name" equals:[descriptors[0] key]];
    [self assertTrue:[descriptors[0] ascending]];
    [self assert:@"unitPrice" equals:[descriptors[1] key]];
    [self assertFalse:[descriptors[1] ascending]];

    // A value that is no key path is no ordering a store does...
    [self assertNull:[builder sortDescriptorsForOrderBy:[[ODataOrderItem itemWithExpression:twice descending:NO]] entity:product error:@ref(error)]];
    [self assert:501 equals:[error code]];

    // ...and is sorted in memory, by each object's value.
    var inMemory = NO;

    descriptors = [builder sortDescriptorsForOrderBy:[[ODataOrderItem itemWithExpression:twice descending:NO]] entity:product
                                            computed:nil inMemory:@ref(inMemory) error:@ref(error)];
    [self assertTrue:inMemory];

    var context = [self catalogs][0],
        fetch = [CPFetchRequest fetchRequestWithEntityName:@"Product"],
        sorted = [[context executeFetchRequest:fetch error:@ref(error)] sortedArrayUsingDescriptors:descriptors];

    [self assert:[9, 8, 7, 6, 5, 4, 3, 2, 1] equals:[sorted valueForKey:@"id"]];

    var property = nil;

    [self assert:@"category.name" equals:[builder keyPathForPath:[@"Category", @"CategoryName"] entity:product property:@ref(property) error:@ref(error)]];
    [self assert:@"name" equals:[property name]];
    [self assertNull:[builder keyPathForPath:[@"Suppliers", @"City"] entity:product property:nil error:@ref(error)]];
    [self assert:400 equals:[error code]];
}

// Notes' rows, as a client or ODataSync sends them.
- (CPArray)noteRows
{
    var none = [CPNull null];

    return [
        @{ @"NoteID": 1, @"Title": @"one", @"Tags": [@"a", @"b"], @"Scores": [1, 2, 3], @"Ratios": [0.5], @"Flags": [YES],
           @"Dates": [@"2024-01-01T00:00:00Z"] },
        @{ @"NoteID": 2, @"Title": @"two", @"Tags": [@"b"], @"Scores": [10], @"Ratios": [1.5, 2.5], @"Flags": [NO, NO],
           @"Dates": [@"2025-06-01T12:00:00Z", @"2026-01-01T00:00:00Z"] },
        @{ @"NoteID": 3, @"Title": @"three", @"Tags": [], @"Scores": [], @"Ratios": [], @"Flags": [], @"Dates": [] },
        @{ @"NoteID": 4, @"Title": @"four" },
        @{ @"NoteID": 5, @"Title": @"five", @"Tags": [@"c", @"a"], @"Scores": [3, 30] },
        @{ @"NoteID": 6, @"Title": @"six", @"Tags": [none, @"abc"], @"Scores": [none], @"Ratios": [none, 9.5], @"Flags": [YES, none],
           @"Dates": [none, @"2020-01-01T00:00:00Z"] },
    ];
}

// A context of the rows, decoded by the mapper's coder as a service would.
- (CPManagedObjectContext)notesIn:(CPManagedObjectModel)model
{
    var note = [[model entitiesByName] objectForKey:@"Note"],
        coder = [_mapper values],
        rows = [self noteRows],
        context = [self contextForModel:model storeType:CPInMemoryStoreType];

    for (var r = 0; r < [rows count]; r++)
    {
        var row = rows[r],
            object = [CPEntityDescription insertNewObjectForEntityForName:@"Note" inManagedObjectContext:context],
            keys = [row allKeys];

        for (var k = 0; k < [keys count]; k++)
        {
            var attribute = [_mapper propertyForWireName:keys[k] entity:note],
                value = [coder coreDataValueForJSON:[row objectForKey:keys[k]] attribute:attribute];

            [self assertNotNull:value message:keys[k]];
            [object setValue:value forKey:[attribute name]];
        }
    }

    var error = nil;

    [self assertTrue:[context save:@ref(error)] message:[error description]];

    return context;
}

// An attribute's collection of values (a Transformable holding an array),
// in every store: written and read through the service as an array, and
// asked with any, all and $count. A store that keeps the elements where it
// can ask them, and says it does, answers; over any other the service gives
// the same answer, over the rows the rest of the filter allows.
// LATER: ODataService, which writes, reads, pages and plans the rows here
// (testCollectionsOfValuesInTheBuilder asks the builder the same).
- (void)later_testCollectionsOfValuesInEveryStore
{
}

// PORT: ODataKit's testCollectionsOfValuesInEveryStore asks a service;
// here the builder, as the service does: the rows decoded by the mapper's
// coder, the filter built for memory and evaluated over every row; of the
// marked model, the filter's form for a store selects the same.
- (void)testCollectionsOfValuesInTheBuilder
{
    var expected = @{
            @"Tags/any(t:t eq 'a')": [1, 5],
            @"not Tags/any(t:t eq 'a')": [2, 3, 4, 6],
            @"Tags/any(t:t eq 'b') and Title ne 'two'": [1],
            @"Tags/any(t:t eq 'b') or Title eq 'four'": [1, 2, 4],
            @"Tags/any()": [1, 2, 5, 6],
            @"not Tags/any()": [3, 4],
            @"Tags/all(t:t ne 'b')": [3, 4, 5, 6],
            @"Tags/any(t:t ne 'b')": [1, 5, 6],
            @"Tags/all(t:t eq 'b')": [2, 3, 4],
            @"not Tags/all(t:t eq 'b')": [1, 5, 6],
            @"Tags/any(t:startswith(t,'ab'))": [6],
            @"Tags/any(t:tolower(t) eq 'a')": [1, 5],
            @"Tags/any(t:t in ('c','abc'))": [5, 6],
            @"Tags/all(t:t in ('a','b'))": [1, 2, 3, 4],
            @"Tags/any(t:t eq null)": [6],
            @"Tags/all(t:t ne null)": [1, 2, 3, 4, 5],
            @"Tags/$count eq 2": [1, 5, 6],
            @"Tags/$count lt 2": [2, 3, 4],
            @"not (Tags/$count ge 1)": [3, 4],
            @"Tags/$count($filter=$this eq 'a' or $this eq 'b') eq 2": [1],
            @"Scores/any(s:s gt 5)": [2, 5],
            @"Scores/all(s:s lt 5)": [1, 3, 4],
            @"Scores/all(s:s ge 1 and s le 10)": [1, 2, 3, 4],
            @"Scores/any(s:not (s ge 5))": [1, 5, 6],
            @"Ratios/any(r:r ge 2.5)": [2, 6],
            @"Ratios/all(r:r lt 5)": [1, 2, 3, 4, 5],
            @"Flags/any(f:f eq true)": [1, 6],
            @"Flags/any(f:f eq false)": [2],
            @"Flags/all(f:f eq true)": [1, 3, 4, 5],
            @"Dates/any(d:d gt 2025-01-01T00:00:00Z)": [2],
            @"Dates/all(d:d gt 2023-01-01T00:00:00Z)": [1, 2, 3, 4, 5],
        },
        filters = [expected allKeys],
        rows = [self noteRows];

    for (var m = 0; m < 2; m++)
    {
        var marked = m == 1,
            how = marked ? @"marked" : @"not marked",
            model = OISPairNotesModel(marked),
            note = [[model entitiesByName] objectForKey:@"Note"],
            builder = [self builderForModel:model],
            coder = [_mapper values],
            context = [self notesIn:model],
            error = nil,
            all = [context executeFetchRequest:[CPFetchRequest fetchRequestWithEntityName:@"Note"] error:@ref(error)];

        for (var i = 0; i < [filters count]; i++)
        {
            var filter = filters[i],
                expression = [ODataExpression expressionWithString:filter error:@ref(error)];

            [self assertNotNull:expression message:how + @": " + filter + @": " + error];
            [self assertTrue:[builder expressionIsForMemory:expression entity:note aliases:nil computed:nil] message:how + @": " + filter];

            var predicate = [builder predicateForExpression:expression entity:note aliases:nil error:@ref(error)];

            [self assertNotNull:predicate message:how + @": " + filter + @": " + error];

            var selected = [[[all filteredArrayUsingPredicate:predicate] valueForKey:@"id"] sortedArrayUsingSelector:@selector(compare:)];

            [self assert:[expected objectForKey:filter] equals:selected message:how + @": " + filter + @" read as " + predicate];

            if (!marked)
                continue;

            var form = [ODataStorePredicate storePredicateForPredicate:predicate entity:note];

            [self assertNotNull:form message:filter + @" has no form for a store: " + predicate];
            [self assert:[expected objectForKey:filter] equals:[[[all filteredArrayUsingPredicate:form] valueForKey:@"id"] sortedArrayUsingSelector:@selector(compare:)]
                 message:filter + @" as " + form];
        }

        // As they were written.
        var two = [[all filteredArrayUsingPredicate:[CPPredicate predicateWithFormat:@"id == 2"]] firstObject],
            lists = [@"Tags", @"Scores", @"Ratios", @"Flags", @"Dates"];

        for (var i = 0; i < [lists count]; i++)
        {
            var attribute = [_mapper propertyForWireName:lists[i] entity:note];

            [self assert:[rows[1] objectForKey:lists[i]] equals:[coder JSONForCoreDataValue:[two valueForKey:[attribute name]] attribute:attribute] message:lists[i]];
        }

        // What reads no collection of values is the store's.
        var title = [ODataExpression expressionWithString:@"Title eq 'one'" error:@ref(error)];

        [self assertFalse:[builder expressionIsForMemory:title entity:note aliases:nil computed:nil]];
    }
}

@end
