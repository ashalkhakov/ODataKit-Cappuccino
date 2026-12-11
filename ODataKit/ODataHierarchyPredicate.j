/*
 * ODataHierarchyPredicate.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataIncrementalStore/ODataHierarchyPredicate.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// ODataIncrementalStore — a recursive hierarchy in a fetch request.
//
// A recursive hierarchy (OData Data Aggregation section 5.5.1) is declared
// on an entity type by Aggregation.RecursiveHierarchy with a qualifier: the
// NodeProperty that identifies a node, and the ParentNavigationProperty to
// its parents. A model built from $metadata keeps it in the entity's
// userInfo (OData.annotations); a model of one's own says it there too.
//
// This predicate asks where a node is in one: whether it is a node, a root,
// a leaf, an ancestor or a descendant of another node (within a distance,
// and itself too where includeSelf), or its sibling. Anywhere in a fetch's
// predicate, it is sent as the Aggregation function in $filter, at a
// service that has Data Aggregation (Aggregation.ApplySupported):
//
//   // SalesOrganizations?$filter=Org.OData.Aggregation.V1.isdescendant(
//   //   HierarchyNodes=$root/SalesOrganizations,HierarchyQualifier='SalesOrgHierarchy',
//   //   Node=ID,Ancestor='EMEA')
//   [fetch setPredicate:[ODataHierarchyPredicate predicateWithTest:ODataHierarchyIsDescendant
//                                                        hierarchy:@"SalesOrgHierarchy" node:@"EMEA"]];
//
// The node tested is the fetched object's, or, through nodeKeyPath, one
// it reaches (a sale's organization: salesOrganization.id), as the
// identifier at that key path.
//
// Evaluated in memory, it walks the parent relationship in the object's
// context, reading the nodes it needs there, as the service walks it.

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>

@import "ODataPropertyMapper.j"

ODataHierarchyIsNode = 0;        // isnode
ODataHierarchyIsRoot = 1;        // isroot: no parent
ODataHierarchyIsLeaf = 2;        // isleaf: no child
ODataHierarchyIsAncestor = 3;    // isancestor: of node
ODataHierarchyIsDescendant = 4;  // isdescendant: of node
ODataHierarchyIsSibling = 5;     // issibling: of node, a parent in common, or both roots

// The node with an identifier, read in the context.
var OISNodeWithIdentifier = function(/* id */ identifier, /* CPEntityDescription */ entity, /* CPString */ keyPath, /* CPManagedObjectContext */ context)
{
    if (!identifier || identifier === [CPNull null] || !context)
        return nil;

    var fetch = [[CPFetchRequest alloc] init];

    [fetch setEntity:entity];
    [fetch setPredicate:[CPComparisonPredicate predicateWithLeftExpression:[CPExpression expressionForKeyPath:keyPath]
                                                           rightExpression:[CPExpression expressionForConstantValue:identifier]
                                                                  modifier:CPDirectPredicateModifier type:CPEqualToPredicateOperatorType options:0]];
    [fetch setFetchLimit:1];

    return [[context executeFetchRequest:fetch error:nil] firstObject];
};

var OISParentsOf = function(/* CPManagedObject */ node, /* CPRelationshipDescription */ parent)
{
    var related = [node valueForKey:[parent name]];

    if (!related)
        return [];

    return [parent isToMany] ? [related allObjects] : [related];
};

// Along the parents from a node, within the distance (0: any), each once.
var OISAncestorsOf = function(/* CPManagedObject */ node, /* CPRelationshipDescription */ parent, /* unsigned */ distance)
{
    var found = [CPMutableArray array],
        seen = [CPMutableSet setWithObject:node],
        level = [node];

    for (var step = 1; [level count] && (!distance || step <= distance); step++)
    {
        var next = [CPMutableArray array];

        for (var i = 0; i < [level count]; i++)
        {
            var parents = OISParentsOf(level[i], parent);

            for (var j = 0; j < [parents count]; j++)
            {
                var up = parents[j];

                if ([seen containsObject:up])
                    continue;

                [seen addObject:up];
                [found addObject:up];
                [next addObject:up];
            }
        }

        level = next;
    }

    return found;
};

@implementation ODataHierarchyPredicate : CPPredicate
{
    int      _test @accessors(property=test);
    CPString _qualifier @accessors(property=qualifier);
    id       _node @accessors(property=node);
    CPString _nodeKeyPath @accessors(property=nodeKeyPath);
    unsigned _maxDistance @accessors(property=maxDistance);
    BOOL     _includeSelf @accessors(property=includeSelf);
}

