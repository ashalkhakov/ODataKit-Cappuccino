/*
 * OISNames.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataKit/OISNames.h (the functions it
 * declares are defined in ODataKit's Source/ODataKit/ODataExpression.m).
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Names the builders write as they are given, checked against what OData's
// grammar allows in their place (ODataExpression.j): ODataKit's own.
//
// ODataKit declares these in a header and defines them in
// ODataExpression.m. There are no headers here, and ODataApply.j needs
// them as ODataExpression.j does, so they are defined in this file.

@import <Foundation/Foundation.j>

@import "ODataError.j"

// PORT: what ODataKit asks NSCharacterSet, asked of regular expressions.
// +whitespaceCharacterSet is Unicode's Zs and the tab,
// +whitespaceAndNewlineCharacterSet those and the line ends;
// +letterCharacterSet is L* and M*, +alphanumericCharacterSet those and N*.
var OISWhitespace = "\\t \\u00a0\\u1680\\u2000-\\u200a\\u202f\\u205f\\u3000",
    OISTrimPattern = new RegExp("^[" + OISWhitespace + "]+|[" + OISWhitespace + "]+$", "g"),
    OISSpacePattern = new RegExp("^[" + OISWhitespace + "\\n\\v\\f\\r\\u0085\\u2028\\u2029]$"),
    OISLetterPattern = new RegExp("^[\\p{L}\\p{M}]$", "u"),
    OISAlphanumericPattern = new RegExp("^[\\p{L}\\p{M}\\p{N}]$", "u");

// PORT: -stringByTrimmingCharactersInSet: of +whitespaceCharacterSet, which
// Cappuccino's CPString has not; nil for nil.
function OISTrimmed(text)
{
    return text == nil ? nil : text.replace(OISTrimPattern, "");
}

// PORT: whether a character (a string of one) is of
// +whitespaceAndNewlineCharacterSet.
function OISIsSpace(c)
{
    return OISSpacePattern.test(c);
}

// An OData identifier (Part 2 section 4.3): a letter or _, then letters,
// digits and _, 128 at most.
function OISIsODataIdentifier(name)
{
    if (typeof name !== "string" || name.length == 0 || name.length > 128)
        return NO;

    // A UTF-16 unit at a time, as ODataKit reads unichars: half of a
    // surrogate pair is no letter.
    for (var i = 0; i < name.length; i++)
    {
        var c = name.charAt(i);

        if (c === "_")
            continue;

        if (!(i == 0 ? OISLetterPattern : OISAlphanumericPattern).test(c))
            return NO;
    }

    return YES;
}

// Identifiers joined by dots, two or more: NS.Type, Edm.String.
function OISIsQualifiedName(name)
{
    if (typeof name !== "string")
        return NO;

    var parts = name.split(".");

    if (parts.length < 2)
        return NO;

    for (var i = 0; i < parts.length; i++)
    {
        if (!OISIsODataIdentifier(parts[i]))
            return NO;
    }

    return YES;
}

// A segment of a path: a property, or a cast or bound operation (a
// qualified name).
function OISIsPathSegment(name)
{
    return OISIsODataIdentifier(name) || OISIsQualifiedName(name);
}

// allowed, or NO and the error (a @ref, or nil) an
// ODataIncrementalStoreErrorInvalidName: "name" is not what (a member name,
// an OData identifier).
function OISCheckName(allowed, what, name, error)
{
    if (allowed)
        return YES;

    if (error)
        @deref(error) = OISError(ODataIncrementalStoreErrorInvalidName, "\"" + (name != nil ? [name description] : "(nil)") + "\" is not " + what);

    return NO;
}

// Each of path's names a path segment (and one at least); with star, the
// last may be * (alone, or after a cast: NS.Type/*), and with namespaceStar
// NS.* (every operation of a namespace): $select's.
function OISCheckPath(path, what, star, namespaceStar, error)
{
    if (!Array.isArray(path) || !path.length)
        return OISCheckName(NO, what, path != nil ? [path description] : nil, error);

    for (var i = 0; i < path.length; i++)
    {
        var name = path[i],
            last = i + 1 == path.length,
            // * last (alone, or after a cast: NS.Type/*); NS.*, a namespace's
            // operations, last.
            every = last && typeof name === "string" &&
                    ((star && name === "*") ||
                     (namespaceStar && [name hasSuffix:@".*"] && OISIsPathSegment(name.substring(0, name.length - 2))));

        if (!every && !OISCheckName(OISIsPathSegment(name), what, name, error))
            return NO;
    }

    return YES;
}
