/*
 * OISValuesExpression.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataKit/OISValuesExpression.h, with the
 * class's implementation, which is in ODataPredicateBuilder.m there.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// An attribute's collection of values, inside a predicate.
//
// PORT: a file of its own, where ODataKit has a private header: the
// builder and ODataStorePredicate both use the class.

@import <Foundation/Foundation.j>

// An attribute's collection of values, as an array whatever the attribute
// holds: none for nil (OData has no null collection, Part 3 section 7.2.1:
// an attribute never given one is the empty one), so that counting it, and
// a SUBQUERY over it, never meet nil. Evaluated in memory only; what a
// store takes in its place, ODataStorePredicate says.
@implementation OISValuesExpression : CPExpression
{
    CPExpression _source @accessors(property=source);
    // The elements' type: Edm.String of a Collection(Edm.String).
    CPString     _elementTypeName @accessors(copy, property=elementTypeName);
}

+ (id)valuesOf:(CPExpression)source elementType:(CPString)elementTypeName
{
    var e = [[self alloc] initWithExpressionType:CPFunctionExpressionType];

    [e setSource:source];
    [e setElementTypeName:elementTypeName];

    return e;
}

// Immutable, as expressions are.
- (id)copy
{
    return self;
}

- (CPString)function
{
    return @"values:";
}

- (CPArray)arguments
{
    return [_source];
}

- (CPString)description
{
    return @"values(" + [_source description] + @")";
}

- (CPString)predicateFormat
{
    return [self description];
}

- (id)expressionValueWithObject:(id)object context:(CPMutableDictionary)context
{
    var value = nil;

    try
    {
        value = [_source expressionValueWithObject:object context:context];
    }
    catch (exception)
    {
        value = nil;
    }

    if (value == nil)
        return [];

    if ([value isKindOfClass:[CPArray class]])
        return value;

    if ([value isKindOfClass:[CPOrderedSet class]])
        return [value array];

    if ([value isKindOfClass:[CPSet class]])
        return [value allObjects];

    return [];
}

@end