// node: the other node's identifier, for an ancestor, a descendant or a
// sibling; nil for the rest.
+ (id)predicateWithTest:(int)test hierarchy:(CPString)qualifier node:(id)node
{
    return [self predicateWithTest:test hierarchy:qualifier node:node nodeKeyPath:nil maxDistance:0 includeSelf:NO];
}

// maxDistance 0: any.
+ (id)predicateWithTest:(int)test hierarchy:(CPString)qualifier node:(id)node
            nodeKeyPath:(CPString)nodeKeyPath maxDistance:(unsigned)maxDistance includeSelf:(BOOL)includeSelf
{
    var predicate = [[self alloc] init];

    [predicate setTest:test];
    [predicate setQualifier:qualifier];
    [predicate setNode:node];
    [predicate setNodeKeyPath:nodeKeyPath];
    [predicate setMaxDistance:maxDistance];
    [predicate setIncludeSelf:includeSelf];

    return predicate;
}

// The Aggregation function's name: isnode, isroot, ...
- (CPString)functionName
{
    switch ([self test])
    {
        case ODataHierarchyIsNode: return @"isnode";
        case ODataHierarchyIsRoot: return @"isroot";
        case ODataHierarchyIsLeaf: return @"isleaf";
        case ODataHierarchyIsAncestor: return @"isancestor";
        case ODataHierarchyIsDescendant: return @"isdescendant";
        case ODataHierarchyIsSibling: return @"issibling";
    }

    return @"isnode";
}

// The hierarchy with the qualifier in a model: the entity its annotation
// is on, the key path of its node identifier, and the parent relationship;
// nil for none.
+ (CPEntityDescription)entityOfHierarchy:(CPString)qualifier model:(CPManagedObjectModel)model mapper:(ODataPropertyMapper)mapper
                             nodeKeyPath:(@ref)nodeKeyPath parent:(@ref)parent
{
    var term = @"Org.OData.Aggregation.V1.RecursiveHierarchy#" + qualifier,
        entities = [model entities];

    for (var e = 0; e < [entities count]; e++)
    {
        var entity = entities[e],
            record = [[mapper annotationsOfProperty:nil entity:entity] objectForKey:term];

        if (![record isKindOfClass:[CPDictionary class]])
            continue;

        var node = [record objectForKey:@"NodeProperty"],
            up = [record objectForKey:@"ParentNavigationProperty"],
            nodePath = [node isKindOfClass:[CPDictionary class]] ? [node objectForKey:@"$PropertyPath"] : node,
            parentPath = [up isKindOfClass:[CPDictionary class]] ? ([up objectForKey:@"$NavigationPropertyPath"] || [up objectForKey:@"$PropertyPath"]) : up;

        if (![nodePath isKindOfClass:[CPString class]] || ![parentPath isKindOfClass:[CPString class]])
            return nil;

        // The node property's key path, through to-one relationships.
        var keys = [CPMutableArray array],
            at = entity,
            property = nil,
            wires = [nodePath componentsSeparatedByString:@"/"];

        for (var i = 0; i < [wires count]; i++)
        {
            property = at ? [mapper propertyForWireName:wires[i] entity:at] : nil;

            if (!property)
                return nil;

            [keys addObject:[property name]];

            var through = [property isKindOfClass:[CPRelationshipDescription class]] ? property : nil;

            if ([through isToMany])
                return nil;

            at = [through destinationEntity];
        }

        var relationship = [mapper propertyForWireName:parentPath entity:entity];

        if (![property isKindOfClass:[CPAttributeDescription class]] || ![relationship isKindOfClass:[CPRelationshipDescription class]])
            return nil;

        if (nodeKeyPath)
            @deref(nodeKeyPath) = [keys componentsJoinedByString:@"."];

        if (parent)
            @deref(parent) = relationship;

        return entity;
    }

    return nil;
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

    _test = [coder decodeIntForKey:@"ODataTest"];
    _qualifier = [coder decodeObjectForKey:@"ODataQualifier"];
    _node = [coder decodeObjectForKey:@"ODataNode"];
    _nodeKeyPath = [coder decodeObjectForKey:@"ODataNodeKeyPath"];
    _maxDistance = [coder decodeIntForKey:@"ODataMaxDistance"];
    _includeSelf = [coder decodeBoolForKey:@"ODataIncludeSelf"];

    return _qualifier ? self : nil;
}

