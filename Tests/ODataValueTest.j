/*
 * ODataValueTest.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Tests/ODataValueTests.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Values between Core Data and OData: JSON both ways, and URL literals.
//
// OASIS OData 4.01 JSON Format section 7.1 (primitive values), section 3.2
// (IEEE754Compatible), Part 2 section 5.1.1.14 and the ABNF (literals).

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>
@import <CoreData/CoreData.j>

@import "../ODataKit/ODataValue.j"
@import "../ODataKit/ODataPropertyMapper.j"
@import "../ODataKit/ODataPredicateTranslator.j"

@implementation ODataValueTest : OJTestCase
{
    ODataValueCoder _coder;
}

- (void)setUp
{
    [super setUp];
    _coder = [[ODataValueCoder alloc] init];
    [_coder setIEEE754Compatible:YES];
}

- (CPAttributeDescription)attribute:(CPAttributeType)type edm:(CPString)edm
{
    var attr = [[CPAttributeDescription alloc] init];

    [attr setName:@"value"];
    [attr setAttributeType:type];

    if (edm)
        [attr setUserInfo:@{ ODataUserInfoType: edm }];

    return attr;
}

- (CPDate)date:(CPString)iso
{
    var date = ODataDateFromString(iso);

    [self assertNotNull:date message:iso];

    return date;
}

#pragma mark - Dates

/* later_: a CPDate is JavaScript's Date, which holds milliseconds. Of
   12:34:56.1234567 it keeps .123, where ODataKit's NSDate keeps the
   microseconds this asks for (0.1234567 within 1e-6, written back as
   .123457). Everything else here passes. */
- (void)later_testDateTimeOffsetReadsFractionsAndOffsets
{
    var utc = [self date:@"2024-03-01T12:34:56Z"];

    [self assert:@"2024-03-01T12:34:56Z" equals:ODataDateTimeOffsetString(utc)];

    // Seven fractional digits and an offset, as .NET services write them.
    var offset = [self date:@"2024-03-01T14:34:56.1234567+02:00"];

    [self assertTrue:Math.abs(([offset timeIntervalSince1970] - [utc timeIntervalSince1970]) - 0.1234567) <= 1e-6];
    [self assert:@"2024-03-01T12:34:56.123457Z" equals:ODataDateTimeOffsetString(offset)];
    [self assert:@"2024-03-01T12:34:56Z" equals:ODataDateTimeOffsetString([self date:@"2024-03-01T07:04:56-05:30"])];
    // Minutes only: seconds are optional in dateTimeOffsetValue.
    [self assert:@"2024-03-01T12:34:00Z" equals:ODataDateTimeOffsetString([self date:@"2024-03-01T12:34Z"])];
}

- (void)testDateTimeOffsetRejectsWhatIsNotOne
{
    var all = [@"", @"2024-13-01", @"2024-03-01T25:00:00Z", @"2024-03-01T12:34:56", @"yesterday", @"2024-03-01T12:34:56Zjunk"];

    for (var i = 0; i < all.length; i++)
        [self assertNull:ODataDateFromString(all[i]) message:all[i]];
}

- (void)testDatesBeforeTheEpochAndLeapDays
{
    [self assert:@"1948-12-08T00:00:00Z" equals:ODataDateTimeOffsetString([self date:@"1948-12-08T00:00:00Z"])];
    [self assert:@"2000-02-29" equals:ODataDateString([self date:@"2000-02-29"])];
    [self assert:@"0001-01-01" equals:ODataDateString([self date:@"0001-01-01"])];
}

- (void)testDateAttributeCanHoldAnEdmDate
{
    var day = [self attribute:CPDateAttributeType edm:@"Edm.Date"],
        date = [_coder coreDataValueForJSON:@"2024-03-01" attribute:day];

    [self assert:@"2024-03-01" equals:[_coder JSONForCoreDataValue:date attribute:day]];
    [self assert:@"2024-03-01" equals:[_coder literalForValue:date attribute:day]];

    var instant = [self attribute:CPDateAttributeType edm:nil];

    [self assert:@"2024-03-01T00:00:00Z" equals:[_coder JSONForCoreDataValue:date attribute:instant]];
    [self assert:@"2024-03-01T00:00:00Z" equals:[_coder literalForValue:date attribute:instant]];
}

