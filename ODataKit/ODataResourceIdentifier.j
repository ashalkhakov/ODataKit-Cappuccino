/*
 * ODataResourceIdentifier.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataIncrementalStore/ODataResourceIdentifier.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>

OISKeyLiteral = function(value)
{
    if (typeof value === "number" || typeof value === "boolean")
        return [value stringValue];

    if (value != nil && value.isa && [value isKindOfClass:[CPUUID class]])
        return [value UUIDString];

    // JSON's own object or array has no description to ask for.
    var s = value == nil ? @"" : (value.isa ? [value description] : String(value));

    s = s.split(@"'").join(@"''");

    return @"'" + s + @"'";
};

// A literal as it goes into a path segment: percent-encoded, except for
// what RFC 3986 allows in a segment and OData's key syntax uses (quotes,
// parentheses, '=' and ','). A key with a space, '/', '#', '?' or
// non-ASCII text used to make an invalid URL, or the wrong one.
var OISPathEncode = function(/* CPString */ literal)
{
    // The UTF-8 bytes, each as %XX; encodeURIComponent keeps the
    // letters, the digits and -_.!~*'() and the rest of what is kept is
    // put back.
    return encodeURIComponent(literal).replace(/%(3D|2C|3A|40|24|3B)/g, function(escaped)
    {
        return decodeURIComponent(escaped);
    });
};

// A value as JSON, an object's keys in order: the one spelling of a
// reference. CPDictionary and CPArray as JSON's object and array.
var OISSortedJSON = function(value)
{
    if (value == nil)
        return @"null";

    if (Array.isArray(value))
    {
        var items = [];

        for (var i = 0; i < value.length; i++)
            items.push(OISSortedJSON(value[i]));

        return @"[" + items.join(@",") + @"]";
    }

    if (typeof value === "object")
    {
        var dictionary = !!value.isa && [value isKindOfClass:[CPDictionary class]],
            keys = (dictionary ? [value allKeys] : Object.keys(value)).slice().sort(),
            members = [];

        if (value.isa && !dictionary)
            return JSON.stringify([value description]);

        for (var i = 0; i < keys.length; i++)
            members.push(JSON.stringify(keys[i]) + @":" + OISSortedJSON(dictionary ? [value objectForKey:keys[i]] : value[keys[i]]));

        return @"{" + members.join(@",") + @"}";
    }

    return JSON.stringify(value);
};

@implementation ODataResourceIdentifier : CPObject
{
    CPString     _entitySet    @accessors(property=entitySet);
    CPDictionary _keys         @accessors(property=keys);
    // Keys whose value is already an OData literal and goes into the path
    // unquoted: a Guid, a date. Every other string key is quoted.
    CPSet        _unquotedKeys @accessors(property=unquotedKeys);
}

- (id)initWithEntitySet:(CPString)entitySet keys:(CPDictionary)keys
{
    if (self = [super init])
    {
        _entitySet = entitySet;
        _keys = keys ? [CPDictionary dictionaryWithDictionary:keys] : @{};
        _unquotedKeys = [CPSet set];
    }

    return self;
}

// With keyAsSegment, a single-part key as a segment of its own, its value
// written bare (Part 2 section 4.3.6): Products/1, People/russellwhyte.
// A compound key keeps the canonical form.
//
// A key as a segment where it reads as nothing else: not one a service
// could read as a cast or an operation (a '.', as in an email address or
// a decimal), a system segment ('$'), a path ('/'), a key predicate or a
// call ('(', ')'), or no segment at all (empty). Those go in parentheses,
// Set('anna@example.org'), which every service reads alike (#47).
- (CPString)pathWithKeyAsSegment:(BOOL)keyAsSegment
{
    if (!keyAsSegment || [_keys count] != 1)
        return [self path];

    var value = [_keys allValues][0],
        bare = typeof value === "string" ? value : OISKeyLiteral(value);

    if (!bare.length || /[.\/$()]/.test(bare))
        return [self path];

    return _entitySet + @"/" + OISPathEncode(bare);
}

// The canonical path: Products(1), OrderItems(OrderID=1,ItemNo=2).
- (CPString)path
{
    if ([_keys count] == 1)
    {
        var name = [_keys allKeys][0];

        return _entitySet + @"(" + [self literalForKey:name] + @")";
    }

    var parts = [],
        names = [_keys allKeys].slice().sort();

    for (var i = 0; i < names.length; i++)
        parts.push(names[i] + @"=" + [self literalForKey:names[i]]);

    return _entitySet + @"(" + parts.join(@",") + @")";
}

- (CPString)literalForKey:(CPString)name
{
    var value = [_keys objectForKey:name];

    if ([_unquotedKeys containsObject:name] && typeof value === "string")
        return OISPathEncode(value);

    return OISPathEncode(OISKeyLiteral(value));
}

// "unquoted" only when there are any, so the reference of an object with
// plain keys, and so its object ID, is what it always was.
- (CPDictionary)dictionary
{
    if (![_unquotedKeys count])
        return @{ @"set": _entitySet, @"keys": _keys };

    var unquoted = [_unquotedKeys allObjects].slice().sort();

    return @{ @"set": _entitySet, @"keys": _keys, @"unquoted": unquoted };
}

/* Opaque reference stored inside CPManagedObjectID, which uniques on it.
   PORT: a CPString where ODataKit has NSData: the JSON of -dictionary
   with its keys in order, which is what ODataKit's data holds. */
- (CPString)data
{
    return OISSortedJSON([self dictionary]);
}

/* The identifier a reference is of: an identifier, the string -data
   gives, or a dictionary as -dictionary gives (a CPDictionary, or the
   plain object its JSON parses into). */
+ (id)identifierFromReference:(id)ref
{
    // JSON's own object answers no message.
    var object = ref != nil && !!ref.isa;

    if (object && [ref isKindOfClass:[ODataResourceIdentifier class]])
        return ref;

    if (typeof ref === "string")
    {
        var json = nil;

        try
        {
            json = JSON.parse(ref);
        }
        catch (exception)
        {
            return nil;
        }

        // A string in JSON is no reference, and would be asked again.
        return typeof json === "string" ? nil : [self identifierFromReference:json];
    }

    if (object && [ref isKindOfClass:[CPDictionary class]])
    {
        if ([ref objectForKey:@"set"] && [ref objectForKey:@"keys"])
        {
            var keys = [ref objectForKey:@"keys"],
                identifier = [[ODataResourceIdentifier alloc] initWithEntitySet:[ref objectForKey:@"set"]
                                                                           keys:keys.isa ? keys : [CPDictionary dictionaryWithJSObject:keys]];

            if (Array.isArray([ref objectForKey:@"unquoted"]))
                [identifier setUnquotedKeys:[CPSet setWithArray:[ref objectForKey:@"unquoted"]]];

            return identifier;
        }

        return nil;
    }

    // JSON's own object.
    if (ref != nil && typeof ref === "object" && !Array.isArray(ref) && !object)
        return [self identifierFromReference:[CPDictionary dictionaryWithJSObject:ref]];

    return nil;
}

@end
