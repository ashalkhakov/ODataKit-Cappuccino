/*
 * ODataStorePredicateTest.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Tests/ODataStorePredicateTests.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// A filter over a collection of values, or by a distance, in the forms
// FreeCoreData's SQL stores take (ODataStorePredicate): which they are, that
// they select what the predicate they stand for does, and what has none.
// That the stores take them, ODataPredicatePairTest shows over each store.

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>
@import <CoreData/CoreData.j>

@import "../ODataKit/ODataValue.j"
@import "../ODataKit/ODataExpression.j"
@import "../ODataKit/ODataPropertyMapper.j"
@import "../ODataKit/ODataPredicateBuilder.j"
@import "../ODataKit/ODataStorePredicate.j"

var OISAttributeNamed = function(/* CPString */ name, /* CPAttributeType */ type, /* CPString */ edm)
{
    var attribute = [[CPAttributeDescription alloc] init];

    [attribute setName:name];
    [attribute setAttributeType:type];
    [attribute setOptional:YES];

    if (edm)
        [attribute setUserInfo:@{ ODataUserInfoType: edm }];

    return attribute;
};

// A composite attribute of these elements, all Doubles. PORT: FreeCoreData
// for Cappuccino has one; ODataKit's is nil where its Core Data has none.
var OISCompositeNamed = function(/* CPString */ name, /* CPArray */ elements)
{
    var attribute = [[CPCompositeAttributeDescription alloc] init],
        parts = [];

    [attribute setName:name];
    [attribute setOptional:YES];
    [attribute setUserInfo:@{ ODataUserInfoType: @"Edm.GeographyPoint" }];

    for (var i = 0; i < [elements count]; i++)
        [parts addObject:OISAttributeNamed(elements[i], CPDoubleAttributeType, nil)];

    [attribute setElements:parts];

    return attribute;
};

@implementation ODataStorePredicateTest : OJTestCase
{
    CPEntityDescription   _note;
    ODataPredicateBuilder _builder;
}

- (void)setUp
{
    [super setUp];

    _note = [[CPEntityDescription alloc] init];
    [_note setName:@"Note"];
    [_note setManagedObjectClassName:@"CPManagedObject"];

    var properties = [
        OISAttributeNamed(@"title", CPStringAttributeType, nil), OISAttributeNamed(@"tags", CPTransformableAttributeType, @"Collection(Edm.String)"),
        OISAttributeNamed(@"scores", CPTransformableAttributeType, @"Collection(Edm.Int64)"),
        OISAttributeNamed(@"flags", CPTransformableAttributeType, @"Collection(Edm.Boolean)"),
        OISAttributeNamed(@"prices", CPTransformableAttributeType, @"Collection(Edm.Decimal)"),
        OISAttributeNamed(@"place", CPTransformableAttributeType, @"Edm.GeographyPoint")],
        location = OISCompositeNamed(@"location", [@"latitude", @"longitude"]);

    if (location)
        [properties addObject:location];

    [_note setProperties:properties];

    var model = [[CPManagedObjectModel alloc] init];

    [model setEntities:[_note]];
    _builder = [[ODataPredicateBuilder alloc] initWithMapper:[[ODataPropertyMapper alloc] init]];
}

- (CPPredicate)read:(CPString)filter
{
    var error = nil,
        expression = [ODataExpression expressionWithString:filter error:@ref(error)],
        predicate = expression ? [_builder predicateForExpression:expression entity:_note aliases:nil error:@ref(error)] : nil;

    [self assertNotNull:predicate message:filter + @": " + error];

    return predicate;
}

- (CPPredicate)stored:(CPString)filter
{
    var read = [self read:filter];

    return read ? [ODataStorePredicate storePredicateForPredicate:read entity:_note] : nil;
}

- (void)testWhatIsAlreadyAStoresIsLeft
{
    var plain = [self read:@"Title eq 'a' or startswith(Title,'b')"];

    [self assertFalse:[ODataStorePredicate predicateReadsInsideValues:plain]];
    [self assert:plain same:[ODataStorePredicate storePredicateForPredicate:plain entity:_note]];
    [self assertTrue:[ODataStorePredicate predicateReadsInsideValues:[self read:@"Title eq 'a' or Tags/any()"]]];
}

