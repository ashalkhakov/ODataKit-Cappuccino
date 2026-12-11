/*
 * ODataTemporalPredicate.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataIncrementalStore/ODataTemporalPredicate.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// ODataIncrementalStore — application time in a fetch request.
//
// A timeline entity set (OData-Temporal; Temporal.ApplicationTimeSupport
// in $metadata, which a model built from it keeps in the entity's userInfo
// as OData.periodStart and the rest) has a row per time slice. This
// predicate asks for the slices valid at a point, or overlapping an
// interval: $at, or $from with $to (closed-open) or $toInclusive
// (closed-closed), or $from alone. As the fetch's predicate, or ANDed at
// its top, it is sent as those query options beside the $filter the rest
// makes:
//
//   // Departments?$at=2012-03-01&$filter=ID eq 'D08'
//   [fetch setPredicate:[CPCompoundPredicate andPredicateWithSubpredicates:[
//     [ODataTemporalPredicate predicateAt:march], [CPPredicate predicateWithFormat:@"department == 'D08'"] ]]];
//
// Anywhere else, or on an entity without a period, the fetch fails with
// ODataIncrementalStoreErrorUnsupportedPredicate. Evaluated in memory it
// compares the object's period, as the service would.

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>

@import "ODataPropertyMapper.j"

@implementation ODataTemporalPredicate : CPPredicate
{
    CPDate _at @accessors(property=at);
    CPDate _from @accessors(property=from);
    CPDate _to @accessors(property=to);
    BOOL   _toInclusive @accessors(property=toInclusive);
}

+ (id)predicateAt:(CPDate)date
{
    var predicate = [[self alloc] init];

    [predicate setAt:date];

    return predicate;
}

// to nil: from on, with no end.
+ (id)predicateFrom:(CPDate)from to:(CPDate)to
{
    var predicate = [[self alloc] init];

    [predicate setFrom:from];
    [predicate setTo:to];

    return predicate;
}

+ (id)predicateFrom:(CPDate)from toInclusive:(CPDate)to
{
    var predicate = [self predicateFrom:from to:to];

    [predicate setToInclusive:YES];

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

    _at = [coder decodeObjectForKey:@"ODataAt"];
    _from = [coder decodeObjectForKey:@"ODataFrom"];
    _to = [coder decodeObjectForKey:@"ODataTo"];
    _toInclusive = [coder decodeBoolForKey:@"ODataToInclusive"];

    return _at || _from ? self : nil;
}

- (void)encodeWithCoder:(CPCoder)coder
{
    if ([self at])
        [coder encodeObject:[self at] forKey:@"ODataAt"];

    if ([self from])
        [coder encodeObject:[self from] forKey:@"ODataFrom"];

    if ([self to])
        [coder encodeObject:[self to] forKey:@"ODataTo"];

    [coder encodeBool:[self toInclusive] forKey:@"ODataToInclusive"];
}

// Immutable, as predicates are.
- (id)copy
{
    return self;
}

- (BOOL)isEqual:(id)other
{
    if (![other isKindOfClass:[ODataTemporalPredicate class]])
        return NO;

    var p = other;

    return ([p at] == [self at] || [[p at] isEqual:[self at]]) && ([p from] == [self from] || [[p from] isEqual:[self from]]) &&
           ([p to] == [self to] || [[p to] isEqual:[self to]]) && !![p toInclusive] == !![self toInclusive];
}

- (unsigned)hash
{
    return [[self at] hash] ^ [[self from] hash] ^ [[self to] hash];
}

- (CPString)predicateFormat
{
    if ([self at])
        return [CPString stringWithFormat:@"ODATA_AT(%@)", [self at]];

    return [CPString stringWithFormat:@"ODATA_FROM(%@, %@%@)", [self from], [self toInclusive] ? @"inclusive " : @"", [self to] || @"no end"];
}

- (CPString)description
{
    return [self predicateFormat];
}

- (BOOL)evaluateWithObject:(id)object
{
    return [self evaluateWithObject:object substitutionVariables:nil];
}

// The object's period against the point or interval: closed-open, or
// closed-closed where the entity says so; no end (or 9999-12-31), none.
- (BOOL)evaluateWithObject:(id)object substitutionVariables:(CPDictionary)variables
{
    var entity = [object isKindOfClass:[CPManagedObject class]] ? [object entity] : nil;

    while ([entity superentity])
        entity = [entity superentity];

    var startName = [[entity userInfo] objectForKey:ODataUserInfoPeriodStart],
        endName = [[entity userInfo] objectForKey:ODataUserInfoPeriodEnd];

    if (!startName || !endName)
        return NO;

    var start = [object valueForKey:startName],
        end = [object valueForKey:endName];

    if (![start isKindOfClass:[CPDate class]])
        return NO;

    if ([end isKindOfClass:[CPDate class]] && [end timeIntervalSinceReferenceDate] >= 252423907200.0)
        end = nil;  // 9999-12-31

    var closed = [[entity userInfo] objectForKey:ODataUserInfoClosedClosedPeriods],
        closedClosed = [closed isEqual:@"YES"] || closed === YES,
        from = [self at] || [self from],
        to = [self at] || [self to],
        inclusive = [self at] ? YES : [self toInclusive];

    // Ends after the interval begins ...
    if (end && !(closedClosed ? [end compare:from] != CPOrderedAscending : [end compare:from] == CPOrderedDescending))
        return NO;

    // ... and begins before it ends.
    if (to && !(inclusive ? [start compare:to] != CPOrderedDescending : [start compare:to] == CPOrderedAscending))
        return NO;

    return YES;
}

@end
