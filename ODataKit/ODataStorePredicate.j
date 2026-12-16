/*
 * ODataStorePredicate.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataKit/ODataStorePredicate.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// A predicate in the words of a store that reads inside values.
//
// ODataPredicateBuilder writes any, all and $count over a collection of
// values, and geo.distance, as expressions evaluated over objects: every
// Core Data can do that. FreeCoreData's SQL stores can ask the same of the
// database, where the model says how the value is kept:
//
//   a collection of values   a Transformable attribute, its userInfo
//                            naming the elements' type (CDArrayElementType:
//                            String, Integer 32, Double, ...)
//   a point                  a composite attribute of latitude and
//                            longitude (ODataGeographyPoint.j)
//
// and where the predicate is in the few forms they translate. This says
// one the builder made in those forms. It means the same, for an attribute
// that has no array and for an element that is null too: SQL has three
// truths where a predicate has two, so what is null is asked apart.
//
// Whether a store then does answer it is the store's to say.
//
// PORT: FreeCoreData for Cappuccino's stores answer every predicate in
// memory, so none of them needs this; it is here for a page that hands a
// filter on to a store that does, and so that ODataKit's changes to it
// carry over.

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>

@import "ODataGeographyPoint.j"
@import "OISValuesExpression.j"

var OISStoreConstant = function(value)
{
    return [CPExpression expressionForConstantValue:value];
};

var OISComparison = function(/* CPExpression */ left, /* CPPredicateOperatorType */ type, /* CPExpression */ right, options, modifier)
{
    return [CPComparisonPredicate predicateWithLeftExpression:left rightExpression:right modifier:modifier type:type options:options];
};

var OISBoth = function(a, b)
{
    return [CPCompoundPredicate andPredicateWithSubpredicates:[a, b]];
};

var OISEither = function(a, b)
{
    return [CPCompoundPredicate orPredicateWithSubpredicates:[a, b]];
};

// TRUEPREDICATE or FALSEPREDICATE: 1 or 0; anything else -1.
var OISTruthOf = function(/* CPPredicate */ p)
{
    if ([p isKindOfClass:[CPCompoundPredicate class]] || [p isKindOfClass:[CPComparisonPredicate class]])
        return -1;

    var format = [p predicateFormat];

    return format === @"TRUEPREDICATE" ? 1 : format === @"FALSEPREDICATE" ? 0 : -1;
};

var OISIsNone = function(value)
{
    return value == nil || value === [CPNull null];
};

// The operator of a comparison with its sides swapped; nil for one that
// cannot be. PORT: answered, where ODataKit's sets it through a pointer.
var OISSwapOperator = function(type)
{
    switch (type)
    {
        case CPLessThanPredicateOperatorType:
            return CPGreaterThanPredicateOperatorType;
        case CPLessThanOrEqualToPredicateOperatorType:
            return CPGreaterThanOrEqualToPredicateOperatorType;
        case CPGreaterThanPredicateOperatorType:
            return CPLessThanPredicateOperatorType;
        case CPGreaterThanOrEqualToPredicateOperatorType:
            return CPLessThanOrEqualToPredicateOperatorType;
        case CPEqualToPredicateOperatorType:
        case CPNotEqualToPredicateOperatorType:
            return type;
        default:
            return nil;
    }
};

// The operator that holds, of two values that are there, where this one
// does not; nil for one that has none.
var OISNegateOperator = function(type)
{
    switch (type)
    {
        case CPLessThanPredicateOperatorType:
            return CPGreaterThanOrEqualToPredicateOperatorType;
        case CPLessThanOrEqualToPredicateOperatorType:
            return CPGreaterThanPredicateOperatorType;
        case CPGreaterThanPredicateOperatorType:
            return CPLessThanOrEqualToPredicateOperatorType;
        case CPGreaterThanOrEqualToPredicateOperatorType:
            return CPLessThanPredicateOperatorType;
        case CPEqualToPredicateOperatorType:
            return CPNotEqualToPredicateOperatorType;
        case CPNotEqualToPredicateOperatorType:
            return CPEqualToPredicateOperatorType;
        default:
            return nil;
    }
};

