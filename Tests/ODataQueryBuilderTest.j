/*
 * ODataQueryBuilderTest.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Tests/ODataQueryBuilderTests.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// CPFetchRequest → OData system query options. No network.
//
// Spec: OASIS OData 4.0 Protocol §11.2.5 System Query Options
// ($filter, $orderby, $top, $skip, $select, $expand) and §11.2.5.5 /$count.

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>
@import <CoreData/CoreData.j>

@import "../ODataKit/ODataError.j"
@import "../ODataKit/ODataExpression.j"
@import "../ODataKit/ODataPropertyMapper.j"
@import "../ODataKit/ODataResourceIdentifier.j"
@import "../ODataKit/ODataQueryBuilder.j"
@import "OISCatalogModel.j"

@implementation ODataQueryBuilderTest : OJTestCase
{
    ODataQueryBuilder _builder;
}

- (void)setUp
{
    [super setUp];

    var mapper = [[ODataPropertyMapper alloc] init];

    _builder = [[ODataQueryBuilder alloc] initWithMapper:mapper serviceRoot:OISTestServiceRoot()];
}

- (CPDictionary)queryFromURL:(CPURL)url
{
    // PORT: a CPURL has no -query: what follows the ? of its string.
    var out = [CPMutableDictionary dictionary],
        string = [url absoluteString],
        mark = string.indexOf("?"),
        query = mark == -1 ? @"" : string.substring(mark + 1);

    if (![query length])
        return out;

    var pairs = [query componentsSeparatedByString:@"&"];

    for (var i = 0; i < [pairs count]; i++)
    {
        var pair = pairs[i],
            eq = pair.indexOf("=");

        if (eq == -1)
            continue;

        var name = [pair substringToIndex:eq],
            value = [pair substringFromIndex:eq + 1];

        value = decodeURIComponent(value);
        [out setObject:[value stringByReplacingOccurrencesOfString:@"+" withString:@" "] forKey:name];
    }

    return out;
}

- (CPEntityDescription)productEntity
{
    var product = OISCatalogEntity(@"Product");

    [self assertNotNull:product message:@"Catalog.momd at " + OISCatalogModelURL()];

    return product;
}

// What the builder writes as it is (a resource path's names, query option
// names) is checked: a name OData does not allow there is the error, not
// part of a URL.
- (void)testNamesWrittenAreChecked
{
    var error = nil,
        bad = [[ODataResourceIdentifier alloc] initWithEntitySet:@"Products?$filter=true" keys:@{ @"ProductID": 1 }];

    [self assertNull:[_builder URLForIdentifier:bad error:@ref(error)]];
    [self assert:ODataIncrementalStoreErrorInvalidName equals:[error code] message:[error description]];
    error = nil;
    [self assertNull:[_builder URLForReadingIdentifier:bad entity:[self productEntity] error:@ref(error)]];
    [self assert:ODataIncrementalStoreErrorInvalidName equals:[error code] message:[error description]];

    var keys = [[ODataResourceIdentifier alloc] initWithEntitySet:@"Orders" keys:@{ @"A": 1, @"B) or (x": 2 }];

    error = nil;
    [self assertNull:[_builder URLForIdentifier:keys error:@ref(error)]];
    [self assertTrue:[error localizedDescription].indexOf(@"B) or (x") != -1 message:[error description]];

    var good = [[ODataResourceIdentifier alloc] initWithEntitySet:@"Products" keys:@{ @"ProductID": 1 }];

    [self assertNotNull:[_builder URLForIdentifier:good error:nil]];

    var options = [[ODataMutableQueryOptions alloc] init];

    [options setCustomOptions:@{ @"a=1&$filter": @"true" }];
    error = nil;
    [self assertNull:[_builder URLForPath:@"Products" options:options error:@ref(error)]];
    [self assert:ODataIncrementalStoreErrorInvalidName equals:[error code] message:[error description]];
}

- (void)testFilterOrderbyTop
{
    var fetch = [CPFetchRequest fetchRequestWithEntityName:@"Product"];

    [fetch setEntity:[self productEntity]];
    [fetch setPredicate:[CPPredicate predicateWithFormat:@"unitPrice > 20 AND discontinued == NO"]];
    [fetch setSortDescriptors:[[CPSortDescriptor sortDescriptorWithKey:@"name" ascending:YES]]];
    [fetch setFetchLimit:25];

    var error = nil,
        url = [_builder URLForFetch:fetch entity:[self productEntity] error:@ref(error)];

    [self assertNull:error];
    [self assert:@"/V4/Northwind.svc/Products" equals:[url path]];

    var q = [self queryFromURL:url];

    [self assert:@"UnitPrice gt 20 and Discontinued eq false" equals:[q objectForKey:@"$filter"]];
    [self assert:@"ProductName,ProductID" equals:[q objectForKey:@"$orderby"]];
    [self assert:@"25" equals:[q objectForKey:@"$top"]];
}

- (void)testOrderbyThroughRelationshipUsesSlash
{
    var fetch = [CPFetchRequest fetchRequestWithEntityName:@"Product"];

    [fetch setEntity:[self productEntity]];
    [fetch setSortDescriptors:[[CPSortDescriptor sortDescriptorWithKey:@"category.name" ascending:NO]]];

    var error = nil,
        url = [_builder URLForFetch:fetch entity:[self productEntity] error:@ref(error)];

    [self assertNull:error];
    [self assert:@"Category/CategoryName desc,ProductID" equals:[[self queryFromURL:url] objectForKey:@"$orderby"]];
}

- (void)testOrderbyDoesNotRepeatTheKey
{
    var fetch = [CPFetchRequest fetchRequestWithEntityName:@"Product"];

    [fetch setEntity:[self productEntity]];
    [fetch setSortDescriptors:[[CPSortDescriptor sortDescriptorWithKey:@"id" ascending:NO]]];

    var error = nil,
        url = [_builder URLForFetch:fetch entity:[self productEntity] error:@ref(error)];

    [self assert:@"ProductID desc" equals:[[self queryFromURL:url] objectForKey:@"$orderby"]];
}

- (void)testSkipAndExpand
{
    var fetch = [CPFetchRequest fetchRequestWithEntityName:@"Product"];

    [fetch setEntity:[self productEntity]];
    [fetch setFetchOffset:10];
    [fetch setRelationshipKeyPathsForPrefetching:[@"category"]];

    var error = nil,
        url = [_builder URLForFetch:fetch entity:[self productEntity] error:@ref(error)];

    [self assertNull:error];

    var q = [self queryFromURL:url];

    [self assert:@"10" equals:[q objectForKey:@"$skip"]];
    [self assert:@"Category" equals:[q objectForKey:@"$expand"]];
}

- (void)testNestedPrefetchIsNestedExpand
{
    var fetch = [CPFetchRequest fetchRequestWithEntityName:@"Product"];

    [fetch setEntity:[self productEntity]];
    [fetch setRelationshipKeyPathsForPrefetching:[@"suppliers.products", @"category", @"suppliers"]];

    var error = nil,
        url = [_builder URLForFetch:fetch entity:[self productEntity] error:@ref(error)];

    [self assertNull:error];
    // 4.0 has no paths in $expand: nested options, and one item per start;
    // each expanded row names its to-ones, as a fetched one does.
    [self assert:@"Suppliers($expand=Products($expand=Category($select=CategoryID))),Category" equals:[[self queryFromURL:url] objectForKey:@"$expand"]];

    var parse = nil;

    [self assertNotNull:[ODataQueryOptions optionsWithQuery:@{ @"$expand": [[self queryFromURL:url] objectForKey:@"$expand"] } error:@ref(parse)] message:[parse description]];
}

- (void)testCountPath
{
    var fetch = [CPFetchRequest fetchRequestWithEntityName:@"Product"];

    [fetch setEntity:[self productEntity]];
    [fetch setResultType:CPCountResultType];
    [fetch setPredicate:[CPPredicate predicateWithFormat:@"discontinued == NO"]];
    [fetch setSortDescriptors:[[CPSortDescriptor sortDescriptorWithKey:@"name" ascending:YES]]];
    [fetch setFetchLimit:5];

    var error = nil,
        url = [_builder URLForFetch:fetch entity:[self productEntity] error:@ref(error)];

    [self assertNull:error];
    [self assertTrue:[[url path] hasSuffix:@"/Products/$count"]];
    // $filter alone: TripPin answers 400 to $orderby on /$count.
    [self assert:@{ @"$filter": @"Discontinued eq false" } equals:[self queryFromURL:url]];
}

- (void)testSelectFromDictionaryResult
{
    var fetch = [CPFetchRequest fetchRequestWithEntityName:@"Product"];

    [fetch setEntity:[self productEntity]];
    [fetch setResultType:CPDictionaryResultType];
    [fetch setPropertiesToFetch:[@"name", @"unitPrice"]];

    var error = nil,
        url = [_builder URLForFetch:fetch entity:[self productEntity] error:@ref(error)];

    [self assertNull:error];
    [self assert:@"ProductName,UnitPrice" equals:[[self queryFromURL:url] objectForKey:@"$select"]];
}

- (void)testEntityByKeyAndNavigation
{
    var id1 = [[ODataResourceIdentifier alloc] initWithEntitySet:@"Products" keys:@{ @"ProductID": 1 }],
        error = nil,
        url = [_builder URLForIdentifier:id1 error:@ref(error)];

    [self assertNull:error];
    [self assertTrue:[[url path] hasSuffix:@"/Products(1)"]];

    var rel = [[[self productEntity] relationshipsByName] objectForKey:@"category"],
        nav = [_builder URLForIdentifier:id1 relationship:rel error:@ref(error)];

    [self assertTrue:[[nav path] hasSuffix:@"/Products(1)/Category"]];
}

@end