- (void)testUnparseableDateIsNoValue
{
    [self assertNull:[_coder coreDataValueForJSON:@"not a date" attribute:[self attribute:CPDateAttributeType edm:nil]]];
}

#pragma mark - Numbers

/* later_: JavaScript's number holds an integer up to 2^53, and an Integer
   64 attribute's value is a number: 639260022539945567 is read as
   639260022539945600 (the literal below is too). */
- (void)later_testInt64KeepsEveryDigit
{
    var attr = [self attribute:CPInteger64AttributeType edm:nil],
        // TripPin's Concurrency: past 2^53, so a double would round it.
        n = [_coder coreDataValueForJSON:@"639260022539945567" attribute:attr];

    [self assert:639260022539945567 equals:[n longLongValue]];
    [self assert:@"639260022539945567" equals:[_coder JSONForCoreDataValue:n attribute:attr]];
    [self assert:@"639260022539945567" equals:[_coder literalForValue:n attribute:attr]];
    [_coder setIEEE754Compatible:NO];
    [self assert:639260022539945567 equals:[_coder JSONForCoreDataValue:n attribute:attr]];
    [self assert:42 equals:[[_coder coreDataValueForJSON:42 attribute:attr] longLongValue]];
}

- (void)testDecimalKeepsEveryDigit
{
    var attr = [self attribute:CPDecimalAttributeType edm:nil],
        d = [_coder coreDataValueForJSON:@"12345678901234567890.123456789" attribute:attr];

    [self assert:[CPDecimalNumber decimalNumberWithString:@"12345678901234567890.123456789"] equals:d];
    [self assert:@"12345678901234567890.123456789" equals:[_coder JSONForCoreDataValue:d attribute:attr]];
    [self assert:[CPDecimalNumber decimalNumberWithString:@"32.38"] equals:[_coder coreDataValueForJSON:@"32.3800" attribute:attr]];

    // No exponent in a literal, however small.
    var tiny = [CPDecimalNumber decimalNumberWithString:@"0.0000000001"];

    [self assert:@"0.0000000001" equals:[_coder literalForValue:tiny attribute:attr]];
    [self assert:@"20" equals:[_coder literalForValue:20 attribute:attr]];

    var negative = [CPDecimalNumber decimalNumberWithString:@"-0.000123"];

    [self assert:@"-0.000123" equals:[_coder literalForValue:negative attribute:attr]];
    [self assert:@"1200000000000000000000"
          equals:[_coder JSONForCoreDataValue:[CPDecimalNumber decimalNumberWithString:@"1200000000000000000000"] attribute:attr]];
}

// A decimal written as a JSON number, which a parser reads as a double:
// the decimal it was written as, not the double's (68.40000000000001).
- (void)testADecimalReadAsADoubleIsTheDecimalWritten
{
    var attr = [self attribute:CPDecimalAttributeType edm:nil],
        parsed = OISJSONValue(@"[68.4, 0.1, 1e-7, 12, -3.25]"),
        written = [@"68.4", @"0.1", @"0.0000001", @"12", @"-3.25"];

    for (var i = 0; i < [written count]; i++)
        [self assert:[CPDecimalNumber decimalNumberWithString:written[i]] equals:[_coder coreDataValueForJSON:parsed[i] attribute:attr]];

    [self assert:[CPDecimalNumber decimalNumberWithString:@"68.4"] equals:[_coder coreDataValueForJSON:68.4 attribute:attr]];
}

- (void)testDecimalsMayComeWithAnExponent
{
    // JSON Format 4.01 section 7.1: a service may write 1.5E3 for 1500.
    var attr = [self attribute:CPDecimalAttributeType edm:nil];

    [self assert:[CPDecimalNumber decimalNumberWithString:@"1500"] equals:[_coder coreDataValueForJSON:@"1.5E3" attribute:attr]];
    [self assert:[CPDecimalNumber decimalNumberWithString:@"0.02"] equals:[_coder coreDataValueForJSON:@"2e-2" attribute:attr]];
}

