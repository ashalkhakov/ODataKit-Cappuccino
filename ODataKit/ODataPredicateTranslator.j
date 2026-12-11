/*
 * ODataPredicateTranslator.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataIncrementalStore/ODataPredicateTranslator.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>

@import "ODataError.j"
@import "ODataExpression.j"
@import "ODataApply.j"
@import "ODataPropertyMapper.j"
@import "ODataHierarchyPredicate.j"
@import "ODataQuery.j"

// LATER: ODataRegex
@class ODataRegex
@global ODataRegexLike
@global ODataRegexMatches
@global ODataRegexECMAScript
// LATER: ODataFunctionExpression (ODataFunctionExpression.j, which has
// ODataTheseExpression too). Each is asked for by name before it is named,
// so this file loads without them.
@class ODataFunctionExpression
@class ODataTheseExpression
@class ODataSchema

// The key properties of a saved object, by wire name (the keys of its
// ODataResourceIdentifier), or nil for an object the store does not know:
// ODataObjectKeysResolver, a function of the object ID that answers a
// CPDictionary.

// A table's entry: its own, not Object's (a key path may be "constructor").
var OISEntry = function(/* Object */ table, /* id */ key)
{
    return Object.prototype.hasOwnProperty.call(table, key) ? table[key] : nil;
};

// CAPPUCCINO: -[CPString compare:options:] takes CPNumericSearch and does
// not do it (it compares the strings as they are, so 10.0 is before 4.01).
// The comparison ODataKit asks NSNumericSearch for: runs of digits as
// numbers.
var OISCompareNumerically = function(/* CPString */ left, /* CPString */ right)
{
    var a = (left || @"").match(/\d+|\D+/g) || [],
        b = (right || @"").match(/\d+|\D+/g) || [];

    for (var i = 0; i < a.length && i < b.length; i++)
    {
        var digits = /^\d/.test(a[i]) && /^\d/.test(b[i]),
            x = digits ? parseInt(a[i], 10) : a[i],
            y = digits ? parseInt(b[i], 10) : b[i];

        if (x < y)
            return CPOrderedAscending;

        if (x > y)
            return CPOrderedDescending;
    }

    return a.length < b.length ? CPOrderedAscending : a.length > b.length ? CPOrderedDescending : CPOrderedSame;
};

// CAPPUCCINO: a key path with a dot in a format (category.name) is read as
// a key path expression of a key path expression (name, of category, of
// the evaluated object), and -keyPath answers its last step only, where
// Cocoa's answers category.name; and $s.city is one of the variable $s,
// SUBQUERY(...).@count one of the subquery. What a key path expression
// starts from (the evaluated object's expression, a variable's, a
// subquery's), and through keyPath the whole path from there.
var OISKeyPathStart = function(/* CPExpression */ expression, /* @ref */ keyPath)
{
    var path = nil,
        start = expression;

    while (start && [start expressionType] == CPKeyPathExpressionType)
    {
        path = path === nil ? [start keyPath] : [start keyPath] + @"." + path;
        start = [start operand];
    }

    if (keyPath)
        @deref(keyPath) = path;

    return start;
};

// A key path of the evaluated object (NSKeyPathExpressionType on Apple and
// in gnustep-base), and the whole of it.
OISIsKeyPathExpression = function(/* CPExpression */ expression)
{
    if (!expression || [expression expressionType] != CPKeyPathExpressionType)
        return NO;

    var start = OISKeyPathStart(expression, nil);

    return !start || [start expressionType] == CPEvaluatedObjectExpressionType;
};

OISKeyPathOfExpression = function(/* CPExpression */ expression)
{
    var keyPath = nil;

    OISKeyPathStart(expression, @ref(keyPath));

    return keyPath;
};

// CAPPUCCINO: $s in a format is read into a variable expression whose
// -variable is a key path expression (CPPredicateScanner hands
// +expressionForVariable: the expression it read after the $, not its
// name), and so is a SUBQUERY's -variable. The variable's name, either way.
var OISVariableName = function(/* CPExpression */ expression)
{
    var variable = [expression variable];

    return [variable isKindOfClass:[CPExpression class]] ? OISKeyPathOfExpression(variable) : variable;
};

// An expression that applies a key path to another (the variable of a
// SUBQUERY, $s.city, or the subquery itself, SUBQUERY(...).@count): on
// Apple a valueForKeyPath: function, in gnustep-base a key path
// composition, in Cappuccino a key path expression of it.
var OISKeyPathOn = function(/* CPExpression */ expression, /* @ref */ base, /* @ref */ keyPath)
{
    if ([expression expressionType] == CPFunctionExpressionType && [[expression function] isEqualToString:@"valueForKeyPath:"])
    {
        var argument = [[expression arguments] firstObject],
            path = nil;

        if (OISIsKeyPathExpression(argument))
            path = OISKeyPathOfExpression(argument);

        if (!path && [argument expressionType] == CPConstantValueExpressionType && [[argument constantValue] isKindOfClass:[CPString class]])
            path = [argument constantValue];

        if (!path)
            return NO;

        @deref(base) = [expression operand];
        @deref(keyPath) = path;

        return YES;
    }

    if ([expression expressionType] == CPKeyPathExpressionType)
    {
        var path = nil,
            start = OISKeyPathStart(expression, @ref(path));

        if (!start || [start expressionType] == CPEvaluatedObjectExpressionType)
            return NO;

        @deref(base) = start;
        @deref(keyPath) = path;

        return YES;
    }

    return NO;
};

// The entities a type test names: `entity == E`, `entity IN {E, F}`.
var OISEntitiesIn = function(/* CPExpression */ expression)
{
    if ([expression expressionType] == CPAggregateExpressionType)
    {
        var out = [CPMutableArray array],
            collection = [expression collection];

        for (var i = 0; i < [collection count]; i++)
        {
            var e = collection[i];

            if ([e expressionType] != CPConstantValueExpressionType || ![[e constantValue] isKindOfClass:[CPEntityDescription class]])
                return nil;

            [out addObject:[e constantValue]];
        }

        return out;
    }

    if ([expression expressionType] != CPConstantValueExpressionType)
        return nil;

    var value = [expression constantValue];

    if ([value isKindOfClass:[CPEntityDescription class]])
        return [value];

    if ([value isKindOfClass:[CPSet class]])
        value = [value allObjects];

    if (![value isKindOfClass:[CPArray class]])
        return nil;

    for (var i = 0; i < [value count]; i++)
    {
        if (![value[i] isKindOfClass:[CPEntityDescription class]])
            return nil;
    }

    return value;
};

// a and b and c, left to right, as the parser reads it; none is `empty`.
var OISJoined = function(/* CPArray */ parts, /* CPString */ op, /* BOOL */ empty, /* @ref */ error)
{
    if (![parts count])
        return [ODataExpression literalWithValue:empty];

    var out = [parts firstObject];

    for (var i = 1; i < [parts count]; i++)
        out = [ODataExpression binary:op left:out right:parts[i] error:error];

    return out;
};

// name(argument); nil for a nil argument (what built it has said why).
var OISCall1 = function(/* CPString */ name, /* ODataExpression */ argument, /* @ref */ error)
{
    return argument ? [ODataExpression call:name arguments:[argument] error:error] : nil;
};

// A path as OData writes it (Category/Name, Zoo.Lion/MaxRoar, Address/City)
// on from an expression (nil: from $it): a segment with a dot is a type
// cast.
// nil, and the error, for a segment that is no name OData allows there.
var OISAlongPath = function(/* ODataExpression */ from, /* CPString */ path, /* @ref */ error)
{
    var e = from,
        segments = [path componentsSeparatedByString:@"/"];

    for (var i = 0; i < [segments count]; i++)
    {
        var segment = segments[i];

        if (![segment length])
            continue;

        e = segment.indexOf(".") != -1 ? [ODataExpression cast:segment of:e error:error]
                                       : [ODataExpression member:segment of:e error:error];

        if (!e)
            return nil;
    }

    return e;
};

var OISIsObject = function(/* id */ value)
{
    return [value isKindOfClass:[CPManagedObject class]] || [value isKindOfClass:[CPManagedObjectID class]];
};

// The constant side's objects: one, or a collection of them for IN.
var OISObjectsInExpression = function(/* CPExpression */ expression)
{
    if ([expression expressionType] == CPAggregateExpressionType)
    {
        var out = [CPMutableArray array],
            collection = [expression collection];

        for (var i = 0; i < [collection count]; i++)
        {
            var e = collection[i];

            if ([e expressionType] != CPConstantValueExpressionType || !OISIsObject([e constantValue]))
                return nil;

            [out addObject:[e constantValue]];
        }

        return out;
    }

    if ([expression expressionType] != CPConstantValueExpressionType)
        return nil;

    var value = [expression constantValue];

    if (OISIsObject(value))
        return [value];

    if ([value isKindOfClass:[CPArray class]] || [value isKindOfClass:[CPSet class]])
    {
        var all = [value isKindOfClass:[CPSet class]] ? [value allObjects] : value;

        if (![all count])
            return nil;

        for (var i = 0; i < [all count]; i++)
        {
            if (!OISIsObject(all[i]))
                return nil;
        }

        return all;
    }

    return nil;
};