var OISIsOrder = function(type)
{
    return OISSwapOperator(type) != nil;
};

// A count compared with n: does it hold?
var OISCountHolds = function(count, type, n)
{
    switch (type)
    {
        case CPLessThanPredicateOperatorType:
            return count < n;
        case CPLessThanOrEqualToPredicateOperatorType:
            return count <= n;
        case CPGreaterThanPredicateOperatorType:
            return count > n;
        case CPGreaterThanOrEqualToPredicateOperatorType:
            return count >= n;
        case CPNotEqualToPredicateOperatorType:
            return count != n;
        default:
            return count == n;
    }
};

var OISWordOf = function(type)
{
    switch (type)
    {
        case CPLessThanPredicateOperatorType:
            return @"<";
        case CPLessThanOrEqualToPredicateOperatorType:
            return @"<=";
        case CPGreaterThanPredicateOperatorType:
            return @">";
        case CPGreaterThanOrEqualToPredicateOperatorType:
            return @">=";
        case CPEqualToPredicateOperatorType:
            return @"==";
        case CPNotEqualToPredicateOperatorType:
            return @"!=";
        case CPInPredicateOperatorType:
            return @"IN";
        case CPBeginsWithPredicateOperatorType:
            return @"BEGINSWITH";
        case CPEndsWithPredicateOperatorType:
            return @"ENDSWITH";
        case CPContainsPredicateOperatorType:
            return @"CONTAINS";
        case CPLikePredicateOperatorType:
            return @"LIKE";
        case CPMatchesPredicateOperatorType:
            return @"MATCHES";
        default:
            return nil;
    }
};

// What is more than any count.
var OISMostCount = Number.MAX_VALUE;

#pragma mark - The elements of a collection

// One element's test, $v's: what a SUBQUERY over a collection of values
// asks of each. An element is null or it is there. The stores translate no
// comparison with nil, so the two are told apart here: the test of one
// that is there, in comparisons with no nil and no NOT around them; and
// whether a null one passes.
@implementation OISElementTest : CPObject
{
    CPPredicate _predicate;
    CPString    _variable;
    CPString    _elementType;
}

+ (id)testOf:(CPPredicate)predicate variable:(CPString)variable elementType:(CPString)elementType
{
    var test = [[self alloc] init];

    test._predicate = predicate;
    test._variable = variable;
    test._elementType = elementType;

    return test;
}

// The least value of the type, or all there are: what is compared with it
// is there.
- (id)leastValue
{
    var numbers = {
            "Edm.Byte": 0, "Edm.SByte": -128, "Edm.Int16": -32768, "Edm.Int32": -2147483648, "Edm.Int64": -9223372036854775808,
            "Edm.Double": -Number.MAX_VALUE, "Edm.Single": -3.4028234663852886e38, "Edm.Duration": -Number.MAX_VALUE
        };

    if (Object.prototype.hasOwnProperty.call(numbers, _elementType))
        return numbers[_elementType];

    if (_elementType === @"Edm.String" || _elementType === @"Edm.Guid" || _elementType === @"Edm.TimeOfDay")
        return @"";

    if (_elementType === @"Edm.DateTimeOffset" || _elementType === @"Edm.Date")
        return [CPDate distantPast];

    return nil;
}

- (CPPredicate)thereness:(CPExpression)element modifier:(CPComparisonPredicateModifier)modifier
{
    if (_elementType === @"Edm.Boolean")
        return OISComparison(element, CPInPredicateOperatorType, OISStoreConstant([NO, YES]), 0, modifier);

    var least = [self leastValue];

    return least != nil ? OISComparison(element, CPGreaterThanOrEqualToPredicateOperatorType, OISStoreConstant(least), 0, modifier) : nil;
}

// An element is there: what every value of the type is, and null is not;
// nil for a type with no such test.
- (CPPredicate)isThere
{
    return [self thereness:[CPExpression expressionForVariable:_variable] modifier:CPDirectPredicateModifier];
}

// Of the whole array: all of its elements are.
- (CPPredicate)allAreThereIn:(CPString)keyPath
{
    return [self thereness:[CPExpression expressionForKeyPath:keyPath] modifier:CPAllPredicateModifier];
}