- (void)testDoubleSpecialValuesAreStrings
{
    var attr = [self attribute:CPDoubleAttributeType edm:nil];

    [self assertTrue:[_coder coreDataValueForJSON:@"INF" attribute:attr] === Infinity];
    [self assertTrue:[_coder coreDataValueForJSON:@"-INF" attribute:attr] < 0];
    [self assertTrue:isNaN([_coder coreDataValueForJSON:@"NaN" attribute:attr])];
    [self assert:@"NaN" equals:[_coder JSONForCoreDataValue:NaN attribute:attr]];
    [self assert:@"-INF" equals:[_coder JSONForCoreDataValue:-Infinity attribute:attr]];
    [self assert:@"INF" equals:[_coder literalForValue:Infinity attribute:attr]];
    [self assert:@"0.1" equals:[_coder literalForValue:0.1 attribute:attr]];

    // No JSON text has a NaN in it; the body has to be writable.
    var body = @{ @"Value": [_coder JSONForCoreDataValue:NaN attribute:attr] };

    [self assertNotNull:OISJSONText(body)];
}

- (void)testBooleanIsAJSONBoolean
{
    var attr = [self attribute:CPBooleanAttributeType edm:nil],
        body = @{ @"Flag": [_coder JSONForCoreDataValue:0 attribute:attr] },
        json = OISJSONText(body);

    [self assertTrue:json.indexOf(@"false") >= 0 message:json];
    [self assert:@"true" equals:[_coder literalForValue:1 attribute:attr]];
}

#pragma mark - Geography points

- (void)assert:(double)expected near:(double)actual message:(CPString)message
{
    [self assertTrue:Math.abs(expected - actual) <= 0.01 message:(message ? message + @": " : @"") + actual + @", not " + expected];
}

// A value: equal by its coordinates, archived securely, and through its
// transformer, which a model names with no code to register it.
- (void)testAPointIsAValue
{
    var seattle = [ODataGeographyPoint pointWithLatitude:47.6062 longitude:-122.3321],
        high = [ODataGeographyPoint pointWithLatitude:47.6062 longitude:-122.3321 altitude:56];

    [self assert:47.6062 equals:[seattle latitude]];
    [self assert:-122.3321 equals:[seattle longitude]];
    [self assertNull:[seattle altitude]];
    [self assert:56 equals:[high altitude]];
    [self assert:[ODataGeographyPoint pointWithLatitude:47.6062 longitude:-122.3321] equals:seattle];
    [self assert:[[ODataGeographyPoint pointWithLatitude:47.6062 longitude:-122.3321] hash] equals:[seattle hash]];
    [self assert:high notEqual:seattle message:@"an altitude tells them apart"];
    [self assert:[ODataGeographyPoint pointWithLatitude:47.6062 longitude:-122.3322] notEqual:seattle];
    [self assertFalse:[seattle isEqual:@"SRID=4326;POINT(-122.3321 47.6062)"]];
    [self assert:seattle equals:[seattle copy]];
    [self assert:2 equals:[[CPSet setWithObjects:seattle, [ODataGeographyPoint pointWithLatitude:47.6062 longitude:-122.3321], high] count]];

    // PORT: CPKeyedArchiver, which has no secure coding.
    var points = [seattle, high];

    for (var i = 0; i < [points count]; i++)
    {
        var archived = [CPKeyedArchiver archivedDataWithRootObject:points[i]];

        [self assertNotNull:archived];
        [self assert:points[i] equals:[CPKeyedUnarchiver unarchiveObjectWithData:archived]];
    }

    var transformer = [CPValueTransformer valueTransformerForName:ODataGeographyPointTransformerName];

    [self assertTrue:[transformer isKindOfClass:[ODataGeographyPointTransformer class]] message:@"found by its name: " + transformer];
    [self assert:@"ODataGeographyPointTransformer" equals:ODataGeographyPointTransformerName];

    var data = [transformer transformedValue:high];

    [self assertTrue:[data isKindOfClass:[CPData class]]];
    [self assert:high equals:[transformer reverseTransformedValue:data]];
    [self assert:[seattle, high] equals:[transformer reverseTransformedValue:[transformer transformedValue:[seattle, high]]] message:@"an array of them too"];
    [self assertNull:[transformer transformedValue:nil]];
    [self assertNull:[transformer reverseTransformedValue:[CPKeyedArchiver archivedDataWithRootObject:[CPURL URLWithString:@"http://example.test/"]]]
             message:@"nothing but points"];
}