@implementation ODataPredicateTranslator : CPObject
{
    ODataPropertyMapper    _mapper @accessors(property=mapper);
    CPEntityDescription    _entity @accessors(property=entity);
    // Lets `category == %@` compare keys when the constant is a managed
    // object or an object ID. Without it, only a managed object whose key
    // attributes are loaded can be compared.
    Function               _keysForObjectID @accessors(property=keysForObjectID);
    // The OData version to write in, @"4.0" by default. IN is `in` in 4.01
    // and a chain of `eq … or eq …` in 4.0; LIKE and MATCHES are
    // matchesPattern in 4.01 and an error in 4.0, which has no such function.
    CPString               _version @accessors(property=version);
    // Whether the service has Data Aggregation's aggregate() (section 3.6.1):
    // then products.@sum.unitPrice (@avg, @min, @max) is
    // Products/aggregate(UnitPrice with sum); else an error. NO by default.
    BOOL                   _writesAggregates @accessors(property=writesAggregates);

    // Inside a lambda (any/all), paths start from this variable, not the
    // entity being fetched; nested lambdas number theirs by depth.
    CPString               _lambdaVariable @accessors(property=lambdaVariable);
    unsigned               _lambdaDepth @accessors(property=lambdaDepth);
    // The attribute a comparison's constant is compared with: it decides how
    // the constant is written (a Date as an Edm.Date, a Decimal without an
    // exponent, a Boolean from @0).
    CPAttributeDescription _comparedAttribute @accessors(property=comparedAttribute);
    // Or the type it is compared with, where that is no attribute's: a member
    // of a complex value, an element of a collection.
    CPString               _comparedType @accessors(property=comparedType);
    // Inside a lambda over a collection of values (not of entities): their
    // type, which paths inside the lambda start from.
    CPString               _elementType @accessors(property=elementType);
    // Inside a SUBQUERY written as a lambda: its variable, whose key paths
    // ($s.city) are the lambda variable's.
    CPString               _subqueryVariable @accessors(property=subqueryVariable);
    // Translating a counted SUBQUERY's condition into $count($filter=...):
    // its variable is the member counted ($this, and its paths bare), SELF is
    // $it. A key path not through the variable is refused: in a SUBQUERY it
    // is the outer object's (as Apple's stores and evaluation read it), which
    // the filter would read as the member's. throughVariable: mapping a path
    // that came through it.
    BOOL                   _countFilter @accessors(property=countFilter);
    int                    _throughVariable @accessors(property=throughVariable);
    // Under an odd number of NOTs. Core Data's conditions are two-valued: a
    // function of nil, or ANY over a nil to-one's collection, is false, and
    // NOT of it true. OData's are three-valued: those are null, and not null is
    // null (URL conventions 5.1.1.1.9), which $filter leaves out. So under NOT
    // such a condition is written with its operands' nulls ruled out, which
    // makes it false where Core Data has it false.
    BOOL                   _negated @accessors(property=negated);
}

- (id)initWithMapper:(ODataPropertyMapper)mapper entity:(CPEntityDescription)entity
{
    self = [super init];

    if (!self)
        return nil;

    _mapper = mapper;
    _entity = entity;
    _version = @"4.0";
    _writesAggregates = NO;
    _lambdaDepth = 0;
    _countFilter = NO;
    _throughVariable = 0;
    _negated = NO;

    return self;
}

// A predicate as $filter's expression, typed (ODataKit's ODataExpression);
// -translatePredicate: is its description.
- (CPString)translatePredicate:(CPPredicate)predicate error:(@ref)error
{
    return [[self expressionForPredicate:predicate error:error] description];
}

// One expression, as a $filter or $orderby operand: a key path, a
// constant, a function (lowercase:, an ODataFunctionExpression).
- (CPString)translateExpression:(CPExpression)expression error:(@ref)error
{
    return [[self expressionForValue:expression error:error] description];
}

- (ODataPredicateTranslator)innerFor:(CPEntityDescription)entity
{
    var inner = [[ODataPredicateTranslator alloc] initWithMapper:_mapper entity:entity];

    [inner setLambdaDepth:_lambdaDepth + 1];
    [inner setKeysForObjectID:_keysForObjectID];
    [inner setVersion:_version];
    [inner setWritesAggregates:_writesAggregates];
    [inner setNegated:_negated];

    return inner;
}

// condition, which is null where an operand is (a function's argument, a
// lambda's collection through a to-one), as Core Data has it under NOT:
// false there (false and null is false: 5.1.1.1.7).
- (ODataExpression)known:(ODataExpression)condition operands:(CPArray)operands negated:(BOOL)negated
                   error:(@ref)error
{
    if (!negated || !condition)
        return condition;

    var known = condition;

    for (var i = 0; i < [operands count]; i++)
    {
        var operand = operands[i];

        if ([operand kind] == ODataExpressionLiteral)
            continue;

        var nullLiteral = [self literalFromText:@"null" error:error],
            there = nullLiteral ? [ODataExpression binary:@"ne" left:operand right:nullLiteral error:error] : nil;

        known = there ? [ODataExpression binary:@"and" left:known right:there error:error] : nil;

        if (!known)
            return nil;
    }

    return known;
}

// A literal as the value coder writes it, typed.
- (ODataExpression)literalFromText:(CPString)text error:(@ref)error
{
    var e = text ? [ODataExpression literalWithText:text] : nil;

    if (!e && error)
        @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedExpression, [CPString stringWithFormat:@"No literal: %@", text]);

    return e;
}

- (ODataExpression)expressionForPredicate:(CPPredicate)predicate error:(@ref)error
{
    if ([predicate isKindOfClass:[CPCompoundPredicate class]])
        return [self translateCompound:predicate error:error];

    if ([predicate isKindOfClass:[CPComparisonPredicate class]])
        return [self translateComparison:predicate error:error];

    if ([predicate isKindOfClass:[ODataFilterPredicate class]])
    {
        // As it is written: the caller's OData, read.
        var filter = [predicate filter],
            e = [ODataExpression expressionWithString:filter error:error];

        if (!e && error && !@deref(error))
            @deref(error) = OISError(ODataIncrementalStoreErrorSyntax, filter);

        return e;
    }

    if ([predicate isKindOfClass:[ODataHierarchyPredicate class]])
        return [self translateHierarchy:predicate error:error];

    if ([[predicate predicateFormat] isEqualToString:@"TRUEPREDICATE"])
        return [ODataExpression literalWithValue:YES];

    if ([[predicate predicateFormat] isEqualToString:@"FALSEPREDICATE"])
        return [ODataExpression literalWithValue:NO];

    if (error)
        @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedPredicate, [predicate description]);

    return nil;
}

// Aggregation.isdescendant(HierarchyNodes=$root/Set,HierarchyQualifier='Q',
// Node=path,Ancestor=...) and the rest (Data Aggregation section 5.5.1.1).
- (ODataExpression)translateHierarchy:(ODataHierarchyPredicate)h error:(@ref)error
{
    if (!_writesAggregates)
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedPredicate,
                                     [CPString stringWithFormat:@"%@: the service has no Data Aggregation (Aggregation.ApplySupported)", h]);

        return nil;
    }

    var nodeKeyPath = nil,
        entity = [ODataHierarchyPredicate entityOfHierarchy:[h qualifier] model:[_entity managedObjectModel]
                                                     mapper:_mapper nodeKeyPath:@ref(nodeKeyPath) parent:nil];

    if (!entity || (![h nodeKeyPath] && ![_entity isKindOfEntity:entity]))
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedPredicate,
                                     entity ? [CPString stringWithFormat:@"%@: %@ is no node of it; say which key path leads to one", h, [_entity name]]
                                            : [CPString stringWithFormat:@"%@: no entity has the recursive hierarchy %@ (Aggregation.RecursiveHierarchy)", h, [h qualifier]]);

        return nil;
    }

    var node = [self mapKeyPath:[h nodeKeyPath] || nodeKeyPath error:error];

    if (!node)
        return nil;

    var root = entity;

    while ([root superentity])
        root = [root superentity];

    var parameters = [CPMutableDictionary dictionary],
        nodes = [ODataExpression member:[_mapper entitySetForEntity:root] of:[ODataExpression variable:@"$root" error:error] error:error];

    if (!nodes)
        return nil;

    [parameters setObject:nodes forKey:@"HierarchyNodes"];
    [parameters setObject:[ODataExpression literalWithValue:[h qualifier]] forKey:@"HierarchyQualifier"];
    [parameters setObject:node forKey:@"Node"];

    var other = [h test] == ODataHierarchyIsAncestor ? @"Descendant" : [h test] == ODataHierarchyIsDescendant ? @"Ancestor"
              : [h test] == ODataHierarchyIsSibling ? @"Other" : nil;

    if (other)
    {
        if (![h node])
        {
            if (error)
                @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedPredicate, [CPString stringWithFormat:@"%@: which node?", h]);

            return nil;
        }

        var identifier = [self propertyAtKeyPath:nodeKeyPath of:entity],
            literal = [self literalFromText:[[_mapper values] literalForValue:[h node] attribute:identifier] error:error];

        if (!literal)
            return nil;

        [parameters setObject:literal forKey:other];

        if ([h maxDistance] && [h test] != ODataHierarchyIsSibling)
            [parameters setObject:[ODataExpression literalWithValue:[h maxDistance]] forKey:@"MaxDistance"];

        if ([h includeSelf] && [h test] != ODataHierarchyIsSibling)
            [parameters setObject:[ODataExpression literalWithValue:YES] forKey:@"IncludeSelf"];
    }

    return [ODataExpression call:@"Org.OData.Aggregation.V1." + [h functionName] of:nil namedArguments:parameters error:error];
}

