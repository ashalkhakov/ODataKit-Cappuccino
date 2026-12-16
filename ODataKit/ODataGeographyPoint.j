/*
 * ODataGeographyPoint.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataKit/ODataGeographyPoint.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// A point on the Earth: Edm.GeographyPoint.
//
// What a Transformable attribute marked OData.type = Edm.GeographyPoint
// holds: a latitude and a longitude in degrees (WGS 84, SRID 4326), and an
// altitude in metres if it has one. A value: it does not change, two with
// the same coordinates are equal, and it archives itself.
//
//   var location = [[CPAttributeDescription alloc] init];
//   [location setName:@"location"];
//   [location setAttributeType:CPTransformableAttributeType];
//   [location setValueTransformerName:ODataGeographyPointTransformerName];
//   [location setUserInfo:@{ @"OData.type": @"Edm.GeographyPoint" }];
//
//   [place setValue:[ODataGeographyPoint pointWithLatitude:47.6 longitude:-122.3] forKey:@"location"];
//
// Or a composite attribute (macOS 14, FreeCoreData) marked so
// holds one, as its coordinates: elements latitude and longitude, each a
// Double or a Float, and altitude if the points have one:
//
//   [place setValue:[[ODataGeographyPoint pointWithLatitude:47.6 longitude:-122.3] coordinates] forKey:@"location"];
//
// Each is then a column of its own: FreeCoreData's SQL stores measure
// geo.distance over them, where an archive is read to be measured.
//
// In a payload it is a GeoJSON Point (RFC 7946; JSON Format section 7.1),
// longitude first:
//
//   "Location": { "type": "Point", "coordinates": [ -122.3, 47.6 ] }
//
// and in a URL a literal in well-known text, longitude first too (Part 2
// ABNF, geographyPoint):
//
//   geography'SRID=4326;POINT(-122.3 47.6)'
//
// The transformer, not NSSecureUnarchiveFromData: on Apple that one
// unarchives property-list classes only, and this is none.

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>

// The value transformer of an attribute that holds a point (or a CPArray
// of points): to CPData by keyed archiving, and back. A class of this name
// too.
ODataGeographyPointTransformerName = @"ODataGeographyPointTransformer";

// The Earth's mean radius in metres (IUGG): the sphere geo.distance is
// measured on.
var OISEarthRadius = 6371008.8;

var OISIsNumber = function(value)
{
    return value != nil && typeof value !== "boolean" && [value isKindOfClass:[CPNumber class]] && isFinite([value doubleValue]);
};

// A number as JSON and a URL write it: no exponent, no more digits than
// tell it from its neighbours.
var OISCoordinateText = function(/* double */ value)
{
    if (value == 0)
        return @"0";  // not -0

    for (var digits = 1; digits <= 17; digits++)
    {
        var text = value.toPrecision(digits);

        if (parseFloat(text) != value)
            continue;

        if (!/[eE]/.test(text))
            return text;

        break;
    }

    var fixed = value.toFixed(15);

    while ([fixed hasSuffix:@"0"])
        fixed = fixed.substring(0, fixed.length - 1);

    return [fixed hasSuffix:@"."] ? fixed.substring(0, fixed.length - 1) : fixed;
};

// PORT: what NSScanner does for -pointWithWellKnownText:: case
// insensitive, white space skipped before each thing scanned, a double
// as long as it goes.
var OISWKTScanner = function(/* CPString */ text)
{
    var at = 0,
        skip = function()
        {
            while (at < text.length && /\s/.test(text.charAt(at)))
                at++;
        };

    return {
        string: function(s)
        {
            skip();

            if (text.substr(at, s.length).toUpperCase() !== s.toUpperCase())
                return NO;

            at += s.length;

            return YES;
        },
        number: function(integer)
        {
            skip();

            var pattern = integer ? /^[+-]?[0-9]+/ : /^[+-]?(?:[0-9]+\.?[0-9]*|\.[0-9]+)(?:[eE][+-]?[0-9]+)?/,
                match = pattern.exec(text.substring(at));

            if (!match)
                return nil;

            at += match[0].length;

            return integer ? parseInt(match[0], 10) : parseFloat(match[0]);
        },
        atEnd: function()
        {
            skip();

            return at >= text.length;
        }
    };
};