// A comparison of the element with a constant; nil for anything else.
- (CPComparisonPredicate)comparisonIn:(CPPredicate)p
{
    if (![p isKindOfClass:[CPComparisonPredicate class]])
        return nil;

    if ([p comparisonPredicateModifier] != CPDirectPredicateModifier || ([p options] & ~CPCaseInsensitivePredicateOption))
        return nil;

    if (!OISWordOf([p predicateOperatorType]))
        return nil;

    if ([[p leftExpression] expressionType] != CPVariableExpressionType || [[p leftExpression] variable] !== _variable)
        return nil;

    if ([[p rightExpression] expressionType] != CPConstantValueExpressionType)
        return nil;

    if ([p predicateOperatorType] == CPInPredicateOperatorType && ![[[p rightExpression] constantValue] isKindOfClass:[CPArray class]])
        return nil;

    return p;
}

// Of an element that is there; nil when the stores have no form of it.
- (CPPredicate)test
{
    return [self test:_predicate negated:NO];
}

// p of an element that is there, or where it does not hold of one: the
// NOTs taken into the comparisons.
- (CPPredicate)test:(CPPredicate)p negated:(BOOL)negated
{
    var truth = OISTruthOf(p);

    if (truth >= 0)
        return [CPPredicate predicateWithValue:(truth == 1) != negated];

    if ([p isKindOfClass:[CPCompoundPredicate class]])
    {
        if ([p compoundPredicateType] == CPNotPredicateType)
            return [self test:[[p subpredicates] firstObject] negated:!negated];

        var and = ([p compoundPredicateType] == CPAndPredicateType) != negated,
            parts = [],
            decided = nil,
            subpredicates = [p subpredicates];

        for (var i = 0; i < [subpredicates count]; i++)
        {
            var part = [self test:subpredicates[i] negated:negated];

            if (!part)
                return nil;

            var known = OISTruthOf(part);

            if (known == (and ? 0 : 1))
                decided = part;

            if (known < 0)
                [parts addObject:part];
        }

        if (decided)
            return decided;

        if (![parts count])
            return [CPPredicate predicateWithValue:and];

        if ([parts count] == 1)
            return [parts firstObject];

        return and ? [CPCompoundPredicate andPredicateWithSubpredicates:parts] : [CPCompoundPredicate orPredicateWithSubpredicates:parts];
    }

    var c = [self comparisonIn:p];

    if (!c)
        return nil;

    var type = [c predicateOperatorType],
        constant = [[c rightExpression] constantValue];

    if (type == CPInPredicateOperatorType)
    {
        var values = [];

        for (var i = 0; i < [constant count]; i++)
        {
            if (!OISIsNone(constant[i]))
                [values addObject:constant[i]];
        }

        if (![values count])
            return [CPPredicate predicateWithValue:negated];

        if (!negated)
            return OISComparison([c leftExpression], type, OISStoreConstant(values), [c options], CPDirectPredicateModifier);

        var others = [];

        for (var i = 0; i < [values count]; i++)
            [others addObject:OISComparison([c leftExpression], CPNotEqualToPredicateOperatorType, OISStoreConstant(values[i]), [c options], CPDirectPredicateModifier)];

        return [others count] == 1 ? [others firstObject] : [CPCompoundPredicate andPredicateWithSubpredicates:others];
    }

    if (OISIsNone(constant))
    {
        if (type != CPEqualToPredicateOperatorType && type != CPNotEqualToPredicateOperatorType)
            return [CPPredicate predicateWithValue:negated];

        return [CPPredicate predicateWithValue:(type == CPNotEqualToPredicateOperatorType) != negated];
    }

    if (!negated)
        return p;

    var negatedType = OISNegateOperator(type);

    if (negatedType != nil)
        return OISComparison([c leftExpression], negatedType, [c rightExpression], [c options], CPDirectPredicateModifier);

    // NOT a pattern: which a null element would pass in memory, and not in SQL.
    var there = [self isThere];

    return there ? OISBoth(there, [CPCompoundPredicate notPredicateWithSubpredicate:p]) : nil;
}