- (CPPropertyDescription)propertyAtKeyPath:(CPString)keyPath of:(CPEntityDescription)entity
{
    var property = nil,
        names = [keyPath componentsSeparatedByString:@"."];

    for (var i = 0; i < [names count]; i++)
    {
        property = [[entity propertiesByName] objectForKey:names[i]];
        entity = [property isKindOfClass:[CPRelationshipDescription class]] ? [property destinationEntity] : nil;
    }

    return property;
}

- (ODataExpression)translateCompound:(CPCompoundPredicate)compound error:(@ref)error
{
    var parts = [CPMutableArray array],
        not = [compound compoundPredicateType] == CPNotPredicateType,
        subpredicates = [compound subpredicates];

    if (not)
        _negated = !_negated;

    for (var i = 0; i < [subpredicates count]; i++)
    {
        var t = [self expressionForPredicate:subpredicates[i] error:error];

        if (!t)
        {
            if (not)
                _negated = !_negated;

            return nil;
        }

        [parts addObject:t];
    }

    if (not)
        _negated = !_negated;

    switch ([compound compoundPredicateType])
    {
        case CPAndPredicateType:
            return OISJoined(parts, @"and", YES, error);

        case CPOrPredicateType:
            return OISJoined(parts, @"or", NO, error);

        case CPNotPredicateType:
            return [parts count] ? [ODataExpression unary:@"not" operand:[parts firstObject] error:error] : [ODataExpression literalWithValue:NO];

        default:
            if (error)
                @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedPredicate, [compound description]);

            return nil;
    }
}

- (ODataExpression)function:(CPString)name left:(ODataExpression)lhs right:(ODataExpression)rhs caseInsensitive:(BOOL)ci
                      error:(@ref)error
{
    if (ci)
    {
        lhs = OISCall1(@"tolower", lhs, error);
        rhs = OISCall1(@"tolower", rhs, error);
    }

    if (!lhs || !rhs)
        return nil;

    return [ODataExpression call:name arguments:[lhs, rhs] error:error];
}

- (ODataExpression)translateComparison:(CPComparisonPredicate)cmp error:(@ref)error
{
    // OData has no diacritic-insensitive comparison, and dropping [d] would
    // fetch fewer rows than Core Data would match.
    if ([cmp options] & CPDiacriticInsensitivePredicateOption)
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedPredicate,
                                     [CPString stringWithFormat:@"[d] has no OData equivalent: %@", cmp]);

        return nil;
    }

    if ([cmp comparisonPredicateModifier] != CPDirectPredicateModifier)
        return [self translateLambda:cmp error:error];

    if ([self comparesObjects:[cmp rightExpression]])
        return [self translateObjectComparison:cmp error:error];

    if ([cmp predicateOperatorType] == CPLikePredicateOperatorType || [cmp predicateOperatorType] == CPMatchesPredicateOperatorType)
        return [self translatePattern:cmp error:error];

    var handled = NO,
        special = [self translateTypeTest:cmp handled:@ref(handled) error:error];

    if (handled)
        return special;

    special = [self translateCount:cmp handled:@ref(handled) error:error];

    if (handled)
        return special;

    _comparedAttribute = [self attributeAtExpression:[cmp leftExpression]] || [self attributeAtExpression:[cmp rightExpression]];
    _comparedType = [self typeAtExpression:[cmp leftExpression]] || [self typeAtExpression:[cmp rightExpression]];

    var lhs = [self expressionForValue:[cmp leftExpression] error:error],
        rhs = lhs ? [self expressionForValue:[cmp rightExpression] error:error] : nil;

    if (!rhs)
    {
        _comparedAttribute = nil;
        _comparedType = nil;

        return nil;
    }

    var ci = ([cmp options] & CPCaseInsensitivePredicateOption) != 0,
        // ==[c] as tolower on both sides, as startswith and the others have it.
        lowered = ci ? OISCall1(@"tolower", lhs, error) : lhs,
        loweredRight = ci ? OISCall1(@"tolower", rhs, error) : rhs;

    switch ([cmp predicateOperatorType])
    {
        case CPEqualToPredicateOperatorType:
            return [ODataExpression binary:@"eq" left:lowered right:loweredRight error:error];

        case CPNotEqualToPredicateOperatorType:
            return [ODataExpression binary:@"ne" left:lowered right:loweredRight error:error];

        case CPLessThanPredicateOperatorType:
            return [ODataExpression binary:@"lt" left:lhs right:rhs error:error];

        case CPLessThanOrEqualToPredicateOperatorType:
            return [ODataExpression binary:@"le" left:lhs right:rhs error:error];

        case CPGreaterThanPredicateOperatorType:
            return [ODataExpression binary:@"gt" left:lhs right:rhs error:error];

        case CPGreaterThanOrEqualToPredicateOperatorType:
            return [ODataExpression binary:@"ge" left:lhs right:rhs error:error];

        case CPBeginsWithPredicateOperatorType:
            return [self known:[self function:@"startswith" left:lhs right:rhs caseInsensitive:ci error:error] operands:[lhs, rhs]
                       negated:_negated error:error];

        case CPEndsWithPredicateOperatorType:
            return [self known:[self function:@"endswith" left:lhs right:rhs caseInsensitive:ci error:error] operands:[lhs, rhs]
                       negated:_negated error:error];

        case CPContainsPredicateOperatorType:
            return [self known:[self function:@"contains" left:lhs right:rhs caseInsensitive:ci error:error] operands:[lhs, rhs]
                       negated:_negated error:error];

        case CPInPredicateOperatorType:
            var literals = [self literalsInExpression:[cmp rightExpression] error:error];

            return literals ? [self membership:lhs literals:literals error:error] : nil;

        case CPBetweenPredicateOperatorType:
            if ([[cmp rightExpression] expressionType] == CPAggregateExpressionType)
            {
                var col = [[cmp rightExpression] collection];

                if ([col isKindOfClass:[CPArray class]] && [col count] == 2)
                {
                    var low = [self expressionForValue:col[0] error:error],
                        high = low ? [self expressionForValue:col[1] error:error] : nil;

                    if (!high)
                        return nil;

                    return [ODataExpression binary:@"and" left:[ODataExpression binary:@"ge" left:lhs right:low error:error]
                                             right:[ODataExpression binary:@"le" left:lhs right:high error:error] error:error];
                }
            }

            if (error)
                @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedPredicate, [cmp description]);

            return nil;

        default:
            if (error)
                @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedPredicate, [cmp description]);

            return nil;
    }
}

- (BOOL)speaks401
{
    return OISCompareNumerically(_version, @"4.01") != CPOrderedAscending;
}

// x in (a, b) in 4.01 (Part 2 section 5.1.1.1.12); x eq a or x eq b in
// 4.0, which has no `in`. Nothing to be in is false.
- (ODataExpression)membership:(ODataExpression)lhs literals:(CPArray)literals error:(@ref)error
{
    if (![literals count])
        return [ODataExpression literalWithValue:NO];

    if ([literals count] == 1)
        return [ODataExpression binary:@"eq" left:lhs right:literals[0] error:error];

    if ([self speaks401])
        return [ODataExpression binary:@"in" left:lhs right:[ODataExpression list:literals] error:error];

    var parts = [CPMutableArray array];

    for (var i = 0; i < [literals count]; i++)
    {
        var equal = [ODataExpression binary:@"eq" left:lhs right:literals[i] error:error];

        if (!equal)
            return nil;

        [parts addObject:equal];
    }

    return OISJoined(parts, @"or", NO, error);
}

