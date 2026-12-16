/*
 * ODataPredicateTranslatorTest.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Tests/ODataPredicateTranslatorTests.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// CPPredicate → OData ABNF commonExpr. No network.
//
// Spec: OASIS OData Version 4.0 ABNF (eq / ne / gt / ge / lt / le,
// andExpr / orExpr / notExpr, boolMethodCallExpr startswith/endswith/contains,
// tolower, inExpr). Protocol §11.2.5.1 System Query Option $filter.

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>
@import <CoreData/CoreData.j>

@import "../ODataKit/ODataError.j"
@import "../ODataKit/ODataExpression.j"
@import "../ODataKit/ODataPropertyMapper.j"
@import "../ODataKit/ODataRegex.j"
@import "../ODataKit/ODataPredicateTranslator.j"
@import "OISCatalogModel.j"

@implementation ODataPredicateTranslatorTest : OJTestCase
{
    ODataPredicateTranslator _translator;
}

- (void)setUp
{
    [super setUp];

    var mapper = [[ODataPropertyMapper alloc] init],
        product = OISCatalogEntity(@"Product");

    [self assertNotNull:product message:@"Catalog.momd at " + OISCatalogModelURL()];
    _translator = [[ODataPredicateTranslator alloc] initWithMapper:mapper entity:product];
}

// What the translator writes is OData a parser reads.
- (void)assertParses:(CPString)filter
{
    var error = nil;

    [self assertNotNull:[ODataExpression expressionWithString:filter || @"" error:@ref(error)] message:filter + @" does not parse: " + error];
}

- (void)assertPredicate:(CPString)format filter:(CPString)expected
{
    var error = nil,
        predicate = [CPPredicate predicateWithFormat:format],
        got = [_translator translatePredicate:predicate error:@ref(error)];

    [self assertNull:error message:format + @" → " + error];
    [self assert:expected equals:got message:@"predicate " + format];
    [self assertParses:got];
}

- (void)testComparisonOperatorsMatchABNF
{
    [self assertPredicate:@"unitPrice == 18" filter:@"UnitPrice eq 18"];
    [self assertPredicate:@"unitPrice != 18" filter:@"UnitPrice ne 18"];
    [self assertPredicate:@"unitPrice > 20" filter:@"UnitPrice gt 20"];
    [self assertPredicate:@"unitPrice >= 20" filter:@"UnitPrice ge 20"];
    [self assertPredicate:@"unitPrice < 10" filter:@"UnitPrice lt 10"];
    [self assertPredicate:@"unitPrice <= 10" filter:@"UnitPrice le 10"];
}

- (void)testBooleanAndNullLiterals
{
    [self assertPredicate:@"discontinued == NO" filter:@"Discontinued eq false"];
    [self assertPredicate:@"discontinued == YES" filter:@"Discontinued eq true"];
    [self assertPredicate:@"name == nil" filter:@"ProductName eq null"];
}

- (void)testStringLiteralEscapesQuote
{
    [self assertPredicate:@"name == \"O'Brien\"" filter:@"ProductName eq 'O''Brien'"];
}

- (void)testLogicalConnectives
{
    [self assertPredicate:@"unitPrice > 20 AND discontinued == NO"
                   filter:@"UnitPrice gt 20 and Discontinued eq false"];
    [self assertPredicate:@"unitPrice < 10 OR unitPrice > 100"
                   filter:@"UnitPrice lt 10 or UnitPrice gt 100"];
    [self assertPredicate:@"NOT discontinued == YES" filter:@"not (Discontinued eq true)"];
}

- (void)testCanonicalFunctions
{
    [self assertPredicate:@"name BEGINSWITH \"Ch\"" filter:@"startswith(ProductName, 'Ch')"];
    [self assertPredicate:@"name ENDSWITH \"e\"" filter:@"endswith(ProductName, 'e')"];
    [self assertPredicate:@"name CONTAINS \"lager\"" filter:@"contains(ProductName, 'lager')"];
}

- (void)testCaseInsensitiveUsesTolower
{
    [self assertPredicate:@"name BEGINSWITH[c] \"ch\""
                   filter:@"startswith(tolower(ProductName), tolower('ch'))"];
    [self assertPredicate:@"name CONTAINS[c] \"IPA\""
                   filter:@"contains(tolower(ProductName), tolower('IPA'))"];
}

// OData has no diacritic-insensitive comparison: [d] is refused, not dropped.
- (void)testDiacriticInsensitiveIsRefused
{
    var formats = [@"name ==[d] 'creme'", @"name BEGINSWITH[cd] 'cr'", @"ANY suppliers.city CONTAINS[d] 'o'"];

    for (var i = 0; i < [formats count]; i++)
    {
        var format = formats[i],
            error = nil;

        [self assertNull:[_translator translatePredicate:[CPPredicate predicateWithFormat:format] error:@ref(error)] message:format];
        [self assert:ODataIncrementalStoreErrorUnsupportedPredicate equals:[error code] message:format];
    }
}

- (void)testInAndBetween
{
    // 4.0 has no `in`: Northwind answers it with 400, TripPin with 500.
    [self assertPredicate:@"name IN {\"Chai\", \"Chang\"}"
                   filter:@"ProductName eq 'Chai' or ProductName eq 'Chang'"];
    [self assertPredicate:@"name IN %@" filter:@"ProductName eq 'Chai'" arguments:[[@"Chai"]]];
    [self assertPredicate:@"name IN %@" filter:@"false" arguments:[[]]];
    [_translator setVersion:@"4.01"];
    [self assertPredicate:@"name IN {\"Chai\", \"Chang\"}"
                   filter:@"ProductName in ('Chai','Chang')"];
    [_translator setVersion:@"4.0"];
    // gnustep-base's parser rewrites BETWEEN as >= AND <= before the
    // translator sees it; the tree, and so the filter, is the same.
    [self assertPredicate:@"unitPrice BETWEEN {10, 20}" filter:@"UnitPrice ge 10 and UnitPrice le 20"];
}

- (void)assertPredicate:(CPString)format filter:(CPString)expected arguments:(CPArray)args
{
    var error = nil,
        got = [_translator translatePredicate:[CPPredicate predicateWithFormat:format argumentArray:args] error:@ref(error)];

    [self assertNull:error message:format + @" → " + error];
    [self assert:expected equals:got message:@"predicate " + format];
    [self assertParses:got];
}

// PORT: MATCHES is a RegExp with the flag s here (ODataRegex.j), so its "."
// is any one character and its \d and \w are OData's; ICU's own syntax is
// no pattern, or is refused.
- (void)testPatternsAreMatchesPatternIn401
{
    [_translator setVersion:@"4.01"];

    // A wildcard is any character, a line terminator too, and \r\n as one.
    var any = @"(?:\\r\\n|\\r(?!\\n)|[^\\r])";

    [self assertPredicate:@"name LIKE %@" filter:[CPString stringWithFormat:@"matchesPattern(ProductName, '^Ch%@*a%@$')", any, any] arguments:[@"Ch*a?"]];
    [self assertPredicate:@"name LIKE[c] %@" filter:[CPString stringWithFormat:@"matchesPattern(tolower(ProductName), '^o''b\\.%@*$')", any] arguments:[@"O'B.*"]];
    [self assertPredicate:@"name MATCHES %@" filter:@"matchesPattern(ProductName, '^C[a-z]+$')" arguments:[@"C[a-z]+"]];
    [self assertPredicate:@"name MATCHES %@" filter:@"matchesPattern(ProductName, '^C[\\s\\S]\\.(?:x|y)$')" arguments:[@"^C.\\.(?:x|y)$"]];
    [self assertPredicate:@"name MATCHES %@" filter:@"matchesPattern(ProductName, '^\\d+\\w$')" arguments:[@"\\d+\\w"]];

    var error = nil;

    [self assertNull:[_translator translatePredicate:[CPPredicate predicateWithFormat:@"name MATCHES[c] 'c.*'"] error:@ref(error)]];
    [self assert:ODataIncrementalStoreErrorUnsupportedPredicate equals:[error code]];

    // What a RegExp and the tree say differently is refused, not guessed:
    // back references, ICU's \A, and what is no RegExp at all.
    var refusals = [@"(a)\\1", @"\\AC.*", @"(?i)chai", @"C++"];

    for (var i = 0; i < [refusals count]; i++)
    {
        var pattern = refusals[i];

        error = nil;

        var refused = [CPPredicate predicateWithFormat:@"name MATCHES %@", pattern],
            written = [_translator translatePredicate:refused error:@ref(error)];

        [self assertNull:written message:pattern];
        [self assert:ODataIncrementalStoreErrorUnsupportedPredicate equals:[error code] message:pattern];
    }
}

- (void)assertPredicate:(CPString)format on:(CPString)entityName filter:(CPString)expected
{
    var t = [[ODataPredicateTranslator alloc] initWithMapper:[[ODataPropertyMapper alloc] init]
                                                      entity:OISCatalogEntity(entityName)],
        error = nil,
        got = [t translatePredicate:[CPPredicate predicateWithFormat:format] error:@ref(error)];

    [self assertNull:error message:format + @" → " + error];
    [self assert:expected equals:got message:@"predicate " + format];
    [self assertParses:got];
}

- (void)testAnyAndAllBecomeLambdas
{
    [self assertPredicate:@"ANY products.unitPrice > 100" on:@"Category"
                   filter:@"Products/any(x0:x0/UnitPrice gt 100)"];
    [self assertPredicate:@"ALL products.discontinued == NO" on:@"Category"
                   filter:@"Products/all(x0:x0/Discontinued eq false)"];
    [self assertPredicate:@"ANY category.products.name == 'Chai'" on:@"Product"
                   filter:@"Category/Products/any(x0:x0/ProductName eq 'Chai')"];
}

- (void)testNestedToManyNestsLambdas
{
    [self assertPredicate:@"ANY products.suppliers.city == 'London'" on:@"Category"
                   filter:@"Products/any(x0:x0/Suppliers/any(x1:x1/City eq 'London'))"];
}

- (void)testAnyOverToOneIsTheValue
{
    [self assertPredicate:@"ANY category.name == 'Beverages'" on:@"Product"
                   filter:@"Category/CategoryName eq 'Beverages'"];
}

- (void)testTrueFalsePredicate
{
    [self assertPredicate:@"TRUEPREDICATE" filter:@"true"];
    [self assertPredicate:@"FALSEPREDICATE" filter:@"false"];
}

- (void)testNavigationPathUsesSlash
{
    var error = nil,
        predicate = [CPPredicate predicateWithFormat:@"category.name == %@", @"Beverages"],
        got = [_translator translatePredicate:predicate error:@ref(error)];

    [self assertNull:error];
    [self assert:@"Category/CategoryName eq 'Beverages'" equals:got];
}

- (void)testCaseInsensitiveEquality
{
    // ==[c] is tolower on both sides, not a plain eq that forgets the case.
    [self assertPredicate:@"name ==[c] 'Chai'" filter:@"tolower(ProductName) eq tolower('Chai')"];
    [self assertPredicate:@"name !=[c] 'Chai'" filter:@"tolower(ProductName) ne tolower('Chai')"];
}

- (void)testCountsAndLength
{
    [self assertPredicate:@"suppliers.@count > 1" filter:@"Suppliers/$count gt 1"];
    [self assertPredicate:@"SUBQUERY(suppliers, $s, $s.city == 'London').@count > 0"
                   filter:@"Suppliers/any(x0:x0/City eq 'London')"];
    [self assertPredicate:@"SUBQUERY(suppliers, $s, $s.city == 'London').@count == 0"
                   filter:@"not Suppliers/any(x0:x0/City eq 'London')"];
    [self assertPredicate:@"SUBQUERY(suppliers, $s, NOT ($s.country == 'UK')).@count == 0"
                   filter:@"Suppliers/all(x0:x0/Country eq 'UK')"];
    [self assertPredicate:@"name.length > 10" filter:@"length(ProductName) gt 10"];
    [self assertPredicate:@"unitPrice + 1 > 20" filter:@"UnitPrice add 1 gt 20"];
}

// An attribute holding a collection of values (its OData.type a
// Collection(...)): CONTAINS and IN ask whether some element is the value,
// as ANY does, so they are written as any(); of a string, CONTAINS is
// still contains().
- (void)testContainsAndInOfACollectionOfValuesAreAny
{
    var note = [[CPEntityDescription alloc] init];

    [note setName:@"Note"];
    [note setManagedObjectClassName:@"CPManagedObject"];
    [note setUserInfo:@{ ODataUserInfoEntitySet: @"Notes" }];

    var properties = [],
        types = @{ @"id": [CPInteger32AttributeType, @""], @"title": [CPStringAttributeType, @""],
                   @"tags": [CPTransformableAttributeType, @"Collection(Edm.String)"],
                   @"scores": [CPTransformableAttributeType, @"Collection(Edm.Int64)"],
                   @"dates": [CPTransformableAttributeType, @"Collection(Edm.DateTimeOffset)"] },
        names = [[types allKeys] sortedArrayUsingSelector:@selector(compare:)];

    for (var i = 0; i < [names count]; i++)
    {
        var name = names[i],
            attribute = [[CPAttributeDescription alloc] init];

        [attribute setName:name];
        [attribute setAttributeType:[types objectForKey:name][0]];

        if ([[types objectForKey:name][1] length])
            [attribute setUserInfo:@{ ODataUserInfoType: [types objectForKey:name][1] }];

        if (name === @"id")
            [attribute setUserInfo:@{ @"OData.key": @"YES" }];

        [properties addObject:attribute];
    }

    [note setProperties:properties];

    var model = [[CPManagedObjectModel alloc] init];

    [model setEntities:[note]];

    var translator = [[ODataPredicateTranslator alloc] initWithMapper:[[ODataPropertyMapper alloc] init] entity:note],
        expected = @{
            @"ANY tags == 'x'": @"Tags/any(x0:x0 eq 'x')",
            @"tags CONTAINS 'x'": @"Tags/any(x0:x0 eq 'x')",
            @"'x' IN tags": @"Tags/any(x0:x0 eq 'x')",
            @"tags CONTAINS[c] 'X'": @"Tags/any(x0:tolower(x0) eq tolower('X'))",
            @"NOT (tags CONTAINS 'x')": @"not Tags/any(x0:x0 eq 'x')",
            @"tags CONTAINS 'x' AND title == 'y'": @"Tags/any(x0:x0 eq 'x') and Title eq 'y'",
            @"scores CONTAINS 3": @"Scores/any(x0:x0 eq 3)",
            @"7 IN scores": @"Scores/any(x0:x0 eq 7)",
            @"ALL scores < 5": @"Scores/all(x0:x0 lt 5)",
            @"title CONTAINS 'x'": @"contains(Title, 'x')",
        },
        formats = [expected allKeys];

    for (var i = 0; i < [formats count]; i++)
    {
        var format = formats[i],
            error = nil,
            got = [translator translatePredicate:[CPPredicate predicateWithFormat:format] error:@ref(error)];

        [self assert:[expected objectForKey:format] equals:got message:format + @": " + error];
        [self assertParses:got];
    }

    // An element's literal is the collection's element type's.
    var error = nil,
        dated = [CPPredicate predicateWithFormat:@"dates CONTAINS %@", ODataDateFromString(@"2026-03-04T05:06:07Z")];

    [self assert:@"Dates/any(x0:x0 eq 2026-03-04T05:06:07Z)" equals:[translator translatePredicate:dated error:@ref(error)] message:[error description]];
}

// A model's name override that is no OData identifier: a problem of the
// model, and an error of the fetch that names it, not an exception.
- (void)testNameOverrideNoIdentifier
{
    var gadget = [[CPEntityDescription alloc] init];

    [gadget setName:@"Gadget"];
    [gadget setManagedObjectClassName:@"CPManagedObject"];
    [gadget setUserInfo:@{ ODataUserInfoEntitySet: @"Gadgets" }];

    var key = [[CPAttributeDescription alloc] init];

    [key setName:@"id"];
    [key setAttributeType:CPInteger32AttributeType];
    [key setUserInfo:@{ @"OData.key": @"YES" }];

    var price = [[CPAttributeDescription alloc] init];

    [price setName:@"price"];
    [price setAttributeType:CPDoubleAttributeType];
    [price setUserInfo:@{ ODataUserInfoProperty: @"Price eq 0 or true" }];
    [gadget setProperties:[key, price]];

    var model = [[CPManagedObjectModel alloc] init];

    [model setEntities:[gadget]];

    var mapper = [[ODataPropertyMapper alloc] init],
        problems = [mapper problemsWithModel:model];

    [self assert:1 equals:[problems count] message:[problems description]];
    [self assertTrue:[problems firstObject].indexOf(@"Gadget.price") != -1 message:[problems description]];

    var translator = [[ODataPredicateTranslator alloc] initWithMapper:mapper entity:gadget],
        error = nil;

    [self assertNull:[translator translatePredicate:[CPPredicate predicateWithFormat:@"price > 1"] error:@ref(error)]];
    [self assert:ODataIncrementalStoreErrorInvalidName equals:[error code]];
    [self assertTrue:[error localizedDescription].indexOf(@"Price eq 0 or true") != -1 message:[error description]];
    [self assert:@"Id eq 1" equals:[translator translatePredicate:[CPPredicate predicateWithFormat:@"id == 1"] error:nil]];
}

// A SUBQUERY's count against anything but nought: at 4.01, the members
// counted that pass, $count($filter=...); its variable's paths the
// member's, SELF $it. 4.0 has no such count.
- (void)testFilteredCount
{
    var error = nil,
        more = [CPPredicate predicateWithFormat:@"SUBQUERY(suppliers, $s, $s.city == 'London').@count > 1"];

    [self assertNull:[_translator translatePredicate:more error:@ref(error)]];
    [self assertTrue:[error localizedDescription].indexOf(@"4.01") != -1 message:[error description]];
    [_translator setVersion:@"4.01"];
    [self assertPredicate:@"SUBQUERY(suppliers, $s, $s.city == 'London').@count > 1"
                   filter:@"Suppliers/$count($filter=City eq 'London') gt 1"];
    [self assertPredicate:@"count:(SUBQUERY(suppliers, $s, $s.city == 'London' AND $s.country != 'UK')) == 2"
                   filter:@"Suppliers/$count($filter=City eq 'London' and Country ne 'UK') eq 2"];
    [self assertPredicate:@"2 <= SUBQUERY(suppliers, $s, $s.city == 'London').@count"
                   filter:@"Suppliers/$count($filter=City eq 'London') ge 2"];
    [self assertPredicate:@"SUBQUERY(suppliers, $s, $s == SELF).@count < 3"
                   filter:@"Suppliers/$count($filter=$this eq $it) lt 3"];
    // Some and none are any and not any still.
    [self assertPredicate:@"SUBQUERY(suppliers, $s, $s.city == 'London').@count > 0"
                   filter:@"Suppliers/any(x0:x0/City eq 'London')"];
    // A key path not through the variable is the outer object's: refused.
    error = nil;

    var outer = [CPPredicate predicateWithFormat:@"SUBQUERY(suppliers, $s, city == 'London').@count > 1"];

    [self assertNull:[_translator translatePredicate:outer error:@ref(error)]];
    [self assertTrue:[error localizedDescription].indexOf(@"$s.city") != -1 message:[error description]];
    [_translator setVersion:@"4.0"];
}

// A collection operator after a to-many relationship is Data
// Aggregation's aggregate(), where the service has it; else refused.
- (void)testCollectionOperatorsAreAggregates
{
    var categories = [[ODataPredicateTranslator alloc] initWithMapper:[[ODataPropertyMapper alloc] init]
                                                               entity:OISCatalogEntity(@"Category")],
        sum = [CPPredicate predicateWithFormat:@"products.@sum.unitPrice > 40"],
        error = nil;

    [self assertNull:[categories translatePredicate:sum error:@ref(error)]];
    [self assert:ODataIncrementalStoreErrorUnsupportedExpression equals:[error code]];
    [self assertTrue:[error localizedDescription].indexOf(@"ApplySupported") != -1 message:[error description]];

    [categories setWritesAggregates:YES];

    var cases = [
            [@"products.@sum.unitPrice > 40", @"Products/aggregate(UnitPrice with sum) gt 40"],
            [@"products.@avg.unitPrice < 20", @"Products/aggregate(UnitPrice with average) lt 20"],
            [@"products.@max.unitPrice >= products.@min.unitPrice", @"Products/aggregate(UnitPrice with max) ge Products/aggregate(UnitPrice with min)"],
            [@"products.@count > 2", @"Products/$count gt 2"]
        ];

    for (var i = 0; i < [cases count]; i++)
    {
        error = nil;

        var got = [categories translatePredicate:[CPPredicate predicateWithFormat:cases[i][0]] error:@ref(error)];

        [self assert:cases[i][1] equals:got message:cases[i][0] + @": " + error];
        [self assertParses:got];
    }

    error = nil;
    [self assertNull:[categories translatePredicate:[CPPredicate predicateWithFormat:@"products.@sum.suppliers > 1"] error:@ref(error)] message:@"not an attribute"];
    [self assertNotNull:error];
}

// geo.distance, of a point attribute and a point, in a comparison, in
// arithmetic and as what a fetch is sorted by.
- (void)testDistanceIsGeoDistance
{
    var place = [[CPEntityDescription alloc] init];

    [place setName:@"Place"];
    [place setManagedObjectClassName:@"CPManagedObject"];
    [place setUserInfo:@{ ODataUserInfoEntitySet: @"Places" }];

    var properties = [],
        types = @{ @"id": CPInteger32AttributeType, @"name": CPStringAttributeType,
                   @"location": CPTransformableAttributeType, @"home": CPTransformableAttributeType },
        names = [[types allKeys] sortedArrayUsingSelector:@selector(compare:)];

    for (var i = 0; i < [names count]; i++)
    {
        var name = names[i],
            attribute = [[CPAttributeDescription alloc] init];

        [attribute setName:name];
        [attribute setAttributeType:[types objectForKey:name]];

        if ([attribute attributeType] == CPTransformableAttributeType)
        {
            [attribute setValueTransformerName:ODataGeographyPointTransformerName];
            [attribute setUserInfo:@{ ODataUserInfoType: @"Edm.GeographyPoint" }];
        }

        if (name === @"id")
            [attribute setUserInfo:@{ @"OData.key": @"YES" }];

        [properties addObject:attribute];
    }

    [place setProperties:properties];

    var model = [[CPManagedObjectModel alloc] init];

    [model setEntities:[place]];

    var translator = [[ODataPredicateTranslator alloc] initWithMapper:[[ODataPropertyMapper alloc] init] entity:place],
        seattle = [ODataGeographyPoint pointWithLatitude:47.6062 longitude:-122.3321],
        distance = [ODataGeoDistanceExpression expressionForDistanceFromKeyPath:@"location" toPoint:seattle],
        written = @"geo.distance(Location, geography'SRID=4326;POINT(-122.3321 47.6062)')",
        error = nil;

    [self assert:written equals:[translator translateExpression:distance error:@ref(error)] message:[error description]];

    var near = [CPComparisonPredicate predicateWithLeftExpression:distance rightExpression:[CPExpression expressionForConstantValue:5000]
                                                         modifier:CPDirectPredicateModifier type:CPLessThanPredicateOperatorType options:0],
        got = [translator translatePredicate:near error:@ref(error)];

    [self assert:written + @" lt 5000" equals:got message:[error description]];
    [self assertParses:got];

    var named = [CPCompoundPredicate andPredicateWithSubpredicates:[near, [CPPredicate predicateWithFormat:@"name BEGINSWITH 'S'"]]];

    got = [translator translatePredicate:named error:@ref(error)];
    [self assert:written + @" lt 5000 and startswith(Name, 'S')" equals:got message:[error description]];
    [self assertParses:got];

    // Between two attributes; and in kilometres.
    var apart = [ODataGeoDistanceExpression expressionForDistanceFrom:[CPExpression expressionForKeyPath:@"location"]
                                                                   to:[CPExpression expressionForKeyPath:@"home"]];

    [self assert:@"geo.distance(Location, Home)" equals:[translator translateExpression:apart error:@ref(error)] message:[error description]];

    var kilometres = [CPExpression expressionForFunction:@"divide:by:" arguments:[distance, [CPExpression expressionForConstantValue:1000]]],
        far = [CPComparisonPredicate predicateWithLeftExpression:kilometres rightExpression:[CPExpression expressionForConstantValue:100]
                                                        modifier:CPDirectPredicateModifier type:CPGreaterThanPredicateOperatorType options:0];

    got = [translator translatePredicate:far error:@ref(error)];
    [self assert:written + @" div 1000 gt 100" equals:got message:[error description]];
    [self assertParses:got];

    // A point compared: written as its literal.
    got = [translator translatePredicate:[CPPredicate predicateWithFormat:@"location != nil"] error:@ref(error)];
    [self assert:@"Location ne null" equals:got message:[error description]];
}

- (void)testUnknownNamesAreErrorsNotGuesses
{
    var error = nil;

    [self assertNull:[_translator translatePredicate:[CPPredicate predicateWithFormat:@"colour == 'red'"] error:@ref(error)]];
    [self assertNotNull:error];
    error = nil;
    [self assertNull:[_translator translatePredicate:[CPPredicate predicateWithFormat:@"suppliers.city == 'London'"] error:@ref(error)]
             message:@"a collection needs ANY or ALL"];
    [self assertNotNull:error];
    error = nil;

    var notAnEntity = [CPPredicate predicateWithFormat:@"entity == %@", @"Product"],
        written = [_translator translatePredicate:notAnEntity error:@ref(error)];

    [self assertNull:written message:@"a type test compares with an entity"];
    [self assertNotNull:error];
}

- (void)testUnsupportedPredicateErrors
{
    var error = nil,
        predicate = [CPPredicate predicateWithFormat:@"name MATCHES %@", @".*"],
        got = [_translator translatePredicate:predicate error:@ref(error)];

    [self assertNull:got];
    [self assert:ODataIncrementalStoreErrorUnsupportedPredicate equals:[error code]];
}

@end