@implementation ODataGeographyPoint : CPObject
{
    // Degrees: north of the equator (-90 to 90), east of Greenwich (-180 to 180).
    double   _latitude @accessors(readonly, property=latitude);
    double   _longitude @accessors(readonly, property=longitude);
    // Metres above the ellipsoid; nil when the point has none.
    CPNumber _altitude @accessors(readonly, property=altitude);
}

+ (id)pointWithLatitude:(double)latitude longitude:(double)longitude
{
    return [[self alloc] initWithLatitude:latitude longitude:longitude altitude:nil];
}

+ (id)pointWithLatitude:(double)latitude longitude:(double)longitude altitude:(CPNumber)altitude
{
    return [[self alloc] initWithLatitude:latitude longitude:longitude altitude:altitude];
}

- (id)initWithLatitude:(double)latitude longitude:(double)longitude altitude:(CPNumber)altitude
{
    if (self = [super init])
    {
        _latitude = latitude;
        _longitude = longitude;
        _altitude = altitude != nil ? [altitude doubleValue] : nil;
    }

    return self;
}

// Whether coordinates are a place: finite, and in their ranges.
+ (BOOL)hasLatitude:(double)latitude longitude:(double)longitude
{
    return isFinite(latitude) && isFinite(longitude) && latitude >= -90 && latitude <= 90 && longitude >= -180 && longitude <= 180;
}

#pragma mark A value

- (id)copy
{
    return self;
}

- (BOOL)isEqual:(id)other
{
    if (other === self)
        return YES;

    if (![other isKindOfClass:[ODataGeographyPoint class]])
        return NO;

    if (_latitude != [other latitude] || _longitude != [other longitude])
        return NO;

    return (_altitude == nil && [other altitude] == nil) ||
           (_altitude != nil && [other altitude] != nil && _altitude == [[other altitude] doubleValue]);
}

- (unsigned)hash
{
    return [[CPString stringWithFormat:@"%f,%f", _latitude, _longitude] hash];
}

- (CPString)description
{
    return [self wellKnownText];
}

#pragma mark Archiving

+ (BOOL)supportsSecureCoding
{
    return YES;
}

- (void)encodeWithCoder:(CPCoder)coder
{
    [coder encodeDouble:_latitude forKey:@"latitude"];
    [coder encodeDouble:_longitude forKey:@"longitude"];

    if (_altitude != nil)
        [coder encodeObject:_altitude forKey:@"altitude"];
}

- (id)initWithCoder:(CPCoder)coder
{
    var altitude = [coder containsValueForKey:@"altitude"] ? [coder decodeObjectForKey:@"altitude"] : nil;

    return [self initWithLatitude:[coder decodeDoubleForKey:@"latitude"] longitude:[coder decodeDoubleForKey:@"longitude"] altitude:altitude];
}

#pragma mark Distance

// The great-circle distance to another point, in metres: along a sphere of
// the Earth's mean radius (6 371 008.8 m), which is within 0.5% of the
// ellipsoid's. Altitudes take no part. It is what geo.distance answers.
//
// The haversine formula: steady for points close together, where the
// spherical law of cosines loses its digits.
- (double)distanceToPoint:(ODataGeographyPoint)other
{
    var radians = Math.PI / 180,
        lat1 = _latitude * radians,
        lat2 = [other latitude] * radians,
        dLat = lat2 - lat1,
        dLon = ([other longitude] - _longitude) * radians,
        a = Math.sin(dLat / 2) * Math.sin(dLat / 2) + Math.cos(lat1) * Math.cos(lat2) * Math.sin(dLon / 2) * Math.sin(dLon / 2);

    if (a > 1)
        a = 1;

    return 2 * OISEarthRadius * Math.asin(Math.sqrt(a));
}

#pragma mark GeoJSON