// The members of IN's right side, each as a literal.
- (CPArray)literalsInExpression:(CPExpression)expression error:(@ref)error
{
    var literals = [CPMutableArray array];

    if ([expression expressionType] == CPAggregateExpressionType && [[expression collection] isKindOfClass:[CPArray class]])
    {
        var collection = [expression collection];

        for (var i = 0; i < [collection count]; i++)
        {
            var t = [self expressionForValue:collection[i] error:error];

            if (!t)
                return nil;

            [literals addObject:t];
        }

        return literals;
    }

    var value = [expression expressionType] == CPConstantValueExpressionType ? [expression constantValue] : nil;

    if ([value isKindOfClass:[CPSet class]])
        value = [value allObjects];

    if (![value isKindOfClass:[CPArray class]])
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedExpression, [CPString stringWithFormat:@"IN needs a collection: %@", expression]);

        return nil;
    }

    for (var i = 0; i < [value count]; i++)
    {
        var literal = [self literal:value[i] error:error];

        if (!literal)
            return nil;

        [literals addObject:literal];
    }

    return literals;
}

// LIKE and MATCHES: matchesPattern with an ECMAScript regular expression,
// anchored, since both match the whole string (Part 2 section
// 5.1.1.5.4, 4.01 only). The pattern is read as the platform's NSPredicate
// reads it and written as OData's, or refused where the two cannot say
// the same (ODataRegex.h).
- (ODataExpression)translatePattern:(CPComparisonPredicate)cmp error:(@ref)error
{
    var like = [cmp predicateOperatorType] == CPLikePredicateOperatorType,
        ci = ([cmp options] & CPCaseInsensitivePredicateOption) != 0,
        pattern = [[cmp rightExpression] expressionType] == CPConstantValueExpressionType ? [[cmp rightExpression] constantValue] : nil,
        why = nil;

    if (![self speaks401])
        why = @"needs OData 4.01 (matchesPattern), and the service speaks 4.0";
    else if (![pattern isKindOfClass:[CPString class]])
        why = @"needs a constant pattern";
    else if (ci && !like)
        why = @"cannot be case-insensitive: a regular expression cannot be lowercased safely";
    // LATER: ODataRegex
    else if (!CPClassFromString(@"ODataRegex"))
        why = @"needs ODataRegex, which ODataKit for Cappuccino has not yet";

    var regex = nil;

    if (!why)
    {
        var failure = nil,
            read = [ODataRegex regexWithString:ci ? [pattern lowercaseString] : pattern
                                       dialect:like ? ODataRegexLike : ODataRegexMatches error:@ref(failure)];

        regex = [[read whole] stringInDialect:ODataRegexECMAScript error:@ref(failure)];

        if (!regex)
            why = [failure localizedDescription];
    }

    if (why)
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedPredicate,
                                     [CPString stringWithFormat:@"%@ %@: %@", like ? @"LIKE" : @"MATCHES", why, cmp]);

        return nil;
    }

    var lhs = [self expressionForValue:[cmp leftExpression] error:error];

    if (!lhs)
        return nil;

    var subject = ci ? OISCall1(@"tolower", lhs, error) : lhs;

    if (!subject)
        return nil;

    return [self known:[ODataExpression call:@"matchesPattern" arguments:[subject, [ODataExpression literalWithValue:regex]] error:error]
              operands:[lhs]
               negated:_negated
                 error:error];
}

- (ODataExpression)expressionForValue:(CPExpression)expression error:(@ref)error
{
    switch ([expression expressionType])
    {
        case CPConstantValueExpressionType:
            // gnustep-base rewrites BETWEEN into >= AND <= and wraps each bound,
            // already an NSExpression, in a second constant expression.
            if ([[expression constantValue] isKindOfClass:[CPExpression class]])
                return [self expressionForValue:[expression constantValue] error:error];

            return [self literal:[expression constantValue] error:error];

        case CPKeyPathExpressionType:
            if (OISIsKeyPathExpression(expression))
                return [self mapKeyPath:OISKeyPathOfExpression(expression) error:error];

            // CAPPUCCINO: $s.city, a key path expression of the variable; as
            // gnustep-base's key path composition is read.
            var variablePath = [self translateVariablePath:expression handled:nil error:error];

            if (variablePath)
                return variablePath;

            if (error && !@deref(error))
                @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedExpression, [expression description]);

            return nil;

        case CPEvaluatedObjectExpressionType:
            return [ODataExpression variable:_lambdaVariable || @"$it" error:error];

        case CPVariableExpressionType:
            if (_subqueryVariable && [OISVariableName(expression) isEqualToString:_subqueryVariable])
                return [ODataExpression variable:_lambdaVariable || @"$this" error:error];

            if (error)
                @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedExpression, [expression description]);

            return nil;

        case CPFunctionExpressionType:
            var pathError = nil,
                variablePath = [self translateVariablePath:expression handled:nil error:@ref(pathError)];

            if (variablePath)
                return variablePath;

            if (pathError)
            {
                if (error)
                    @deref(error) = pathError;

                return nil;
            }

            return [self translateFunction:expression error:error];

        case CPAggregateExpressionType:
            var col = [expression collection];

            if (![col isKindOfClass:[CPArray class]])
            {
                if (error)
                    @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedExpression, [expression description]);

                return nil;
            }

            var inner = [CPMutableArray array];

            for (var i = 0; i < [col count]; i++)
            {
                var t = [self expressionForValue:col[i] error:error];

                if (!t)
                    return nil;

                [inner addObject:t];
            }

            return [ODataExpression list:inner];

        default:
            if (error)
                @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedExpression, [expression description]);

            return nil;
    }
}

// $these/aggregate(Amount with sum), $these/$count.
- (ODataExpression)translateThese:(ODataTheseExpression)expression error:(@ref)error
{
    if (!_writesAggregates || _lambdaVariable)
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedExpression,
                                     [CPString stringWithFormat:@"%@: %@", expression,
                                      _lambdaVariable ? @"only of the collection the fetch filters, not inside ANY or ALL"
                                                      : @"the service has no Data Aggregation (Aggregation.ApplySupported)"]);

        return nil;
    }

    var these = [ODataExpression variable:@"$these" error:error];

    if (![expression method])
        return [ODataExpression countOf:these];

    if (![[@"sum", @"average", @"min", @"max", @"countdistinct"] containsObject:[expression method]] ||
        ![self attributeAtKeyPath:[expression aggregatedKeyPath] entity:_entity])
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedExpression,
                                     [CPString stringWithFormat:@"%@: sum, average, min, max or countdistinct of an attribute of %@", expression, [_entity name]]);

        return nil;
    }

    var path = [_mapper propertyPathForKeyPath:[expression aggregatedKeyPath] entity:_entity];

    return [self aggregateOf:these path:path method:[expression method] error:error];
}

// collection/aggregate(path with method), built: a name that is no OData
// identifier is refused, not written into the filter.
- (ODataExpression)aggregateOf:(ODataExpression)collection path:(CPString)path method:(CPString)method error:(@ref)error
{
    var aggregate = [ODataAggregate aggregateOfPath:[path componentsSeparatedByString:@"/"] method:method alias:@"value" error:error];

    return aggregate ? [ODataExpression aggregateOf:collection aggregate:aggregate error:error] : nil;
}

- (ODataExpression)translateFunction:(CPExpression)expression error:(@ref)error
{
    // LATER: ODataFunctionExpression
    if (CPClassFromString(@"ODataTheseExpression") && [expression isKindOfClass:[ODataTheseExpression class]])
        return [self translateThese:expression error:error];

    if (CPClassFromString(@"ODataFunctionExpression") && [expression isKindOfClass:[ODataFunctionExpression class]])
        return [self translateODataFunction:expression type:nil attribute:nil error:error];

    var name = [expression function],
        args = [expression arguments] || [];

    if ([name isEqualToString:@"lowercase:"] || [name isEqualToString:@"uppercase:"])
    {
        var inner = [self expressionForValue:[args firstObject] error:error];

        if (!inner)
            return nil;

        return OISCall1([name hasPrefix:@"lower"] ? @"tolower" : @"toupper", inner, error);
    }

    // Arithmetic, as Apple and gnustep-base each name it.
    // CAPPUCCINO: and as Cappuccino does, which has from:substract: for
    // Cocoa's from:subtract: (a - b in a format, and CPPredicateUtilities).
    var operators = { @"add:to:": @"add", @"from:subtract:": @"sub", @"from:substract:": @"sub", @"multiply:by:": @"mul", @"divide:by:": @"div",
                      @"modulus:by:": @"mod", @"_add": @"add", @"_sub": @"sub", @"_mul": @"mul", @"_div": @"div" },
        op = OISEntry(operators, name);

    if (op && [args count] == 2)
    {
        var left = [self expressionForValue:args[0] error:error],
            right = left ? [self expressionForValue:args[1] error:error] : nil;

        return right ? [ODataExpression binary:op left:left right:right error:error] : nil;
    }

    if (error)
        @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedExpression, [expression description]);

    return nil;
}