- (BOOL)nullPasses
{
    return [self nullPasses:_predicate];
}

// As the builder's predicate is evaluated: equal to nil, and to nothing
// else.
- (BOOL)nullPasses:(CPPredicate)p
{
    var truth = OISTruthOf(p);

    if (truth >= 0)
        return truth == 1;

    if ([p isKindOfClass:[CPCompoundPredicate class]])
    {
        if ([p compoundPredicateType] == CPNotPredicateType)
            return ![self nullPasses:[[p subpredicates] firstObject]];

        var and = [p compoundPredicateType] == CPAndPredicateType,
            subpredicates = [p subpredicates];

        for (var i = 0; i < [subpredicates count]; i++)
        {
            if ([self nullPasses:subpredicates[i]] != and)
                return !and;
        }

        return and;
    }

    var constant = [[p rightExpression] constantValue];

    switch ([p predicateOperatorType])
    {
        case CPEqualToPredicateOperatorType:
            return OISIsNone(constant);
        case CPNotEqualToPredicateOperatorType:
            return !OISIsNone(constant);
        case CPInPredicateOperatorType:
            return [constant containsObject:[CPNull null]];
        default:
            return NO;
    }
}

// Whether a null one passes test: in the stores, only != holds for it.
- (BOOL)nullPassesTest
{
    return [self nullPassesTest:[self test]];
}

- (BOOL)nullPassesTest:(CPPredicate)p
{
    var truth = OISTruthOf(p);

    if (truth >= 0)
        return truth == 1;

    if ([p isKindOfClass:[CPCompoundPredicate class]])
    {
        if ([p compoundPredicateType] == CPNotPredicateType)
            return NO;  // NOT unknown is unknown

        var and = [p compoundPredicateType] == CPAndPredicateType,
            subpredicates = [p subpredicates];

        for (var i = 0; i < [subpredicates count]; i++)
        {
            if ([self nullPassesTest:subpredicates[i]] != and)
                return !and;
        }

        return and;
    }

    return [p predicateOperatorType] == CPNotEqualToPredicateOperatorType;
}

@end

#pragma mark - The predicate

@implementation ODataStorePredicate : CPObject
{
    CPEntityDescription _entity @accessors(property=entity);
}

+ (BOOL)expressionReadsInsideValues:(CPExpression)e
{
    if (e == nil || ![e isKindOfClass:[CPExpression class]])
        return NO;

    if ([e isKindOfClass:[OISValuesExpression class]] || [e isKindOfClass:[ODataGeoDistanceExpression class]])
        return YES;

    if ([e expressionType] == CPSubqueryExpressionType)
        return [self expressionReadsInsideValues:[e collection]] || [self predicateReadsInsideValues:[e predicate]];

    if ([e expressionType] == CPFunctionExpressionType)
    {
        var args = [e arguments] || [];

        for (var i = 0; i < [args count]; i++)
        {
            if ([self expressionReadsInsideValues:args[i]])
                return YES;
        }
    }

    return NO;
}

// Whether a predicate has anything in it to be said another way: one that
// has not is a store's as it is.
+ (BOOL)predicateReadsInsideValues:(CPPredicate)predicate
{
    if ([predicate isKindOfClass:[CPCompoundPredicate class]])
    {
        var subpredicates = [predicate subpredicates];

        for (var i = 0; i < [subpredicates count]; i++)
        {
            if ([self predicateReadsInsideValues:subpredicates[i]])
                return YES;
        }

        return NO;
    }

    if (![predicate isKindOfClass:[CPComparisonPredicate class]])
        return NO;

    return [self expressionReadsInsideValues:[predicate leftExpression]] || [self expressionReadsInsideValues:[predicate rightExpression]];
}

// The predicate, of objects of the entity, in those forms: itself when it
// reads inside no value; nil when there is no such form of it (elements
// compared with another property, a distance between two attributes, a
// point kept as an archive, arithmetic on a $count or a distance).
+ (CPPredicate)storePredicateForPredicate:(CPPredicate)predicate entity:(CPEntityDescription)entity
{
    var writer = [[self alloc] init];

    [writer setEntity:entity];

    return [writer predicate:predicate];
}