// GeoJSON: { "type": "Point", "coordinates": [ longitude, latitude ] }, with
// the altitude third when there is one. Reading takes a Point with two or
// three numbers, a latitude and a longitude in their ranges, and a "crs"
// member only if it names EPSG:4326; anything else is nil.
+ (id)pointWithJSON:(id)json
{
    if (json == nil || ![json isKindOfClass:[CPDictionary class]] || ![[json objectForKey:@"type"] isEqual:@"Point"])
        return nil;

    var crs = [json objectForKey:@"crs"];

    if (crs != nil && crs !== [CPNull null])
    {
        // A named reference system, and only the one a geography point is in.
        var properties = [crs isKindOfClass:[CPDictionary class]] ? [crs objectForKey:@"properties"] : nil,
            name = [properties isKindOfClass:[CPDictionary class]] ? [properties objectForKey:@"name"] : nil;

        if (![name isKindOfClass:[CPString class]] || ![[name uppercaseString] hasSuffix:@"EPSG:4326"])
            return nil;
    }

    var coordinates = [json objectForKey:@"coordinates"];

    if (![coordinates isKindOfClass:[CPArray class]] || [coordinates count] < 2 || [coordinates count] > 3)
        return nil;

    for (var i = 0; i < [coordinates count]; i++)
    {
        if (!OISIsNumber(coordinates[i]))
            return nil;
    }

    var longitude = [coordinates[0] doubleValue],
        latitude = [coordinates[1] doubleValue];

    if (![self hasLatitude:latitude longitude:longitude])
        return nil;

    return [[self alloc] initWithLatitude:latitude longitude:longitude altitude:[coordinates count] == 3 ? coordinates[2] : nil];
}

- (CPDictionary)JSONValue
{
    var coordinates = [_longitude, _latitude];

    if (_altitude != nil)
        [coordinates addObject:_altitude];

    return @{ @"type": @"Point", @"coordinates": coordinates };
}

#pragma mark Coordinates, as a composite attribute keeps them

// The composite attribute's elements by name: none for another attribute.
// By number and by key, as neither is in every Core Data this builds on.
var OISElementsOf = function(/* CPAttributeDescription */ attribute)
{
    var composite = 2100;  // CPCompositeAttributeType

    if (attribute == nil || ![attribute isKindOfClass:[CPAttributeDescription class]] || [attribute attributeType] != composite)
        return nil;

    if (![attribute respondsToSelector:@selector(elements)])
        return nil;

    var elements = @{},
        all = [attribute valueForKey:@"elements"];

    for (var i = 0; i < [all count]; i++)
        [elements setObject:all[i] forKey:[all[i] name]];

    return elements;
};

var OISIsReal = function(/* CPAttributeDescription */ attribute)
{
    return attribute != nil && ([attribute attributeType] == CPDoubleAttributeType || [attribute attributeType] == CPFloatAttributeType);
};

// Whether the attribute is a composite with such a latitude and
// longitude; and whether it has an altitude too.
+ (BOOL)isKeptInCompositeAttribute:(CPAttributeDescription)attribute
{
    var elements = OISElementsOf(attribute);

    return OISIsReal([elements objectForKey:@"latitude"]) && OISIsReal([elements objectForKey:@"longitude"]);
}

+ (BOOL)altitudeIsKeptInCompositeAttribute:(CPAttributeDescription)attribute
{
    return [OISElementsOf(attribute) objectForKey:@"altitude"] != nil;
}

// What a composite attribute holds of it: latitude, longitude, and
// altitude when there is one. From such a dictionary, nil where a latitude
// or a longitude is missing or out of its range.
+ (id)pointWithCoordinates:(CPDictionary)coordinates
{
    if (coordinates == nil || ![coordinates isKindOfClass:[CPDictionary class]])
        return nil;

    var latitude = [coordinates objectForKey:@"latitude"],
        longitude = [coordinates objectForKey:@"longitude"],
        altitude = [coordinates objectForKey:@"altitude"];

    if (!OISIsNumber(latitude) || !OISIsNumber(longitude))
        return nil;

    if (![self hasLatitude:[latitude doubleValue] longitude:[longitude doubleValue]])
        return nil;

    return [[self alloc] initWithLatitude:[latitude doubleValue] longitude:[longitude doubleValue] altitude:OISIsNumber(altitude) ? altitude : nil];
}

- (CPDictionary)coordinates
{
    var coordinates = @{ @"latitude": _latitude, @"longitude": _longitude };

    if (_altitude != nil)
        [coordinates setObject:_altitude forKey:@"altitude"];

    return coordinates;
}

#pragma mark Well-known text