// The same rows as the predicate they stand for, over every filter a few
// values make, each alone and under not; with no array, an empty one, and
// null elements.
- (void)testTheFormsSelectTheSame
{
    var tags = [@"t eq 'a'", @"t ne 'a'", @"t gt 'a'", @"t le 'a'", @"t in ('a','b')", @"not (t in ('a','b'))", @"startswith(t,'a')",
                @"not startswith(t,'a')", @"contains(t,'b') or t eq 'a'", @"t ne null", @"t ne null and t ne 'a'", @"t eq 'a' and t ne 'b'",
                @"not (t eq 'a' or t eq 'b')", @"tolower(t) eq 'a'", @"t eq 'a' or true", @"t eq 'a' and false"],
        scores = [@"s gt 2", @"s le 2", @"not (s gt 2)", @"s ge 1 and s lt 3", @"not (s ge 1 and s lt 3)", @"s eq 2 or s eq 3"],
        filters = [
            @"Tags/any()", @"not Tags/any()", @"Tags/$count eq 0", @"Tags/$count ne 0", @"Tags/$count ge 2", @"Tags/$count lt 2", @"1 lt Tags/$count",
            @"Tags/$count($filter=$this eq 'a') eq 1", @"Tags/$count($filter=$this ne 'a') le 1",
            @"Tags/any(t:t eq 'a') and Scores/any(s:s gt 2)", @"Tags/any(t:t eq 'a') or Title eq 'x'", @"Flags/any(f:f)", @"Flags/all(f:f)", @"Flags/any(f:f eq false)",
        ];

    for (var i = 0; i < [tags count]; i++)
        [filters addObjectsFromArray:[@"Tags/any(t:" + tags[i] + @")", @"Tags/all(t:" + tags[i] + @")"]];

    for (var i = 0; i < [scores count]; i++)
        [filters addObjectsFromArray:[@"Scores/any(s:" + scores[i] + @")", @"Scores/all(s:" + scores[i] + @")"]];

    var none = [CPNull null],
        rows = [
            @{ @"title": @"x" }, @{ @"tags": [], @"scores": [], @"flags": [] },
            @{ @"tags": [@"a"], @"scores": [2], @"flags": [YES] }, @{ @"tags": [@"a", @"b"], @"scores": [1, 2, 3], @"flags": [YES, NO] },
            @{ @"tags": [@"A", @"abc"], @"scores": [5], @"flags": [NO] }, @{ @"tags": [@"c", @"c", @"c"], @"scores": [-1, 9] },
            @{ @"tags": [none], @"scores": [none], @"flags": [none] }, @{ @"tags": [@"a", none], @"scores": [none, 2], @"flags": [YES, none] },
        ];

    for (var f = 0; f < [filters count]; f++)
    {
        var each = filters[f],
            both = [each, @"not (" + each + @")"];

        for (var b = 0; b < 2; b++)
        {
            var filter = both[b],
                read = [self read:filter],
                stored = [self stored:filter];

            [self assertNotNull:stored message:filter + @" has no form: " + read];

            if (!stored)
                continue;

            [self assertFalse:[ODataStorePredicate predicateReadsInsideValues:stored] message:[stored description]];

            // CAPPUCCINO: an IN whose list holds Booleans is never true
            // (-[CPArray containsObject:] of YES or NO), and a Boolean
            // element is there where it is IN {NO, YES}: such a form is not
            // evaluated here.
            if (filter.indexOf(@"Flags/") >= 0 && [stored predicateFormat].indexOf(@" IN ") >= 0)
                continue;

            // ALL over a null element raises on Apple: the stores' alone to evaluate.
            var all = [stored predicateFormat].indexOf(@"ALL ") >= 0,
                count = all ? [rows count] - 2 : [rows count];

            for (var i = 0; i < count; i++)
                [self assert:[read evaluateWithObject:rows[i]] equals:[stored evaluateWithObject:rows[i]]
                     message:filter + @" of " + [rows[i] description] + @": " + read + @" as " + stored];
        }
    }
}

// An element that is null is told apart without a comparison with nil,
// which the stores do not translate.
- (void)testNoElementIsComparedWithNil
{
    var filters = [@"Tags/any(t:t eq null)", @"Tags/all(t:t ne null)", @"Tags/any(t:t ne null)", @"Scores/all(s:s ge 5)",
                   @"Scores/any(s:not (s ge 5))", @"Flags/all(f:f eq true)", @"Tags/any(t:t in (null,'a'))"];

    for (var i = 0; i < [filters count]; i++)
    {
        var stored = [self stored:filters[i]];

        [self assertNotNull:stored message:filters[i]];

        var format = [stored predicateFormat];

        // PORT: Cappuccino writes nil as null in a format, where Cocoa writes nil.
        [self assertTrue:format.indexOf(@"v0 == null") < 0 && format.indexOf(@"v0 != null") < 0 message:filters[i] + @": " + format];
    }
}

- (void)testWhatHasNoForm
{
    var filters = [@"Tags/any(t:t eq Title)", @"Tags/$count add 1 eq 2", @"Tags/$count eq 1.5", @"Prices/all(p:p gt 2)",
                   @"Scores/$count($filter=not ($this gt 5)) eq 2",
                   @"geo.distance(Place, geography'SRID=4326;POINT(-122.3 47.6)') lt 5"];

    for (var i = 0; i < [filters count]; i++)
        [self assertNull:[self stored:filters[i]] message:filters[i] + @": " + [self stored:filters[i]]];

    // In part, so not at all.
    [self assertNull:[self stored:@"Tags/any() or Tags/any(t:t eq Title)"]];
}