- (CPPredicate)predicate:(CPPredicate)p
{
    if (![ODataStorePredicate predicateReadsInsideValues:p])
        return p;

    if ([p isKindOfClass:[CPCompoundPredicate class]])
    {
        var parts = [],
            subpredicates = [p subpredicates];

        for (var i = 0; i < [subpredicates count]; i++)
        {
            var part = [self predicate:subpredicates[i]];

            if (!part)
                return nil;

            [parts addObject:part];
        }

        return [[CPCompoundPredicate alloc] initWithType:[p compoundPredicateType] subpredicates:parts];
    }

    var asked = [p leftExpression],
        withExpression = [p rightExpression],
        type = [p predicateOperatorType];

    if ([p comparisonPredicateModifier] != CPDirectPredicateModifier || [p options] || !OISIsOrder(type))
        return nil;

    if ([asked expressionType] == CPConstantValueExpressionType)
    {
        var swap = asked;

        asked = withExpression;
        withExpression = swap;
        type = OISSwapOperator(type);
    }

    if ([withExpression expressionType] != CPConstantValueExpressionType)
        return nil;

    if ([asked isKindOfClass:[ODataGeoDistanceExpression class]])
        return [self distance:asked type:type value:[withExpression constantValue]];

    if ([asked expressionType] == CPFunctionExpressionType && [asked function] === @"count:" && [[asked arguments] count] == 1)
        return [self countOf:[[asked arguments] firstObject] type:type value:[withExpression constantValue]];

    return nil;
}

#pragma mark Collections of values

// How many elements a collection has, or of them pass a test, compared
// with a number.
- (CPPredicate)countOf:(CPExpression)counted type:(CPPredicateOperatorType)type value:(id)value
{
    if (typeof value !== "number" || value != Math.floor(value) || Math.abs(value) > 9e15)
        return nil;

    var n = value,
        subquery = [counted expressionType] == CPSubqueryExpressionType,
        values = subquery ? [counted collection] : counted;

    if (![values isKindOfClass:[OISValuesExpression class]] || [[values source] expressionType] != CPKeyPathExpressionType)
        return nil;

    var keyPath = [[values source] keyPath];

    if (!subquery)
        return [self elementsOf:keyPath passing:nil variable:nil type:type number:n];

    var test = [OISElementTest testOf:[counted predicate] variable:[counted variable] elementType:[values elementTypeName]],
        there = [test test];

    if (!there)
        return nil;

    var pass = [test nullPasses],
        passTest = [test nullPassesTest];

    if (!pass && passTest)
    {
        // The null ones out: they pass what the store is asked, not the test.
        var isThere = [test isThere];

        if (!isThere)
            return nil;

        there = OISTruthOf(there) == 1 ? isThere : OISBoth(isThere, there);
    }

    var passing = [self elementsOf:keyPath passing:there variable:[counted variable] type:type number:n];

    if (!pass || passTest)
        return passing;

    // A null one passes the test, which what the store is asked cannot say:
    // asked apart, where it is only whether any does, or none.
    var allThere = [test allAreThereIn:keyPath];

    if (!allThere)
        return nil;

    var none = OISCountHolds(0, type, n) && !OISCountHolds(1, type, n) && !OISCountHolds(OISMostCount, type, n),
        some = !OISCountHolds(0, type, n) && OISCountHolds(1, type, n) && OISCountHolds(OISMostCount, type, n),
        array = [CPExpression expressionForKeyPath:keyPath];

    if (none)
        return OISBoth(passing, OISEither(OISComparison(array, CPEqualToPredicateOperatorType, OISStoreConstant(nil), 0, CPDirectPredicateModifier), allThere));

    if (some)
        return OISEither(passing, OISBoth(OISComparison(array, CPNotEqualToPredicateOperatorType, OISStoreConstant(nil), 0, CPDirectPredicateModifier),
                                          [CPCompoundPredicate notPredicateWithSubpredicate:allThere]));

    return nil;
}