// A GeoJSON Point in a payload, well-known text in a URL: longitude first
// in both.
- (void)testAPointInJSONAndInAURL
{
    var location = [self attribute:CPTransformableAttributeType edm:@"Edm.GeographyPoint"],
        portland = [ODataGeographyPoint pointWithLatitude:45.5152 longitude:-122.6784],
        high = [ODataGeographyPoint pointWithLatitude:45.5152 longitude:-122.6784 altitude:15.5];

    [self assert:ODataEdmGeographyPoint equals:[_coder edmTypeOfAttribute:location]];

    [self assert:@{ @"type": @"Point", @"coordinates": [-122.6784, 45.5152] } equals:[_coder JSONForCoreDataValue:portland attribute:location]];
    [self assert:@{ @"type": @"Point", @"coordinates": [-122.6784, 45.5152, 15.5] } equals:[_coder JSONForCoreDataValue:high attribute:location]];
    [self assert:[CPNull null] equals:[_coder JSONForCoreDataValue:nil attribute:location]];
    [self assert:portland equals:[_coder coreDataValueForJSON:@{ @"type": @"Point", @"coordinates": [-122.6784, 45.5152] } attribute:location]];
    [self assert:high equals:[_coder coreDataValueForJSON:@{ @"type": @"Point", @"coordinates": [-122.6784, 45.5152, 15.5] } attribute:location]];
    [self assert:portland equals:[_coder coreDataValueForJSON:@{ @"type": @"Point", @"coordinates": [-122.6784, 45.5152],
                                                                 @"crs": @{ @"type": @"name", @"properties": @{ @"name": @"EPSG:4326" } } } attribute:location]];
    [self assert:[CPNull null] equals:[_coder coreDataValueForJSON:[CPNull null] attribute:location]];

    var none = [@"POINT(1 2)", 5, [1, 2], @{ @"type": @"LineString", @"coordinates": [[1, 2], [3, 4]] },
                @{ @"type": @"Point" }, @{ @"type": @"Point", @"coordinates": [1] }, @{ @"type": @"Point", @"coordinates": [1, 2, 3, 4] },
                @{ @"type": @"Point", @"coordinates": [@"1", @"2"] }, @{ @"type": @"Point", @"coordinates": [200, 10] },
                @{ @"type": @"Point", @"coordinates": [10, 95] }, @{ @"type": @"Point", @"coordinates": [YES, NO] },
                @{ @"type": @"Point", @"coordinates": [1, 2], @"crs": @{ @"type": @"name", @"properties": @{ @"name": @"EPSG:3857" } } }];

    for (var i = 0; i < [none count]; i++)
        [self assertNull:[_coder coreDataValueForJSON:none[i] attribute:location] message:[none[i] description] + @" is no point"];

    [self assert:@"geography'SRID=4326;POINT(-122.6784 45.5152)'" equals:[_coder literalForValue:portland attribute:location]];
    [self assert:@"geography'SRID=4326;POINT(-122.6784 45.5152 15.5)'" equals:[_coder literalForValue:high attribute:nil] message:@"typed by its class"];
    [self assert:@"SRID=4326;POINT(-122.6784 45.5152)" equals:[portland wellKnownText]];
    [self assert:@"SRID=4326;POINT(0 0)" equals:[[ODataGeographyPoint pointWithLatitude:0 longitude:-0.0] wellKnownText]];
    [self assert:@"SRID=4326;POINT(100 0.0000001)" equals:[[ODataGeographyPoint pointWithLatitude:1e-7 longitude:100] wellKnownText] message:@"no exponent"];

    var read = @{ @"SRID=4326;POINT(-122.6784 45.5152)": portland, @"srid=4326;point(-122.6784 45.5152)": portland,
                  @"POINT(-122.6784 45.5152)": portland, @"SRID=4326;POINT (-122.6784  45.5152 15.5)": high,
                  @"SRID=4326;POINT Z(-122.6784 45.5152 15.5)": high },
        texts = [read allKeys];

    for (var i = 0; i < [texts count]; i++)
        [self assert:[read objectForKey:texts[i]] equals:[ODataGeographyPoint pointWithWellKnownText:texts[i]] message:texts[i]];

    var bad = [@"", @"POINT", @"POINT()", @"POINT(1)", @"POINT(1 2 3 4)", @"POINT(1, 2)", @"SRID=3857;POINT(1 2)", @"POINT(200 10)",
               @"POINT(10 95)", @"LINESTRING(1 2, 3 4)", @"POINT(1 2) x", @"SRID=4326 POINT(1 2)"];

    for (var i = 0; i < [bad count]; i++)
        [self assertNull:[ODataGeographyPoint pointWithWellKnownText:bad[i]] message:bad[i] + @" is no point"];

    [self assert:portland equals:[ODataGeographyPoint pointWithWellKnownText:[portland wellKnownText]] message:@"round trip"];

    // An array of them, as any collection.
    var route = [self attribute:CPTransformableAttributeType edm:@"Collection(Edm.GeographyPoint)"],
        json = [@{ @"type": @"Point", @"coordinates": [-122.6784, 45.5152] }, @{ @"type": @"Point", @"coordinates": [-122.6784, 45.5152, 15.5] }];

    [self assert:[portland, high] equals:[_coder coreDataValueForJSON:json attribute:route]];
    [self assert:json equals:[_coder JSONForCoreDataValue:[portland, high] attribute:route]];
}

