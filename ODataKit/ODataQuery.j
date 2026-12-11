/*
 * ODataQuery.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataIncrementalStore/ODataQuery.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

@import <Foundation/Foundation.j>

// LATER: ODataQuery

// Part of a fetch request's predicate written in OData: a $filter
// expression, sent as it is, ANDed, ORed or negated with the rest, which
// the store translates. For what a predicate cannot say, in a fetch that
// otherwise can (sorted, batched, in a CPFetchedResultsController):
//
//   // Sales?$filter=(Amount mul 3 ge $these/aggregate(Amount with sum)) and (ID gt 2)
//   [fetch setPredicate:[CPCompoundPredicate andPredicateWithSubpredicates:[
//     [ODataFilterPredicate predicateWithFilter:@"Amount mul 3 ge $these/aggregate(Amount with sum)"],
//     [CPPredicate predicateWithFormat:@"id > 2"] ]]];
//
// The service evaluates it; in memory it holds for no object (an object
// the service has not given cannot answer it), so a fetch that includes
// the context's unsaved objects leaves them out.
@implementation ODataFilterPredicate : CPPredicate
{
    CPString _filter @accessors(getter=filter);
}

+ (id)predicateWithFilter:(CPString)filter
{
    var predicate = [[self alloc] init];

    predicate._filter = [filter copy];

    return predicate;
}

+ (BOOL)supportsSecureCoding
{
    return YES;
}

// Archived as itself: gnustep-base's NSPredicate archives its subclasses
// as NSPredicate, as a class cluster would.
- (Class)classForCoder
{
    return [self class];
}

- (Class)classForKeyedArchiver
{
    return [self class];
}

- (id)initWithCoder:(CPCoder)coder
{
    self = [super init];

    if (!self)
        return nil;

    _filter = [coder decodeObjectForKey:@"ODataFilter"];

    return _filter ? self : nil;
}

- (void)encodeWithCoder:(CPCoder)coder
{
    [coder encodeObject:[self filter] forKey:@"ODataFilter"];
}

// Immutable, as predicates are.
- (id)copy
{
    return self;
}

- (BOOL)isEqual:(id)other
{
    return [other isKindOfClass:[ODataFilterPredicate class]] && [[other filter] isEqualToString:[self filter]];
}

- (unsigned)hash
{
    return [[self filter] hash];
}

- (CPString)predicateFormat
{
    return [CPString stringWithFormat:@"ODATA_FILTER(%@)", [self filter]];
}

- (CPString)description
{
    return [self predicateFormat];
}

- (BOOL)evaluateWithObject:(id)object
{
    return NO;
}

- (BOOL)evaluateWithObject:(id)object substitutionVariables:(CPDictionary)variables
{
    return NO;
}

@end