- (void)encodeWithCoder:(CPCoder)coder
{
    [coder encodeInt:[self test] forKey:@"ODataTest"];
    [coder encodeObject:[self qualifier] forKey:@"ODataQualifier"];

    if ([self node])
        [coder encodeObject:[self node] forKey:@"ODataNode"];

    if ([self nodeKeyPath])
        [coder encodeObject:[self nodeKeyPath] forKey:@"ODataNodeKeyPath"];

    [coder encodeInt:[self maxDistance] forKey:@"ODataMaxDistance"];
    [coder encodeBool:[self includeSelf] forKey:@"ODataIncludeSelf"];
}

// Immutable, as predicates are.
- (id)copy
{
    return self;
}

- (BOOL)isEqual:(id)other
{
    if (![other isKindOfClass:[ODataHierarchyPredicate class]])
        return NO;

    var p = other;

    return [p test] == [self test] && [[p qualifier] isEqualToString:[self qualifier]] && ([p node] == [self node] || [[p node] isEqual:[self node]]) &&
           ([p nodeKeyPath] == [self nodeKeyPath] || [[p nodeKeyPath] isEqualToString:[self nodeKeyPath]]) &&
           ([p maxDistance] || 0) == ([self maxDistance] || 0) && !![p includeSelf] == !![self includeSelf];
}

- (unsigned)hash
{
    return [self test] ^ [[self qualifier] hash] ^ [[self node] hash];
}

- (CPString)predicateFormat
{
    var parts = [CPMutableArray arrayWithObject:[self qualifier]];

    if ([self nodeKeyPath])
        [parts addObject:[self nodeKeyPath]];

    if ([self node])
        [parts addObject:[CPString stringWithFormat:@"%@", [self node]]];

    if ([self maxDistance])
        [parts addObject:[CPString stringWithFormat:@"within %d", [self maxDistance]]];

    if ([self includeSelf])
        [parts addObject:@"or itself"];

    return [CPString stringWithFormat:@"ODATA_%@(%@)", [[self functionName] uppercaseString], [parts componentsJoinedByString:@", "]];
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
    var managed = [object isKindOfClass:[CPManagedObject class]] ? object : nil,
        context = [managed managedObjectContext],
        nodeKeyPath = nil,
        parent = nil,
        entity = [ODataHierarchyPredicate entityOfHierarchy:[self qualifier] model:[[managed entity] managedObjectModel]
                                                     mapper:[[ODataPropertyMapper alloc] init]
                                                nodeKeyPath:@ref(nodeKeyPath) parent:@ref(parent)];

    if (!entity || !context)
        return NO;

    var identifier = [object valueForKeyPath:[self nodeKeyPath] || nodeKeyPath],
        node = [self nodeKeyPath] ? OISNodeWithIdentifier(identifier, entity, nodeKeyPath, context)
                                  : ([[managed entity] isKindOfEntity:entity] ? managed : nil);

    if (!node)
        return NO;

    switch ([self test])
    {
        case ODataHierarchyIsNode:
            return YES;

        case ODataHierarchyIsRoot:
            return [OISParentsOf(node, parent) count] == 0;

        case ODataHierarchyIsLeaf:
            var children = [[CPFetchRequest alloc] init];

            [children setEntity:entity];
            [children setPredicate:[CPPredicate predicateWithFormat:[parent isToMany] ? @"ANY %K == %@" : @"%K == %@", [parent name], node]];

            return [context countForFetchRequest:children error:nil] == 0;

        case ODataHierarchyIsDescendant:
            if ([self includeSelf] && [identifier isEqual:[self node]])
                return YES;

            var ancestors = OISAncestorsOf(node, parent, [self maxDistance]);

            for (var i = 0; i < [ancestors count]; i++)
            {
                if ([[ancestors[i] valueForKeyPath:nodeKeyPath] isEqual:[self node]])
                    return YES;
            }

            return NO;

        case ODataHierarchyIsAncestor:
            if ([self includeSelf] && [identifier isEqual:[self node]])
                return YES;

            var descendant = OISNodeWithIdentifier([self node], entity, nodeKeyPath, context);

            return !!descendant && [OISAncestorsOf(descendant, parent, [self maxDistance]) containsObject:node];

        case ODataHierarchyIsSibling:
            var other = OISNodeWithIdentifier([self node], entity, nodeKeyPath, context);

            if (!other || other === node)
                return NO;

            var mine = OISParentsOf(node, parent),
                theirs = OISParentsOf(other, parent);

            if (![mine count] && ![theirs count])
                return YES;

            for (var i = 0; i < [mine count]; i++)
            {
                if ([theirs containsObject:mine[i]])
                    return YES;
            }

            return NO;
    }

    return NO;
}

@end
