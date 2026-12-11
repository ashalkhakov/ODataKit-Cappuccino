/*
 * ODataSearchPredicate.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataIncrementalStore/ODataSearchPredicate.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// ODataIncrementalStore — $search in a fetch request.
//
// $search (Part 2 section 5.1.7) is a service's own free-text search:
// words and "phrases", with AND, OR, NOT and parentheses. What a word
// matches is the service's to say; there is no predicate for it, so this
// is one. As the fetch's predicate, or ANDed at its top with others, it is
// sent as $search beside the $filter the rest makes:
//
//   // Products?$search=tea OR coffee&$filter=UnitPrice lt 20
//   [fetch setPredicate:[CPCompoundPredicate andPredicateWithSubpredicates:[
//     [ODataSearchPredicate predicateWithSearch:@"tea OR coffee"],
//     [CPPredicate predicateWithFormat:@"unitPrice < 20"] ]]];
//
// Anywhere else (under OR or NOT) it cannot be sent: the fetch fails with
// ODataIncrementalStoreErrorUnsupportedPredicate. A set whose
// Capabilities.SearchRestrictions says it is not searchable fails it with
// ODataIncrementalStoreErrorNotAllowedByService.
//
// Evaluated in memory it looks for each word or phrase in the object's
// string attributes, regardless of case and diacritics: what ODataService
// does, and a guess at what another service does.

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>

@import "ODataExpression.j"

@implementation ODataSearchPredicate : CPPredicate
{
    ODataSearchExpression _search @accessors(getter=search);
}

// nil when the text is not a search expression.
+ (id)predicateWithSearch:(CPString)search error:(@ref)error
{
    var expression = [ODataSearchExpression searchWithString:search error:error];

    if (!expression)
        return nil;

    var predicate = [[self alloc] init];

    predicate._search = expression;

    return predicate;
}

// Raises CPInvalidArgumentException when it is not.
+ (id)predicateWithSearch:(CPString)search
{
    var error = nil,
        predicate = [self predicateWithSearch:search error:@ref(error)];

    if (!predicate)
        [CPException raise:CPInvalidArgumentException reason:[error localizedDescription]];

    return predicate;
}

+ (BOOL)supportsSecureCoding
{
    return YES;
}

- (id)initWithCoder:(CPCoder)coder
{
    self = [super init];

    if (!self)
        return nil;

    var text = [coder decodeObjectForKey:@"ODataSearch"] || @"";

    _search = [ODataSearchExpression searchWithString:text error:nil];

    return _search ? self : nil;
}

- (void)encodeWithCoder:(CPCoder)coder
{
    [coder encodeObject:[[self search] description] forKey:@"ODataSearch"];
}

// Immutable, as predicates are.
- (id)copy
{
    return self;
}

- (BOOL)isEqual:(id)other
{
    return [other isKindOfClass:[ODataSearchPredicate class]] &&
           [[[other search] description] isEqualToString:[[self search] description]];
}

- (unsigned)hash
{
    return [[[self search] description] hash];
}

- (CPString)predicateFormat
{
    return [CPString stringWithFormat:@"ODATA_SEARCH(%@)", [self search]];
}

- (CPString)description
{
    return [self predicateFormat];
}

- (BOOL)evaluateWithObject:(id)object
{
    return [self evaluateWithObject:object substitutionVariables:nil];
}

- (BOOL)evaluateWithObject:(id)object substitutionVariables:(CPDictionary)variables
{
    var texts = [CPMutableArray array],
        entity = [object isKindOfClass:[CPManagedObject class]] ? [object entity] : nil;

    if (entity)
    {
        var attributes = [[entity attributesByName] allValues];

        for (var i = 0; i < [attributes count]; i++)
        {
            var attribute = attributes[i];

            if ([attribute attributeType] != CPStringAttributeType)
                continue;

            var value = [object valueForKey:[attribute name]];

            if ([value isKindOfClass:[CPString class]])
                [texts addObject:value];
        }
    }
    else if ([object isKindOfClass:[CPDictionary class]])
    {
        var values = [object allValues];

        for (var i = 0; i < [values count]; i++)
        {
            if ([values[i] isKindOfClass:[CPString class]])
                [texts addObject:values[i]];
        }
    }

    return [[self search] matchesTexts:texts];
}

@end