// Well-known text, as inside a URL literal's quotes:
// SRID=4326;POINT(longitude latitude), with the altitude third (POINT Z is
// read too). The SRID may be left out; one other than 4326 is nil.
+ (id)pointWithWellKnownText:(CPString)text
{
    if (![text isKindOfClass:[CPString class]])
        return nil;

    var scanner = OISWKTScanner(text);

    if (scanner.string(@"SRID"))
    {
        if (!scanner.string(@"="))
            return nil;

        var srid = scanner.number(YES);

        if (srid !== 4326 || !scanner.string(@";"))
            return nil;
    }

    if (!scanner.string(@"POINT"))
        return nil;

    scanner.string(@"Z");

    if (!scanner.string(@"("))
        return nil;

    var longitude = scanner.number(NO),
        latitude = longitude != nil ? scanner.number(NO) : nil;

    if (longitude == nil || latitude == nil)
        return nil;

    var altitude = scanner.number(NO);

    if (!scanner.string(@")") || !scanner.atEnd())
        return nil;

    if (![self hasLatitude:latitude longitude:longitude] || (altitude != nil && !isFinite(altitude)))
        return nil;

    return [[self alloc] initWithLatitude:latitude longitude:longitude altitude:altitude];
}

- (CPString)wellKnownText
{
    var text = @"SRID=4326;POINT(" + OISCoordinateText(_longitude) + @" " + OISCoordinateText(_latitude);

    if (_altitude != nil)
        text += @" " + OISCoordinateText(_altitude);

    return text + @")";
}

// geography'SRID=4326;POINT(-122.3 47.6)'
- (CPString)URLLiteral
{
    return @"geography'" + [self wellKnownText] + @"'";
}

@end

@implementation ODataGeographyPointTransformer : CPValueTransformer

+ (Class)transformedValueClass
{
    return [CPData class];
}

+ (BOOL)allowsReverseTransformation
{
    return YES;
}

// A point, or an array of them (a Collection(Edm.GeographyPoint)).
- (id)transformedValue:(id)value
{
    if (value == nil)
        return nil;

    return [CPKeyedArchiver archivedDataWithRootObject:value];
}

- (id)reverseTransformedValue:(id)value
{
    if (value == nil || ![value isKindOfClass:[CPData class]])
        return nil;

    var decoded = nil;

    try
    {
        decoded = [CPKeyedUnarchiver unarchiveObjectWithData:value];
    }
    catch (exception)
    {
        return nil;
    }

    // PORT: what ODataKit's secure unarchiving allows (points, arrays,
    // CPNull), asked of what was read, there being no secure coding here.
    if ([decoded isKindOfClass:[ODataGeographyPoint class]])
        return decoded;

    if (![decoded isKindOfClass:[CPArray class]])
        return nil;

    for (var i = 0; i < [decoded count]; i++)
    {
        if (![decoded[i] isKindOfClass:[ODataGeographyPoint class]] && decoded[i] !== [CPNull null])
            return nil;
    }

    return decoded;
}

@end

// Under its name before any model asks for it. PORT: ODataKit registers
// it in +load, which Objective-J does not send; this runs as the file is
// loaded.
[CPValueTransformer setValueTransformer:[[ODataGeographyPointTransformer alloc] init] forName:ODataGeographyPointTransformerName];

// geo.distance as a CPExpression: the distance in metres between the
// points two expressions give, each a key path to a point attribute or a
// constant point; nil where either gives no point.
//
//   // Places?$filter=geo.distance(Location, geography'SRID=4326;POINT(-122.3 47.6)') lt 5000
//   var distance = [ODataGeoDistanceExpression expressionForDistanceFromKeyPath:@"location" toPoint:here];
//   [fetch setPredicate:[CPComparisonPredicate predicateWithLeftExpression:distance
//                                                          rightExpression:[CPExpression expressionForConstantValue:5000]
//                                                                 modifier:CPDirectPredicateModifier
//                                                                     type:CPLessThanPredicateOperatorType options:0]];
//   // &$orderby=geo.distance(Location, geography'SRID=4326;POINT(-122.3 47.6)')
//   [fetch setSortDescriptors:[[ODataSortDescriptor sortDescriptorWithExpression:distance ascending:YES]]];
//
// ODataIncrementalStore writes it into $filter and $orderby; the service's
// predicate builder makes one of a geo.distance it is asked. Evaluated in
// memory, as by -[CPArray filteredArrayUsingPredicate:], it measures
// (-[ODataGeographyPoint distanceToPoint:]). No store evaluates it as it
// is: a fetch request of another store that carries one is refused by that
// store. ODataStorePredicate says it as FreeCoreData's SQL stores take it.
@implementation ODataGeoDistanceExpression : CPExpression
{
    CPExpression _from @accessors(readonly, property=from);
    CPExpression _to @accessors(readonly, property=to);
}