#pragma mark Points in a composite attribute

- (void)testDistancesFromACompositePoint
{
    if (![[_note attributesByName] objectForKey:@"location"])
        return;

    var here = @"geography'SRID=4326;POINT(-122.3 47.6)'",
        seattle = @{ @"location": @{ @"latitude": 47.6062, @"longitude": -122.3321 } },
        nowhere = [@{}, @{ @"location": @{ @"latitude": 47.6 } }, @{ @"location": @{ @"latitude": 47.6, @"longitude": [CPNull null] } }],
        near = @"geo.distance(Location, " + here + @") lt 5000",
        notFive = @"geo.distance(Location, " + here + @") ne 5",
        more = @"geo.distance(Location, " + here + @") add 5 lt 10";

    [self assertTrue:[[self read:near] evaluateWithObject:seattle]];
    [self assertFalse:[[self read:near] evaluateWithObject:@{ @"location": @{ @"latitude": 45.5, @"longitude": -122.6 } }]];

    for (var i = 0; i < [nowhere count]; i++)
    {
        var row = nowhere[i];

        [self assertFalse:[[self read:near] evaluateWithObject:row] message:[row description]];
        [self assertTrue:[[self read:notFive] evaluateWithObject:row] message:[row description]];
        [self assertTrue:[[self read:@"Location eq null"] evaluateWithObject:row] message:[row description]];
    }

    [self assertTrue:[[self read:@"Location ne null"] evaluateWithObject:seattle]];

    // Its coordinates are columns: whether there is a point is any store's.
    [self assertFalse:[ODataStorePredicate predicateReadsInsideValues:[self read:@"Location eq null"]]];

    var filters = [near, @"5000 gt geo.distance(" + here + @", Location)", @"not (" + near + @")"];

    for (var i = 0; i < [filters count]; i++)
    {
        var stored = [self stored:filters[i]],
            format = [stored predicateFormat] || @"";

        [self assertTrue:format.indexOf(@"cd_distanceToLatitude:longitude:") >= 0 message:filters[i] + @": " + stored];
        // PORT: Cappuccino writes nil as null in a format.
        [self assertTrue:format.indexOf(@"location.latitude != null") >= 0 message:filters[i] + @": " + stored];
    }

    [self assertNull:[self stored:more] message:@"arithmetic on a distance"];
    [self assertNull:[self stored:@"geo.distance(Location, Location) lt 10"] message:@"between two attributes"];
}

// GeoJSON to the composite's dictionary and back, through the coder.
- (void)testACompositePointInJSON
{
    var flat = OISCompositeNamed(@"location", [@"latitude", @"longitude"]),
        high = OISCompositeNamed(@"location", [@"latitude", @"longitude", @"altitude"]);

    if (!flat)
        return;

    var coder = [[ODataValueCoder alloc] init],
        json = @{ @"type": @"Point", @"coordinates": [-122.5, 47.5] },
        above = @{ @"type": @"Point", @"coordinates": [-122.5, 47.5, 15] };

    [self assert:@{ @"latitude": 47.5, @"longitude": -122.5 } equals:[coder coreDataValueForJSON:json attribute:flat]];
    [self assert:@{ @"latitude": 47.5, @"longitude": -122.5, @"altitude": 15 } equals:[coder coreDataValueForJSON:above attribute:high]];
    [self assert:above equals:[coder JSONForCoreDataValue:@{ @"latitude": 47.5, @"longitude": -122.5, @"altitude": 15 } attribute:high]];
    [self assert:[CPNull null] equals:[coder JSONForCoreDataValue:@{ @"latitude": 47.5 } attribute:flat] message:@"half a point is none"];
    [self assert:[CPNull null] equals:[coder coreDataValueForJSON:[CPNull null] attribute:flat]];
    [self assertNull:[coder coreDataValueForJSON:@{ @"type": @"Point", @"coordinates": [1] } attribute:flat]];
    [self assert:@"geography'SRID=4326;POINT(-122.5 47.5)'" equals:[coder literalForValue:@{ @"latitude": 47.5, @"longitude": -122.5 } attribute:flat]];

    // An altitude with nowhere to go: left out, and refused where values are checked.
    [self assert:@{ @"latitude": 47.5, @"longitude": -122.5 } equals:[coder coreDataValueForJSON:above attribute:flat]];
    [coder setChecksElements:YES];
    [self assertNull:[coder coreDataValueForJSON:above attribute:flat]];
    [self assertNotNull:[coder coreDataValueForJSON:above attribute:high]];
}

@end