// A key path as a property path, from the lambda variable inside a
// lambda: relationships and attributes (a complex value's members after
// its attribute) as the mapper names them, a subentity's property after a
// cast to it (Default.Manager/Budget), @count after a to-many relationship
// as $count, @sum, @avg, @min and @max after one as aggregate() where the
// service has it (Products/aggregate(UnitPrice with sum)), length after a
// string attribute as length(). Anything else is no property of the model,
// and an error, not a guess.
- (ODataExpression)mapKeyPath:(CPString)path error:(@ref)error
{
    if (_countFilter && !_throughVariable)
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedPredicate,
                                     [CPString stringWithFormat:@"%@: in a counted SUBQUERY, a key path not through its variable is the outer " +
                                                                @"object's; write it through the variable ($%@.%@)", path, _subqueryVariable, path]);

        return nil;
    }

    // nil: from $it. So each step built is checked: a failed one is no $it.
    var mapped = nil;

    if (_lambdaVariable)
    {
        mapped = [ODataExpression variable:_lambdaVariable error:error];

        if (!mapped)
            return nil;
    }

    if (_elementType)
        return OISAlongPath(mapped, [_mapper memberPath:[path componentsSeparatedByString:@"."] ofType:_elementType memberType:nil], error);

    var parts = [path componentsSeparatedByString:@"."],
        current = _entity,
        collection = NO;

    for (var i = 0; i < [parts count]; i++)
    {
        var part = parts[i],
            last = i + 1 == [parts count];

        if ([part isEqualToString:@"@count"] && last && collection)
            return [ODataExpression countOf:mapped];

        var method = OISEntry({ @"@sum": @"sum", @"@avg": @"average", @"@min": @"min", @"@max": @"max" }, part);

        if (method && collection && !last)
        {
            if (!_writesAggregates)
            {
                if (error)
                    @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedExpression,
                                             [CPString stringWithFormat:@"%@: the service has no aggregate() (Aggregation.ApplySupported)", path]);

                return nil;
            }

            var rest = [[parts subarrayWithRange:CPMakeRange(i + 1, [parts count] - i - 1)] componentsJoinedByString:@"."],
                end = nil,
                at = current,
                names = [rest componentsSeparatedByString:@"."];

            for (var n = 0; n < [names count]; n++)
            {
                end = [[at propertiesByName] objectForKey:names[n]];

                var through = [end isKindOfClass:[CPRelationshipDescription class]] ? end : nil;

                if ([through isToMany])
                    end = nil;

                if (!end)
                    break;

                at = [through destinationEntity];
            }

            if (![end isKindOfClass:[CPAttributeDescription class]])
            {
                if (error)
                    @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedExpression,
                                             [CPString stringWithFormat:@"%@: %@ is no attribute of %@ through to-one relationships", path, rest, [current name]]);

                return nil;
            }

            return [self aggregateOf:mapped path:[_mapper propertyPathForKeyPath:rest entity:current] method:method error:error];
        }

        if (collection)
            break;

        var property = [[current propertiesByName] objectForKey:part];

        if (!property)
        {
            // A subentity's own, after a cast to it.
            var queue = [[current subentities] mutableCopy];

            while ([queue count] && !property)
            {
                var sub = [queue firstObject];

                [queue removeObjectAtIndex:0];
                property = [[sub propertiesByName] objectForKey:part];

                if (property)
                {
                    var cast = [_mapper qualifiedTypeForEntity:sub];

                    if (!cast)
                        break;

                    mapped = [ODataExpression cast:cast of:mapped error:error];

                    if (!mapped)
                        return nil;

                    current = sub;
                }
                else
                    [queue addObjectsFromArray:[sub subentities]];
            }
        }

        if (property && ![_mapper servesProperty:property])
        {
            if (error)
                @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedExpression,
                                         [CPString stringWithFormat:@"%@.%@ is not the service's (OData.served NO): it cannot filter or sort by it (in %@)",
                                                                    [current name], part, path]);

            return nil;
        }

        if ([property isKindOfClass:[CPAttributeDescription class]])
        {
            var attribute = property,
                rest = [parts subarrayWithRange:CPMakeRange(i + 1, [parts count] - i - 1)];

            if ([_mapper attributeHoldsDynamicProperties:attribute])
            {
                // dynamicProperties.Nickname: the dynamic property Nickname.
                if (![rest count])
                {
                    if (error)
                        @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedExpression,
                                                 [CPString stringWithFormat:@"%@: name a dynamic property in %@ (%@.Name)", path, part, part]);

                    return nil;
                }

                return OISAlongPath(mapped, [rest componentsJoinedByString:@"/"], error);
            }

            mapped = [ODataExpression member:[_mapper propertyForAttribute:attribute] of:mapped error:error];

            if (!mapped)
                return nil;

            if ([rest count] == 1 && [rest[0] isEqualToString:@"length"] && [attribute attributeType] == CPStringAttributeType)
                return OISCall1(@"length", mapped, error);

            if ([rest count])
                mapped = OISAlongPath(mapped, [_mapper memberPath:rest ofType:[[_mapper values] typeNameOfAttribute:attribute] memberType:nil], error);

            return mapped;
        }

        if ([property isKindOfClass:[CPRelationshipDescription class]])
        {
            var relationship = property;

            mapped = [ODataExpression member:[_mapper propertyForRelationship:relationship] of:mapped error:error];

            if (!mapped)
                return nil;

            current = [relationship destinationEntity];
            collection = [relationship isToMany];

            continue;
        }

        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedExpression,
                                     [CPString stringWithFormat:@"%@ has no property %@ (in %@)", [current name], part, path]);

        return nil;
    }

    // A path through a to-many relationship: ANY or ALL says which member.
    var crossed = 0,
        walk = _entity;

    for (var i = 0; i < [parts count]; i++)
    {
        var part = parts[i],
            relationship = [[walk relationshipsByName] objectForKey:part];

        if (!relationship)
            break;

        crossed++;

        if ([relationship isToMany] && crossed < [parts count])
        {
            if (error)
                @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedExpression,
                                         [CPString stringWithFormat:@"%@ goes through the collection %@: say which member with ANY or ALL", path, part]);

            return nil;
        }

        walk = [relationship destinationEntity];
    }

    return mapped || [ODataExpression variable:@"$it" error:error];
}

// $s.city inside a SUBQUERY: the lambda variable's path; nil for any other
// expression (an error only where it is one and cannot be written).
- (ODataExpression)translateVariablePath:(CPExpression)expression handled:(@ref)handled error:(@ref)error
{
    var base = nil,
        keyPath = nil;

    if (!OISKeyPathOn(expression, @ref(base), @ref(keyPath)) || [base expressionType] != CPVariableExpressionType)
        return nil;

    if (!_subqueryVariable || ![OISVariableName(base) isEqualToString:_subqueryVariable])
        return nil;

    _throughVariable++;

    var mapped = [self mapKeyPath:keyPath error:error];

    _throughVariable--;

    return mapped;
}

#pragma mark - Types and counts

// isof for `entity == E` (E and not its subentities) and `entity IN {...}`,
// of the object or one it reaches (manager.entity). The entities that are
// the set's own, and those under them not in it, as isof and not isof.
- (ODataExpression)translateTypeTest:(CPComparisonPredicate)cmp handled:(@ref)handled error:(@ref)error
{
    @deref(handled) = NO;

    var left = [cmp leftExpression],
        keyPath = nil,
        base = nil;

    if (OISIsKeyPathExpression(left))
        keyPath = OISKeyPathOfExpression(left);
    else if (!(OISKeyPathOn(left, @ref(base), @ref(keyPath)) && [base expressionType] == CPVariableExpressionType &&
               _subqueryVariable && [OISVariableName(base) isEqualToString:_subqueryVariable]))
        return nil;

    if (![keyPath isEqualToString:@"entity"] && ![keyPath hasSuffix:@".entity"])
        return nil;

    @deref(handled) = YES;

    var entities = OISEntitiesIn([cmp rightExpression]),
        type = [cmp predicateOperatorType];

    if (![entities count] || (type != CPEqualToPredicateOperatorType && type != CPNotEqualToPredicateOperatorType && type != CPInPredicateOperatorType))
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedPredicate,
                                     [CPString stringWithFormat:@"a type test compares entity with an entity, or one of some: %@", cmp]);

        return nil;
    }

    var object = nil;

    if ([keyPath hasSuffix:@".entity"])
    {
        if (base)
            _throughVariable++;

        object = [self mapKeyPath:[keyPath substringToIndex:[keyPath length] - 7] error:error];

        if (base)
            _throughVariable--;

        if (!object)
            return nil;
    }
    else if (_lambdaVariable)
    {
        object = [ODataExpression variable:_lambdaVariable error:error];

        if (!object)
            return nil;
    }

    var set = [CPSet setWithArray:entities],
        clauses = [CPMutableArray array];

    for (var i = 0; i < [entities count]; i++)
    {
        var entity = entities[i];

        if ([entity superentity] && [set containsObject:[entity superentity]])
            continue;

        var terms = [CPMutableArray array],
            root = [self isof:entity object:object error:error];

        if (!root)
            return nil;

        [terms addObject:root];

        var walk = [CPMutableArray arrayWithObject:entity];

        while ([walk count])
        {
            var node = [walk lastObject];

            [walk removeLastObject];

            var subentities = [node subentities];

            for (var s = 0; s < [subentities count]; s++)
            {
                var sub = subentities[s];

                if ([set containsObject:sub])
                    [walk addObject:sub];
                else
                {
                    var excluded = [self isof:sub object:object error:error];

                    if (!excluded)
                        return nil;

                    var notOf = [ODataExpression unary:@"not" operand:excluded error:error];

                    if (!notOf)
                        return nil;

                    [terms addObject:notOf];
                }
            }
        }

        [clauses addObject:OISJoined(terms, @"and", YES, error)];
    }

    var test = OISJoined(clauses, @"or", NO, error);

    return type == CPNotEqualToPredicateOperatorType ? [ODataExpression unary:@"not" operand:test error:error] : test;
}