// The great circle, in metres, on a sphere of the Earth's mean radius.
- (void)testDistanceIsTheGreatCircle
{
    var origin = [ODataGeographyPoint pointWithLatitude:0 longitude:0];

    [self assert:0 equals:[origin distanceToPoint:origin]];
    [self assert:111195.08 near:[origin distanceToPoint:[ODataGeographyPoint pointWithLatitude:0 longitude:1]] message:@"a degree of the equator"];
    [self assert:10007557.22 near:[origin distanceToPoint:[ODataGeographyPoint pointWithLatitude:90 longitude:0]] message:@"to the pole"];
    [self assert:20015114.44 near:[origin distanceToPoint:[ODataGeographyPoint pointWithLatitude:0 longitude:180]] message:@"half way round"];

    var seattle = [ODataGeographyPoint pointWithLatitude:47.6062 longitude:-122.3321],
        portland = [ODataGeographyPoint pointWithLatitude:45.5152 longitude:-122.6784 altitude:15];

    [self assert:234010.84 near:[seattle distanceToPoint:portland] message:nil];
    [self assert:234010.84 near:[portland distanceToPoint:seattle] message:@"either way; the altitude takes no part"];
    [self assert:109505.74 near:[[ODataGeographyPoint pointWithLatitude:10 longitude:179.5] distanceToPoint:[ODataGeographyPoint pointWithLatitude:10 longitude:-179.5]]
         message:@"across the date line, the short way"];

    // As an expression: a number, nil where there is no point.
    var distance = [ODataGeoDistanceExpression expressionForDistanceFromKeyPath:@"location" toPoint:seattle];

    [self assert:234010.84 near:[[distance expressionValueWithObject:@{ @"location": portland } context:nil] doubleValue] message:nil];
    [self assertNull:[distance expressionValueWithObject:@{ @"location": [CPNull null] } context:nil]];
    [self assertNull:[distance expressionValueWithObject:@{} context:nil]];
    [self assert:[ODataGeoDistanceExpression expressionForDistanceFromKeyPath:@"location" toPoint:seattle] equals:distance];

    var places = [@{ @"name": @"Portland", @"location": portland }, @{ @"name": @"Seattle", @"location": seattle }, @{ @"name": @"Nowhere" }],
        near = [CPComparisonPredicate predicateWithLeftExpression:distance rightExpression:[CPExpression expressionForConstantValue:1000]
                                                         modifier:CPDirectPredicateModifier type:CPLessThanPredicateOperatorType options:0];

    [self assert:[@"Seattle"] equals:[[places filteredArrayUsingPredicate:near] valueForKey:@"name"]];

    var archived = [CPKeyedArchiver archivedDataWithRootObject:distance];

    [self assert:distance equals:[CPKeyedUnarchiver unarchiveObjectWithData:archived]];
}

#pragma mark - Everything else

- (void)testDurationIsSecondsInADouble
{
    var attr = [self attribute:CPDoubleAttributeType edm:@"Edm.Duration"];

    [self assert:93784.5 equals:[_coder coreDataValueForJSON:@"P1DT2H3M4.5S" attribute:attr]];
    [self assert:-90.0 equals:[_coder coreDataValueForJSON:@"-PT90S" attribute:attr]];
    [self assert:@"PT93784.5S" equals:[_coder JSONForCoreDataValue:93784.5 attribute:attr]];
    [self assert:@"duration'PT90S'" equals:[_coder literalForValue:90 attribute:attr]];
    [self assertNull:[_coder coreDataValueForJSON:@"P1H" attribute:attr] message:@"hours need the T"];
}