// keyPath.@count, or SUBQUERY(keyPath, $v, test).@count, compared with n.
// An attribute with no array has no elements; its count in a store is
// null, not 0, so it is asked for first.
- (CPPredicate)elementsOf:(CPString)keyPath passing:(CPPredicate)test variable:(CPString)variable
                     type:(CPPredicateOperatorType)type number:(int)n
{
    var ofNone = OISCountHolds(0, type, n),
        count = nil,
        truth = test ? OISTruthOf(test) : 1;

    if (truth == 0)
        return [CPPredicate predicateWithValue:ofNone];

    if (truth == 1)
        count = [CPExpression expressionForKeyPath:keyPath + @".@count"];
    else
    {
        // From text: only so is SUBQUERY(...).@count made alike by every Foundation.
        var values = [keyPath],
            format = @"SUBQUERY(%K, $" + variable + @", " + [self formatOf:test values:values] + @").@count == 0";

        count = [[CPPredicate predicateWithFormat:format argumentArray:values] leftExpression];
    }

    var counted = OISComparison(count, type, OISStoreConstant(n), 0, CPDirectPredicateModifier),
        array = [CPExpression expressionForKeyPath:keyPath];

    return ofNone ? OISEither(OISComparison(array, CPEqualToPredicateOperatorType, OISStoreConstant(nil), 0, CPDirectPredicateModifier), counted)
                  : OISBoth(OISComparison(array, CPNotEqualToPredicateOperatorType, OISStoreConstant(nil), 0, CPDirectPredicateModifier), counted);
}

// An element's test as a format, its constants apart.
- (CPString)formatOf:(CPPredicate)p values:(CPMutableArray)values
{
    if ([p isKindOfClass:[CPCompoundPredicate class]])
    {
        var parts = [],
            subpredicates = [p subpredicates];

        for (var i = 0; i < [subpredicates count]; i++)
            [parts addObject:@"(" + [self formatOf:subpredicates[i] values:values] + @")"];

        if ([p compoundPredicateType] == CPNotPredicateType)
            return @"NOT " + [parts firstObject];

        return [parts componentsJoinedByString:[p compoundPredicateType] == CPAndPredicateType ? @" AND " : @" OR "];
    }

    [values addObject:[[p rightExpression] constantValue]];

    return @"$" + [[p leftExpression] variable] + @" " + OISWordOf([p predicateOperatorType]) +
           ([p options] & CPCaseInsensitivePredicateOption ? @"[c]" : @"") + @" %@";
}

#pragma mark Distances

// A geo.distance (ODataGeoDistanceExpression) likewise, to select and sort
// by; nil for any other expression.
+ (CPExpression)storeExpressionForDistance:(CPExpression)distance entity:(CPEntityDescription)entity
{
    if (![distance isKindOfClass:[ODataGeoDistanceExpression class]])
        return nil;

    var from = [distance from],
        to = [distance to];

    if ([from expressionType] == CPConstantValueExpressionType)
    {
        var swap = from;

        from = to;
        to = swap;
    }

    if ([from expressionType] != CPKeyPathExpressionType || [to expressionType] != CPConstantValueExpressionType)
        return nil;

    // The entity's own: one reached through a relationship is not measured.
    if (![ODataGeographyPoint isKeptInCompositeAttribute:[[entity attributesByName] objectForKey:[from keyPath]]])
        return nil;

    var point = [to constantValue];

    if (![point isKindOfClass:[ODataGeographyPoint class]])
        return nil;

    // FreeCoreData's CDDistanceExpression(): its name for the function, so
    // that nothing of FreeCoreData's need be linked.
    return [CPExpression expressionForFunction:[CPExpression expressionForKeyPath:[from keyPath]]
                                  selectorName:@"cd_distanceToLatitude:longitude:"
                                     arguments:[OISStoreConstant([point latitude]), OISStoreConstant([point longitude])]];
}

- (CPPredicate)distance:(CPExpression)distance type:(CPPredicateOperatorType)type value:(id)value
{
    if (!OISIsNone(value) && typeof value !== "number")
        return nil;

    var measured = [ODataStorePredicate storeExpressionForDistance:distance entity:_entity];

    return measured ? OISComparison(measured, type, OISStoreConstant(OISIsNone(value) ? nil : value), 0, CPDirectPredicateModifier) : nil;
}

@end