- (ODataExpression)isof:(CPEntityDescription)entity object:(ODataExpression)object error:(@ref)error
{
    var type = [_mapper qualifiedTypeForEntity:entity];

    if (!type)
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedPredicate, [CPString stringWithFormat:@"%@ has no entity type to test for", [entity name]]);

        return nil;
    }

    var named = [ODataExpression cast:type of:nil error:error];

    if (!named)
        return nil;

    return [ODataExpression call:@"isof" arguments:object ? [object, named] : [named] error:error];
}

// count:(collection) and collection.@count as $count; a SUBQUERY's count
// against nought as any (or not any, or all).
- (ODataExpression)translateCount:(CPComparisonPredicate)cmp handled:(@ref)handled error:(@ref)error
{
    @deref(handled) = NO;

    var left = [cmp leftExpression],
        right = [cmp rightExpression],
        type = [cmp predicateOperatorType],
        counted = [self countedIn:left];

    if (!counted)
    {
        counted = [self countedIn:right];

        if (!counted)
            return nil;

        var swap = left;

        left = right;
        right = swap;

        var mirror = {};

        mirror[CPLessThanPredicateOperatorType] = CPGreaterThanPredicateOperatorType;
        mirror[CPLessThanOrEqualToPredicateOperatorType] = CPGreaterThanOrEqualToPredicateOperatorType;
        mirror[CPGreaterThanPredicateOperatorType] = CPLessThanPredicateOperatorType;
        mirror[CPGreaterThanOrEqualToPredicateOperatorType] = CPLessThanOrEqualToPredicateOperatorType;

        if (OISEntry(mirror, type) !== nil)
            type = mirror[type];
    }

    @deref(handled) = YES;

    if (OISIsKeyPathExpression(counted))
    {
        // count:(suppliers): suppliers.@count.
        var plain = [CPComparisonPredicate predicateWithLeftExpression:[CPExpression expressionForKeyPath:OISKeyPathOfExpression(counted) + @".@count"]
                                                       rightExpression:right modifier:CPDirectPredicateModifier type:type options:0];

        return [self translateComparison:plain error:error];
    }

    var value = [right expressionType] == CPConstantValueExpressionType ? [right constantValue] : nil,
        zero = [value isKindOfClass:[CPNumber class]] && [value doubleValue] == 0,
        one = [value isKindOfClass:[CPNumber class]] && [value doubleValue] == 1,
        some = (zero && (type == CPGreaterThanPredicateOperatorType || type == CPNotEqualToPredicateOperatorType)) ||
               (one && type == CPGreaterThanOrEqualToPredicateOperatorType),
        none = (zero && (type == CPEqualToPredicateOperatorType || type == CPLessThanOrEqualToPredicateOperatorType)) ||
               (one && type == CPLessThanPredicateOperatorType);

    if (!some && !none && ![self speaks401])
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedPredicate,
                                     [CPString stringWithFormat:@"a SUBQUERY is counted against nought, as any or none, at OData 4.0 " +
                                                                @"($count($filter=...) is 4.01's): %@", cmp]);

        return nil;
    }

    var collection = [counted collection];

    if (!OISIsKeyPathExpression(collection))
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedPredicate, [CPString stringWithFormat:@"a SUBQUERY of %@", collection]);

        return nil;
    }

    var collectionKeyPath = OISKeyPathOfExpression(collection),
        element = nil,
        walk = _entity,
        parts = [collectionKeyPath componentsSeparatedByString:@"."];

    for (var i = 0; i < [parts count]; i++)
    {
        var relationship = [[walk relationshipsByName] objectForKey:parts[i]];

        walk = [relationship destinationEntity];
        element = [relationship isToMany] ? walk : element;
    }

    var path = [self mapKeyPath:collectionKeyPath error:error];

    if (!path)
        return nil;

    if (!element)
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedPredicate, [CPString stringWithFormat:@"%@ is not a collection", collectionKeyPath]);

        return nil;
    }

    if (!some && !none)
        return [self filteredCount:counted path:path element:element type:type value:right error:error];

    // none of NOT q is all of q.
    var body = [counted predicate],
        lambdaName = @"any";

    if (none && [body isKindOfClass:[CPCompoundPredicate class]] && [body compoundPredicateType] == CPNotPredicateType)
    {
        body = [[body subpredicates] firstObject];
        lambdaName = @"all";
        none = NO;
    }

    var inner = [self innerFor:element];

    [inner setLambdaVariable:@"x" + _lambdaDepth];
    [inner setSubqueryVariable:OISVariableName(counted)];
    // none is not any: what it asks of the members is under that not.
    [inner setNegated:none ? !_negated : _negated];

    var test = [inner expressionForPredicate:body error:error];

    if (!test)
        return nil;

    var lambda = [ODataExpression lambda:lambdaName of:path variable:[inner lambdaVariable] body:test error:error];

    if (none && lambda)
        lambda = [ODataExpression unary:@"not" operand:lambda error:error];

    // Through a nil to-one the count is nil, and the comparison false, any
    // or none alike: the guard goes on the whole of it.
    return [self known:lambda operands:[self toOnesBefore:collectionKeyPath error:error] negated:_negated error:error];
}

// SUBQUERY(cars, $c, q).@count > 1, at 4.01: Cars/$count($filter=q') gt 1,
// where q' reads $c's paths as the member's and SELF as $it.
- (ODataExpression)filteredCount:(CPExpression)counted path:(ODataExpression)path element:(CPEntityDescription)element
                            type:(int)type value:(CPExpression)value error:(@ref)error
{
    var operators = {};

    operators[CPEqualToPredicateOperatorType] = @"eq";
    operators[CPNotEqualToPredicateOperatorType] = @"ne";
    operators[CPLessThanPredicateOperatorType] = @"lt";
    operators[CPLessThanOrEqualToPredicateOperatorType] = @"le";
    operators[CPGreaterThanPredicateOperatorType] = @"gt";
    operators[CPGreaterThanOrEqualToPredicateOperatorType] = @"ge";

    var op = OISEntry(operators, type);

    if (!op)
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedPredicate,
                                     [CPString stringWithFormat:@"a SUBQUERY's count compared with =, !=, <, <=, > or >=: %@", counted]);

        return nil;
    }

    var inner = [self innerFor:element];

    [inner setSubqueryVariable:OISVariableName(counted)];
    [inner setCountFilter:YES];

    var test = [inner expressionForPredicate:[counted predicate] error:error];

    if (!test)
        return nil;

    var right = [self expressionForValue:value error:error];

    if (!right)
        return nil;

    return [ODataExpression binary:op left:[ODataExpression countOf:path filter:test] right:right error:error];
}

// What an expression counts: the SUBQUERY of count:(SUBQUERY(...)) or
// SUBQUERY(...).@count, or the key path of count:(suppliers).
- (CPExpression)countedIn:(CPExpression)expression
{
    var inner = nil,
        counts = [expression expressionType] == CPFunctionExpressionType && [[expression function] isEqualToString:@"count:"];

    if (counts && [[expression arguments] count] == 1)
        inner = [[expression arguments] firstObject];
    else
    {
        var base = nil,
            keyPath = nil;

        if (OISKeyPathOn(expression, @ref(base), @ref(keyPath)) && [keyPath isEqualToString:@"@count"])
            inner = base;
    }

    if ([inner expressionType] == CPSubqueryExpressionType)
        return inner;

    if (OISIsKeyPathExpression(inner) && counts)
        return inner;

    return nil;
}

#pragma mark - The service's functions

- (CPEntityDescription)modelEntityForType:(CPString)qualified
{
    var entities = [[_entity managedObjectModel] entities];

    for (var i = 0; i < [entities count]; i++)
    {
        if ([[_mapper qualifiedTypeForEntity:entities[i]] isEqualToString:qualified])
            return entities[i];
    }

    return nil;
}