+ (id)expressionForDistanceFrom:(CPExpression)from to:(CPExpression)to
{
    var e = [[self alloc] initWithExpressionType:CPFunctionExpressionType];

    [e _setFrom:from to:to];

    return e;
}

+ (id)expressionForDistanceFromKeyPath:(CPString)keyPath toPoint:(ODataGeographyPoint)point
{
    return [self expressionForDistanceFrom:[CPExpression expressionForKeyPath:keyPath] to:[CPExpression expressionForConstantValue:point]];
}

// PORT only: what ODataKit sets through the instance variables.
- (void)_setFrom:(CPExpression)from to:(CPExpression)to
{
    _from = from;
    _to = to;
}

+ (BOOL)supportsSecureCoding
{
    return YES;
}

// An end: a key path or a constant point, which is all it is made of.
+ (CPExpression)endIn:(CPCoder)coder named:(CPString)name
{
    var keyPath = [coder decodeObjectForKey:name + @"KeyPath"];

    if (keyPath)
        return [CPExpression expressionForKeyPath:keyPath];

    return [CPExpression expressionForConstantValue:[coder decodeObjectForKey:name + @"Point"]];
}

+ (void)encodeEnd:(CPExpression)end named:(CPString)name with:(CPCoder)coder
{
    if ([end expressionType] == CPKeyPathExpressionType)
        [coder encodeObject:[end keyPath] forKey:name + @"KeyPath"];
    else if ([end expressionType] == CPConstantValueExpressionType && [[end constantValue] isKindOfClass:[ODataGeographyPoint class]])
        [coder encodeObject:[end constantValue] forKey:name + @"Point"];
}

- (id)initWithCoder:(CPCoder)coder
{
    self = [super initWithExpressionType:CPFunctionExpressionType];

    if (!self)
        return nil;

    [self _setFrom:[ODataGeoDistanceExpression endIn:coder named:@"ODataFrom"] to:[ODataGeoDistanceExpression endIn:coder named:@"ODataTo"]];

    return self;
}

- (void)encodeWithCoder:(CPCoder)coder
{
    [ODataGeoDistanceExpression encodeEnd:_from named:@"ODataFrom" with:coder];
    [ODataGeoDistanceExpression encodeEnd:_to named:@"ODataTo" with:coder];
}

// Immutable, as expressions are.
- (id)copy
{
    return self;
}

- (CPString)function
{
    return @"geo.distance";
}

- (CPArray)arguments
{
    return [_from, _to];
}

- (BOOL)isEqual:(id)other
{
    if (other === self)
        return YES;

    if (![other isKindOfClass:[ODataGeoDistanceExpression class]])
        return NO;

    return [[other from] isEqual:_from] && [[other to] isEqual:_to];
}

- (CPString)description
{
    return @"geo.distance(" + [_from description] + @", " + [_to description] + @")";
}

- (CPString)predicateFormat
{
    return [self description];
}

// An end's point: a point, or the coordinates a composite attribute keeps.
- (ODataGeographyPoint)pointAt:(CPExpression)end object:(id)object context:(CPMutableDictionary)context
{
    var value = [end expressionValueWithObject:object context:context];

    if ([value isKindOfClass:[ODataGeographyPoint class]])
        return value;

    return [ODataGeographyPoint pointWithCoordinates:value];
}

- (id)expressionValueWithObject:(id)object context:(CPMutableDictionary)context
{
    var from = [self pointAt:_from object:object context:context],
        to = [self pointAt:_to object:object context:context];

    return from && to ? [from distanceToPoint:to] : nil;
}

@end