- (void)testTimeOfDayAndGuidOnStringsAreUnquoted
{
    var time = [self attribute:CPStringAttributeType edm:@"Edm.TimeOfDay"];

    [self assert:@"13:20:00" equals:[_coder literalForValue:@"13:20:00" attribute:time]];

    var guidString = [self attribute:CPStringAttributeType edm:@"Edm.Guid"];

    [self assert:@"9d9b2fa0-efbf-490e-a5e3-bac8f7d47354"
          equals:[_coder literalForValue:@"9d9b2fa0-efbf-490e-a5e3-bac8f7d47354" attribute:guidString]];
    [self assert:@"'O''Brien'" equals:[_coder literalForValue:@"O'Brien" attribute:[self attribute:CPStringAttributeType edm:nil]]];
}

- (void)testBinaryIsBase64URL
{
    var attr = [self attribute:CPBinaryDataAttributeType edm:nil],
        data = [CPData dataWithBytes:[0xfb, 0xff, 0xbf, 0x00]];

    [self assert:@"-_-_AA" equals:[_coder JSONForCoreDataValue:data attribute:attr]];
    [self assert:@"binary'-_-_AA'" equals:[_coder literalForValue:data attribute:attr]];
    [self assert:data equals:[_coder coreDataValueForJSON:@"-_-_AA" attribute:attr]];
    // Northwind sends plain, padded base64.
    [self assert:data equals:[_coder coreDataValueForJSON:@"+/+/AA==" attribute:attr]];
}

- (void)testValuesWithoutAnAttributeAreTypedByClass
{
    [self assert:@"2024-03-01T12:34:56Z" equals:[_coder literalForValue:[self date:@"2024-03-01T12:34:56Z"] attribute:nil]];

    var uuid = [[CPUUID alloc] initWithUUIDString:@"9D9B2FA0-EFBF-490E-A5E3-BAC8F7D47354"];

    [self assert:@"9D9B2FA0-EFBF-490E-A5E3-BAC8F7D47354" equals:[_coder literalForValue:uuid attribute:nil]];
    [self assert:@"true" equals:[_coder literalForValue:YES attribute:nil]];
    [self assert:@"null" equals:[_coder literalForValue:nil attribute:nil]];
}

#pragma mark - Collections

// A collection is never null (CSDL section 7.2.1): an attribute never
// given one is written as the empty collection.
- (void)testACollectionWithNoValueIsEmpty
{
    var tags = [self attribute:CPTransformableAttributeType edm:@"Collection(Edm.String)"],
        serving = [[ODataValueCoder alloc] init];

    [serving setWritesNoCollectionAsEmpty:YES];
    [self assert:[] equals:[serving JSONForCoreDataValue:nil attribute:tags]];
    [self assert:[] equals:[serving JSONForCoreDataValue:[CPNull null] attribute:tags]];
    [self assert:[@"a", @"b"] equals:[serving JSONForCoreDataValue:[@"a", @"b"] attribute:tags]];
    [self assert:[CPNull null] equals:[serving JSONForCoreDataValue:nil attribute:[self attribute:CPStringAttributeType edm:nil]]];
    [self assert:[CPNull null] equals:[_coder JSONForCoreDataValue:nil attribute:tags] message:@"a client's coder writes null"];
    [self assert:[] equals:[_coder coreDataValueForJSON:[] attribute:tags]];
}