// NS.GetFavoriteAirline()/Name: the call, bound to the entity the binding
// key path leads to (or to a collection, when it ends in a to-many
// relationship), and the path into its result. Through type and
// attribute, what the path ends at, for the literal it is compared with.
- (ODataExpression)translateODataFunction:(ODataFunctionExpression)expression
                                     type:(@ref)typeOut
                                attribute:(@ref)attributeOut
                                    error:(@ref)error
{
    var why = nil,
        schema = [_mapper schema],
        bound = _entity,
        collection = NO;

    if (!schema)
        why = @"needs the service's $metadata";
    else if (_elementType)
        why = @"is bound to entities, not to a collection of values";

    var bindingParts = why ? [] : [[expression bindingKeyPath] componentsSeparatedByString:@"."] || [];

    for (var i = 0; i < [bindingParts count]; i++)
    {
        var rel = collection ? nil : [[bound relationshipsByName] objectForKey:bindingParts[i]];

        if (!rel)
        {
            why = [CPString stringWithFormat:@"is bound through %@, which is no relationship to follow", [expression bindingKeyPath]];
            break;
        }

        bound = [rel destinationEntity];
        collection = [rel isToMany];
    }

    var boundType = why ? nil : [_mapper entityTypeForEntity:bound];

    if (!why && !boundType)
        why = [CPString stringWithFormat:@"is bound to %@, which has no entity type in $metadata", [bound name]];

    var names = [CPSet setWithArray:[[expression parameters] allKeys] || []],
        operation = boundType ? [schema operationNamed:[expression functionName] boundToEntityType:boundType
                                            collection:collection parameterNames:names] : nil;

    if (!why && (!operation || [operation isAction]))
        why = [CPString stringWithFormat:@"is no function bound to %@%@", collection ? @"a collection of " : @"", [boundType qualifiedName]];

    var named = [CPMutableDictionary dictionary],
        givens = why ? [] : [[[expression parameters] allKeys] sortedArrayUsingSelector:@selector(compare:)];

    for (var i = 0; i < [givens count]; i++)
    {
        var given = givens[i],
            parameter = nil,
            callerParameters = [operation callerParameters];

        for (var p = 0; p < [callerParameters count]; p++)
        {
            var candidate = callerParameters[p];

            if ([[candidate name] isEqualToString:given] || (!parameter && [[candidate name] caseInsensitiveCompare:given] == CPOrderedSame))
                parameter = candidate;
        }

        if (!parameter)
        {
            why = [CPString stringWithFormat:@"has no parameter %@", given];
            break;
        }

        var literal = [ODataExpression literalWithText:[[_mapper values] literalForValue:[[expression parameters] objectForKey:given] typeName:[parameter type]]];

        if (!literal)
        {
            why = [CPString stringWithFormat:@"cannot take %@ for %@", [[expression parameters] objectForKey:given], given];
            break;
        }

        [named setObject:literal forKey:[parameter name]];
    }

    // Into the result: an entity's properties, a complex value's members.
    var resultPath = nil,
        resultType = [operation returnType],
        attribute = nil;

    if (!why && [expression resultKeyPath])
    {
        var resultEntity = [schema entityTypeNamed:resultType] ? [self modelEntityForType:resultType] : nil;

        if (resultEntity)
        {
            var memberType = nil;

            resultPath = [_mapper propertyPathForKeyPath:[expression resultKeyPath] entity:resultEntity memberType:@ref(memberType)];
            attribute = [self attributeAtKeyPath:[expression resultKeyPath] entity:resultEntity];
            resultType = memberType;
        }
        else if ([schema complexTypeNamed:resultType])
        {
            var memberType = nil;

            resultPath = [_mapper memberPath:[[expression resultKeyPath] componentsSeparatedByString:@"."] ofType:resultType memberType:@ref(memberType)];
            resultType = memberType;
        }
        else
            why = [CPString stringWithFormat:@"returns %@, which has no %@ to follow", resultType || @"nothing", [expression resultKeyPath]];
    }

    if (why)
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedExpression,
                                     [CPString stringWithFormat:@"%@ %@", [expression functionName], why]);

        return nil;
    }

    var prefix = nil;

    if ([expression bindingKeyPath] || _lambdaVariable)
    {
        prefix = [expression bindingKeyPath] ? [self mapKeyPath:[expression bindingKeyPath] error:error]
                                             : [ODataExpression variable:_lambdaVariable error:error];

        if (!prefix)
            return nil;
    }

    var call = [ODataExpression call:[operation qualifiedName] of:prefix namedArguments:named error:error];

    if (!call)
        return nil;

    if ([resultPath length])
        call = OISAlongPath(call, resultPath, error);

    if (typeOut)
        @deref(typeOut) = attribute ? nil : resultType;

    if (attributeOut)
        @deref(attributeOut) = attribute;

    return call;
}

#pragma mark - ANY / ALL

// ANY products.unitPrice > 100  ->  Products/any(x0:x0/UnitPrice gt 100)
// The key path splits at its first to-many relationship: what comes before
// is the collection, what comes after is compared inside the lambda. A
// further to-many step nests another lambda.
- (ODataExpression)translateLambda:(CPComparisonPredicate)cmp error:(@ref)error
{
    var lambdaName = nil;

    switch ([cmp comparisonPredicateModifier])
    {
        case CPAnyPredicateModifier:
            lambdaName = @"any";
            break;

        case CPAllPredicateModifier:
            lambdaName = @"all";
            break;

        default:
            break;
    }

    var left = [cmp leftExpression];

    if (!lambdaName || !OISIsKeyPathExpression(left))
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedPredicate, [cmp description]);

        return nil;
    }

    // Walk the path to its first collection: a to-many relationship, or an
    // attribute or complex member holding a collection of values.
    var parts = [OISKeyPathOfExpression(left) componentsSeparatedByString:@"."],
        current = _elementType ? nil : _entity,
        currentType = _elementType,
        elementEntity = nil,
        elementType = nil,
        i = 0;

    for (; i < [parts count]; i++)
    {
        var type = nil;

        if (current)
        {
            var rel = [[current relationshipsByName] objectForKey:parts[i]];

            if (rel)
            {
                if ([rel isToMany])
                {
                    elementEntity = [rel destinationEntity];
                    break;
                }

                current = [rel destinationEntity];
                continue;
            }

            var attr = [[current attributesByName] objectForKey:parts[i]];

            if (!attr)
                break;

            type = [[_mapper values] typeNameOfAttribute:attr];
            current = nil;
        }
        else
            [_mapper memberPath:[parts[i]] ofType:currentType memberType:@ref(type)];

        if ([type hasPrefix:@"Collection("] && [type hasSuffix:@")"])
        {
            elementType = [type substringWithRange:CPMakeRange(11, [type length] - 12)];
            break;
        }

        if (!type)
            break;

        currentType = type;
    }

    var direct = [CPComparisonPredicate predicateWithLeftExpression:left
                                                    rightExpression:[cmp rightExpression]
                                                           modifier:CPDirectPredicateModifier
                                                               type:[cmp predicateOperatorType]
                                                            options:[cmp options]];

    // No collection on the path: ANY and ALL of one value is the value.
    if (!elementEntity && !elementType)
        return [self translateComparison:direct error:error];

    var collection = [self mapKeyPath:[[parts subarrayWithRange:CPMakeRange(0, i + 1)] componentsJoinedByString:@"."] error:error];

    if (!collection)
        return nil;

    var rest = [parts subarrayWithRange:CPMakeRange(i + 1, [parts count] - i - 1)],
        variable = @"x" + _lambdaDepth,
        inner = [self innerFor:elementEntity || _entity];

    [inner setElementType:elementType];
    [inner setLambdaVariable:variable];

    var innerLeft = [rest count]
            ? [CPExpression expressionForKeyPath:[rest componentsJoinedByString:@"."]]
            : [CPExpression expressionForEvaluatedObject],
        // The same modifier again: it takes effect only if the rest of the path
        // crosses another collection.
        innerPredicate = [CPComparisonPredicate predicateWithLeftExpression:innerLeft
                                                            rightExpression:[cmp rightExpression]
                                                                   modifier:([rest count] ? [cmp comparisonPredicateModifier] : CPDirectPredicateModifier)
                                                                       type:[cmp predicateOperatorType]
                                                                    options:[cmp options]],
        body = [inner expressionForPredicate:innerPredicate error:error];

    if (!body)
        return nil;

    var lambda = [ODataExpression lambda:lambdaName of:collection variable:variable body:body error:error],
        before = i ? [self toOnesBefore:[[parts subarrayWithRange:CPMakeRange(0, i + 1)] componentsJoinedByString:@"."] error:error] : [];

    return [self known:lambda operands:before negated:_negated error:error];
}

// What a collection at keyPath is reached through that may be null: the
// path to the last to-one before it (Manager, of Manager/Reports), which is
// null where any to-one on the way is.
- (CPArray)toOnesBefore:(CPString)keyPath error:(@ref)error
{
    var parts = [keyPath componentsSeparatedByString:@"."],
        walk = _elementType ? nil : _entity,
        last = 0;

    for (var i = 0; i + 1 < [parts count] && walk; i++)
    {
        var relationship = [[walk relationshipsByName] objectForKey:parts[i]];

        if (!relationship || [relationship isToMany])
            break;

        last = i + 1;
        walk = [relationship destinationEntity];
    }

    if (!last)
        return [];

    var path = [self mapKeyPath:[[parts subarrayWithRange:CPMakeRange(0, last)] componentsJoinedByString:@"."] error:error];

    return path ? [path] : [];
}

#pragma mark - Managed objects as constants

- (BOOL)comparesObjects:(CPExpression)expression
{
    return OISObjectsInExpression(expression) != nil;
}

// An object's key, by wire name: from the store for an object ID, or from
// a managed object's own key attributes.
- (CPDictionary)keysForObject:(id)object entity:(CPEntityDescription)entity error:(@ref)error
{
    var oid = [object isKindOfClass:[CPManagedObject class]] ? [object objectID] : object;

    if ([oid isTemporaryID])
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedExpression, @"An unsaved object has no key to compare");

        return nil;
    }

    var keys = _keysForObjectID ? _keysForObjectID(oid) : nil;

    if (!keys && [object isKindOfClass:[CPManagedObject class]])
    {
        var read = [CPMutableDictionary dictionary],
            attributes = [_mapper keyAttributesForEntity:entity];

        for (var i = 0; i < [attributes count]; i++)
        {
            var attr = attributes[i],
                value = [object valueForKey:[attr name]];

            if (value === nil || value === undefined)
                break;

            [read setObject:value forKey:[_mapper propertyForAttribute:attr]];
        }

        if ([read count])
            keys = read;
    }

    if (![keys count])
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorMissingKey, [CPString stringWithFormat:@"No key for %@", oid]);

        return nil;
    }

    return keys;
}

// A key written as its attribute's type: a Guid key, kept as a string,
// is still an unquoted Guid literal.
- (ODataExpression)keyLiteral:(id)value property:(CPString)wire entity:(CPEntityDescription)entity error:(@ref)error
{
    var attributes = [_mapper keyAttributesForEntity:entity];

    for (var i = 0; i < [attributes count]; i++)
    {
        var attr = attributes[i];

        if ([[_mapper propertyForAttribute:attr] isEqualToString:wire])
            return [self literalFromText:[[_mapper values] literalForValue:value attribute:attr] error:error];
    }

    return [self literalFromText:[[_mapper values] literalForValue:value attribute:nil] error:error];
}

// category == %@  ->  Category/CategoryID eq 2
// self IN %@      ->  ProductID in (1, 2)
// Objects compare by key, over the path to them; a compound key compares
// each part.
- (ODataExpression)translateObjectComparison:(CPComparisonPredicate)cmp error:(@ref)error
{
    var left = [cmp leftExpression],
        target = nil,
        path = nil;

    if ([left expressionType] == CPEvaluatedObjectExpressionType)
    {
        target = _entity;

        if (_lambdaVariable)
        {
            path = [ODataExpression variable:_lambdaVariable error:error];

            if (!path)
                return nil;
        }
    }
    else if (OISIsKeyPathExpression(left))
    {
        var current = _entity,
            keyPath = OISKeyPathOfExpression(left),
            parts = [keyPath componentsSeparatedByString:@"."];

        for (var i = 0; i < [parts count]; i++)
        {
            var rel = [[current relationshipsByName] objectForKey:parts[i]];

            if (!rel || [rel isToMany])
            {
                current = nil;
                break;
            }

            current = [rel destinationEntity];
        }

        target = current;
        path = [self mapKeyPath:keyPath error:error];

        if (!path)
            return nil;
    }

    if (!target)
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedPredicate,
                                     [CPString stringWithFormat:@"Objects compare only with self or a to-one relationship: %@", cmp]);

        return nil;
    }

    var clauses = [CPMutableArray array],
        singles = [CPMutableArray array],
        singleKey = YES,
        objects = OISObjectsInExpression([cmp rightExpression]);

    for (var i = 0; i < [objects count]; i++)
    {
        var keys = [self keysForObject:objects[i] entity:target error:error];

        if (!keys)
            return nil;

        var parts = [CPMutableArray array],
            wires = [[keys allKeys] sortedArrayUsingSelector:@selector(compare:)];

        for (var w = 0; w < [wires count]; w++)
        {
            var wire = wires[w],
                property = [ODataExpression member:wire of:path error:error];

            if (!property)
                return nil;

            var literal = [self keyLiteral:[keys objectForKey:wire] property:wire entity:target error:error];

            if (!literal)
                return nil;

            var equal = [ODataExpression binary:@"eq" left:property right:literal error:error];

            if (!equal)
                return nil;

            [parts addObject:equal];

            if ([keys count] == 1)
                [singles addObject:[property, literal]];
        }

        singleKey = singleKey && [keys count] == 1;
        [clauses addObject:OISJoined(parts, @"and", YES, error)];
    }

    switch ([cmp predicateOperatorType])
    {
        case CPEqualToPredicateOperatorType:
            if ([clauses count] == 1)
                return clauses[0];

            break;

        case CPNotEqualToPredicateOperatorType:
            if ([clauses count] == 1)
                return [ODataExpression unary:@"not" operand:clauses[0] error:error];

            break;

        case CPInPredicateOperatorType:
            if (singleKey)
            {
                var literals = [CPMutableArray array];

                for (var i = 0; i < [singles count]; i++)
                    [literals addObject:singles[i][1]];

                return [self membership:[singles firstObject][0] literals:literals error:error];
            }

            return OISJoined(clauses, @"or", NO, error);

        default:
            break;
    }

    if (error)
        @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedPredicate, [cmp description]);

    return nil;
}

#pragma mark - Literals

- (ODataExpression)literal:(id)value error:(@ref)error
{
    // gnustep-base parses {1, 3} into a constant array of constant
    // expressions.
    while ([value isKindOfClass:[CPExpression class]] && [value expressionType] == CPConstantValueExpressionType)
        value = [value constantValue];

    if ([value isKindOfClass:[CPArray class]] || [value isKindOfClass:[CPSet class]])
    {
        var parts = [CPMutableArray array],
            members = [value isKindOfClass:[CPSet class]] ? [value allObjects] : value;

        for (var i = 0; i < [members count]; i++)
        {
            var part = [self literal:members[i] error:error];

            if (!part)
                return nil;

            [parts addObject:part];
        }

        return [ODataExpression list:parts];
    }

    var text = _comparedType ? [[_mapper values] literalForValue:value typeName:_comparedType]
                             : [[_mapper values] literalForValue:value attribute:_comparedAttribute];

    return [self literalFromText:text error:error];
}

// The type a key path ends at when that is no attribute: a complex value's
// member, or inside a lambda over values, the element or its member.
- (CPString)typeAtExpression:(CPExpression)expression
{
    var type = nil;

    // LATER: ODataFunctionExpression
    if (CPClassFromString(@"ODataFunctionExpression") && [expression isKindOfClass:[ODataFunctionExpression class]])
    {
        [self translateODataFunction:expression type:@ref(type) attribute:nil error:nil];

        return type;
    }

    if ([expression expressionType] == CPEvaluatedObjectExpressionType)
        return _elementType;

    if (!OISIsKeyPathExpression(expression))
        return nil;

    if (_elementType)
        [_mapper memberPath:[OISKeyPathOfExpression(expression) componentsSeparatedByString:@"."] ofType:_elementType memberType:@ref(type)];
    else
        [_mapper propertyPathForKeyPath:OISKeyPathOfExpression(expression) entity:_entity memberType:@ref(type)];

    return type;
}

// The attribute at the end of a key path, through to-one relationships.
- (CPAttributeDescription)attributeAtExpression:(CPExpression)expression
{
    // LATER: ODataFunctionExpression
    if (CPClassFromString(@"ODataFunctionExpression") && [expression isKindOfClass:[ODataFunctionExpression class]])
    {
        var attribute = nil;

        [self translateODataFunction:expression type:nil attribute:@ref(attribute) error:nil];

        return attribute;
    }

    if (CPClassFromString(@"ODataTheseExpression") && [expression isKindOfClass:[ODataTheseExpression class]])
    {
        // What a sum, min or max of an attribute compares as; an average or a
        // count is a number of its own.
        var these = expression,
            same = [[@"sum", @"min", @"max"] containsObject:[these method] || @""];

        return same ? [self attributeAtKeyPath:[these aggregatedKeyPath] entity:_entity] : nil;
    }

    if (!OISIsKeyPathExpression(expression) || _elementType)
        return nil;

    return [self attributeAtKeyPath:OISKeyPathOfExpression(expression) entity:_entity];
}

- (CPAttributeDescription)attributeAtKeyPath:(CPString)keyPath entity:(CPEntityDescription)entity
{
    var current = entity,
        found = nil,
        parts = [keyPath componentsSeparatedByString:@"."];

    for (var i = 0; i < [parts count]; i++)
    {
        var part = parts[i];

        if (found || !current)
            return nil;

        found = [[current attributesByName] objectForKey:part];

        var subentities = [current subentities];

        for (var s = 0; s < [subentities count]; s++)
        {
            if (!found)
                found = [[subentities[s] attributesByName] objectForKey:part];
        }

        if (!found)
        {
            var rel = [[current relationshipsByName] objectForKey:part];

            current = [rel destinationEntity];
        }
    }

    return found;
}

@end