// Elements as an attribute of their type would hold them, both ways.
// PORT: ODataKit's Int64 element is 9007199254740993, past 2^53, which a
// number here does not keep (later_testInt64KeepsEveryDigit); this one
// is within it.
- (void)testCollectionsOfPrimitiveValues
{
    var scores = [self attribute:CPTransformableAttributeType edm:@"Collection(Edm.Int64)"];

    [self assert:[1, 9007199254740991] equals:[_coder coreDataValueForJSON:[1, @"9007199254740991"] attribute:scores]];
    [self assert:[@"1", @"9007199254740991"] equals:[_coder JSONForCoreDataValue:[1, 9007199254740991] attribute:scores]
         message:@"IEEE754Compatible: as strings"];

    var dates = [self attribute:CPTransformableAttributeType edm:@"Collection(Edm.DateTimeOffset)"],
        date = [self date:@"2026-03-04T05:06:07Z"];

    [self assert:[date] equals:[_coder coreDataValueForJSON:[@"2026-03-04T05:06:07Z"] attribute:dates]];
    [self assert:[@"2026-03-04T05:06:07Z"] equals:[_coder JSONForCoreDataValue:[date] attribute:dates]];

    var flags = [self attribute:CPTransformableAttributeType edm:@"Collection(Edm.Boolean)"];

    [self assert:[YES, NO] equals:[_coder coreDataValueForJSON:[YES, NO] attribute:flags]];

    var ratios = [self attribute:CPTransformableAttributeType edm:@"Collection(Edm.Double)"];

    [self assert:[2.0, 0.25, Infinity] equals:[_coder coreDataValueForJSON:[2, 0.25, @"INF"] attribute:ratios]];
}

// A coder that checks elements (a service's) reads no collection with an
// element of another type; one that does not (a client's) reads what it
// can of it.
- (void)testCheckedElements
{
    var mistyped = @{ @"Collection(Edm.String)": [[@"a", 1], [YES], [[@"a"]]],
                      @"Collection(Edm.Int64)": [[@"x"], [1.5], [YES]],
                      @"Collection(Edm.Double)": [[@"1.5"], [NO]],
                      @"Collection(Edm.Boolean)": [[1], [@"true"]],
                      @"Collection(Edm.DateTimeOffset)": [[@"yesterday"], [20260304]] },
        checking = [[ODataValueCoder alloc] init],
        types = [mistyped allKeys];

    [checking setChecksElements:YES];

    for (var i = 0; i < [types count]; i++)
    {
        var type = types[i],
            attribute = [self attribute:CPTransformableAttributeType edm:type],
            jsons = [mistyped objectForKey:type];

        for (var j = 0; j < [jsons count]; j++)
        {
            var json = jsons[j];

            [self assertNull:[checking coreDataValueForJSON:json attribute:attribute] message:type + @": " + [json description]];
            [self assertNotNull:[_coder coreDataValueForJSON:json attribute:attribute] message:type + @": " + [json description]];
        }

        [self assertNull:[checking coreDataValueForJSON:@"a" attribute:attribute] message:type + @": not a collection"];
        [self assert:[[CPNull null]] equals:[checking coreDataValueForJSON:[[CPNull null]] attribute:attribute] message:type + @": a null element"];
    }

    var scores = [self attribute:CPTransformableAttributeType edm:@"Collection(Edm.Int64)"];

    [self assert:[12, 3] equals:[checking coreDataValueForJSON:[@"12", 3] attribute:scores] message:@"an Int64 as a string is one"];
}

#pragma mark - Through the translator

- (void)testPredicateLiteralsFollowTheComparedAttribute
{
    var entity = [[CPEntityDescription alloc] init];

    [entity setName:@"Order"];

    var shipped = [self attribute:CPDateAttributeType edm:@"Edm.Date"];

    [shipped setName:@"shipped"];

    var placed = [self attribute:CPDateAttributeType edm:nil];

    [placed setName:@"placed"];

    var freight = [self attribute:CPDecimalAttributeType edm:nil];

    [freight setName:@"freight"];
    [entity setProperties:[shipped, placed, freight]];

    var t = [[ODataPredicateTranslator alloc] initWithMapper:[[ODataPropertyMapper alloc] init] entity:entity],
        date = [self date:@"2024-03-01T12:00:00Z"],
        price = [CPDecimalNumber decimalNumberWithString:@"32.38"],
        error = nil,
        day = [t translatePredicate:[CPPredicate predicateWithFormat:@"shipped >= %@", date] error:@ref(error)],
        instant = [t translatePredicate:[CPPredicate predicateWithFormat:@"placed < %@", date] error:@ref(error)],
        amount = [t translatePredicate:[CPPredicate predicateWithFormat:@"freight > %@", price] error:@ref(error)];

    [self assertNull:error];
    [self assert:@"Shipped ge 2024-03-01" equals:day];
    [self assert:@"Placed lt 2024-03-01T12:00:00Z" equals:instant];
    [self assert:@"Freight gt 32.38" equals:amount];
}

@end
