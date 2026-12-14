/*
 * ODataFunctionExpression.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataIncrementalStore/ODataFunctionExpression.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// A service's functions inside $filter and $orderby.
//
// A function bound to an entity type is a computed property of its
// entities, and the service can filter and sort by it (Part 2 section
// 5.1.1.12, a function call in a path):
//
//   // People?$filter=NS.GetFavoriteAirline()/Name eq 'American Airlines'
//   var airline = [ODataFunctionExpression expressionForFunction:@"GetFavoriteAirline"
//                                                      onKeyPath:nil parameters:nil resultKeyPath:@"name"];
//   [fetch setPredicate:[CPComparisonPredicate predicateWithLeftExpression:airline
//                                                          rightExpression:[CPExpression expressionForConstantValue:@"American Airlines"]
//                                                                 modifier:CPDirectPredicateModifier
//                                                                     type:CPEqualToPredicateOperatorType options:0]];
//
//   // Animals?$orderby=Zoo.Age(On=2024-01-01) desc
//   [fetch setSortDescriptors:[[ODataSortDescriptor sortDescriptorWithExpression:age ascending:NO]]];
//
// The function is found in $metadata, bound to the entity the key path
// leads to (the fetched one when there is none), or to a collection when
// it ends in a to-many relationship. Parameters are written as literals of
// their declared types. The result key path goes on into the result: an
// entity's attributes and relationships, a complex value's members.
//
// PORT: evaluated in memory, as by -[CPArray filteredArrayUsingPredicate:],
// ODataKit's expression calls the function on the object, over the
// network, and waits. Nothing waits here, and operation calls are not
// translated: in memory the expression has no value.

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>

@implementation ODataFunctionExpression : CPExpression
{
    CPString     _functionName   @accessors(readonly, property=functionName);
    CPString     _bindingKeyPath @accessors(readonly, property=bindingKeyPath);
    CPDictionary _parameters     @accessors(readonly, property=parameters);
    CPString     _resultKeyPath  @accessors(readonly, property=resultKeyPath);
}

+ (id)expressionForFunction:(CPString)name
                  onKeyPath:(CPString)keyPath
                 parameters:(CPDictionary)parameters
              resultKeyPath:(CPString)resultKeyPath
{
    var e = [[self alloc] initWithExpressionType:CPFunctionExpressionType];

    [e _setFunctionName:name bindingKeyPath:keyPath parameters:parameters resultKeyPath:resultKeyPath];

    return e;
}

// PORT only: what ODataKit sets through the instance variables.
- (void)_setFunctionName:(CPString)name bindingKeyPath:(CPString)keyPath parameters:(CPDictionary)parameters resultKeyPath:(CPString)resultKeyPath
{
    _functionName = name || @"";
    _bindingKeyPath = [keyPath length] ? keyPath : nil;
    _parameters = parameters ? [parameters copy] : @{};
    _resultKeyPath = [resultKeyPath length] ? resultKeyPath : nil;
}

- (id)initWithCoder:(CPCoder)coder
{
    self = [super initWithExpressionType:CPFunctionExpressionType];

    if (!self)
        return nil;

    [self _setFunctionName:[coder decodeObjectForKey:@"ODataFunctionName"]
            bindingKeyPath:[coder decodeObjectForKey:@"ODataBindingKeyPath"]
                parameters:[coder decodeObjectForKey:@"ODataParameters"]
             resultKeyPath:[coder decodeObjectForKey:@"ODataResultKeyPath"]];

    return self;
}

- (void)encodeWithCoder:(CPCoder)coder
{
    [coder encodeObject:_functionName forKey:@"ODataFunctionName"];
    [coder encodeObject:_bindingKeyPath forKey:@"ODataBindingKeyPath"];
    [coder encodeObject:_parameters forKey:@"ODataParameters"];
    [coder encodeObject:_resultKeyPath forKey:@"ODataResultKeyPath"];
}

// Immutable, as expressions are.
- (id)copy
{
    return self;
}

- (CPString)function
{
    return _functionName;
}

- (CPArray)arguments
{
    return [];
}

- (BOOL)isEqual:(id)other
{
    if (other === self)
        return YES;

    if (![other isKindOfClass:[ODataFunctionExpression class]])
        return NO;

    return [[other functionName] isEqualToString:_functionName] && [[other parameters] isEqual:_parameters] &&
           ([other bindingKeyPath] == _bindingKeyPath || !![[other bindingKeyPath] isEqual:_bindingKeyPath]) &&
           ([other resultKeyPath] == _resultKeyPath || !![[other resultKeyPath] isEqual:_resultKeyPath]);
}

- (CPString)description
{
    var arguments = [],
        names = [[_parameters allKeys] sortedArrayUsingSelector:@selector(compare:)];

    for (var i = 0; i < [names count]; i++)
        arguments.push([CPString stringWithFormat:@"%@=%@", names[i], [_parameters objectForKey:names[i]]]);

    var call = [CPString stringWithFormat:@"%@(%@)", _functionName, arguments.join(@",")];

    if (_bindingKeyPath)
        call = [CPString stringWithFormat:@"%@.%@", _bindingKeyPath, call];

    if (_resultKeyPath)
        call = [CPString stringWithFormat:@"%@.%@", call, _resultKeyPath];

    return call;
}

- (CPString)predicateFormat
{
    return [self description];
}

- (id)expressionValueWithObject:(id)object context:(CPDictionary)context
{
    // LATER: operation calls (ODataOperationCall's -invokeODataOperation:parameters:error:,
    // which waits for the service): the function on the object, and the
    // result key path's value in what it answers.
    return nil;
}

@end

// An aggregate of the collection the predicate filters, its "current
// collection" (Data Aggregation section 3.6): $these/aggregate(Amount with
// sum), or $these/$count. A value like any other in a comparison or in
// arithmetic, at a service that has Data Aggregation:
//
//   // Sales?$filter=Amount mul 3 ge $these/aggregate(Amount with sum)
//   var total = [ODataTheseExpression expressionForAggregate:@"sum" keyPath:@"amount"];
//   [fetch setPredicate:[CPComparisonPredicate predicateWithLeftExpression:[CPExpression expressionWithFormat:@"amount * 3"]
//                                                          rightExpression:total modifier:CPDirectPredicateModifier
//                                                                     type:CPGreaterThanOrEqualToPredicateOperatorType options:0]];
//
// The collection is the entity's set, as the caller may see it, before the
// rest of the $filter. The aggregate is sum, average, min, max or
// countdistinct, of a key path through to-one relationships to an
// attribute. Evaluated in memory, it reads the entity's objects in the
// evaluated object's context and aggregates them.
@implementation ODataTheseExpression : CPExpression
{
    // nil for $count.
    CPString _method            @accessors(readonly, property=method);
    CPString _aggregatedKeyPath @accessors(readonly, property=aggregatedKeyPath);
}

+ (id)expressionForAggregate:(CPString)method keyPath:(CPString)keyPath
{
    var e = [[self alloc] initWithExpressionType:CPFunctionExpressionType];

    [e _setMethod:method aggregatedKeyPath:keyPath];

    return e;
}

+ (id)expressionForCount
{
    var e = [[self alloc] initWithExpressionType:CPFunctionExpressionType];

    [e _setMethod:nil aggregatedKeyPath:nil];

    return e;
}

// PORT only: what ODataKit sets through the instance variables.
- (void)_setMethod:(CPString)method aggregatedKeyPath:(CPString)keyPath
{
    _method = method || nil;
    _aggregatedKeyPath = keyPath || nil;
}

- (id)initWithCoder:(CPCoder)coder
{
    self = [super initWithExpressionType:CPFunctionExpressionType];

    if (!self)
        return nil;

    [self _setMethod:[coder decodeObjectForKey:@"ODataMethod"] aggregatedKeyPath:[coder decodeObjectForKey:@"ODataKeyPath"]];

    return self;
}

- (void)encodeWithCoder:(CPCoder)coder
{
    if (_method)
        [coder encodeObject:_method forKey:@"ODataMethod"];

    if (_aggregatedKeyPath)
        [coder encodeObject:_aggregatedKeyPath forKey:@"ODataKeyPath"];
}

// Immutable, as expressions are.
- (id)copy
{
    return self;
}

- (CPString)function
{
    return @"these";
}

- (CPArray)arguments
{
    return [];
}

- (BOOL)isEqual:(id)other
{
    if (other === self)
        return YES;

    if (![other isKindOfClass:[ODataTheseExpression class]])
        return NO;

    return ([other method] == _method || !![[other method] isEqual:_method]) &&
           ([other aggregatedKeyPath] == _aggregatedKeyPath || !![[other aggregatedKeyPath] isEqual:_aggregatedKeyPath]);
}

- (CPString)description
{
    return _method ? [CPString stringWithFormat:@"$these.%@(%@)", _method, _aggregatedKeyPath] : @"$these.@count";
}

- (CPString)predicateFormat
{
    return [self description];
}

// The entity's objects in the object's context, aggregated.
- (id)expressionValueWithObject:(id)object context:(CPDictionary)context
{
    var managed = [object isKindOfClass:[CPManagedObject class]] ? object : nil;

    if (![managed managedObjectContext])
        return nil;

    var entity = [managed entity];

    while ([entity superentity])
        entity = [entity superentity];

    var fetch = [[CPFetchRequest alloc] init];

    [fetch setEntity:entity];

    var all = [[managed managedObjectContext] executeFetchRequest:fetch error:nil];

    if (!all)
        return nil;

    if (!_method)
        return [all count];

    var operators = { @"sum": @"@sum", @"average": @"@avg", @"min": @"@min", @"max": @"@max" },
        values = [];

    for (var i = 0; i < [all count]; i++)
    {
        var value = [all[i] valueForKeyPath:_aggregatedKeyPath];

        if (value != nil && value !== [CPNull null])
            values.push(value);
    }

    if (_method === @"countdistinct")
        return [[CPSet setWithArray:values] count];

    var operator = Object.prototype.hasOwnProperty.call(operators, _method) ? operators[_method] : nil;

    if (!operator || !values.length)
        return nil;  // an aggregate of none is null

    return [values valueForKeyPath:operator + @".self"];
}

@end

// A sort by any expression the store can write in $orderby: a function's
// result, a key path, lowercase:(...). In memory it compares the values
// the expression gives for the two objects.
@implementation ODataSortDescriptor : CPSortDescriptor
{
    CPExpression _expression @accessors(readonly, property=expression);
}

+ (id)sortDescriptorWithExpression:(CPExpression)expression ascending:(BOOL)ascending
{
    var d = [[self alloc] initWithKey:@"self" ascending:ascending];

    [d _setExpression:expression];

    return d;
}

// PORT only: what ODataKit sets through the instance variable.
- (void)_setExpression:(CPExpression)expression
{
    _expression = expression;
}

- (id)copy
{
    return self;
}

- (id)reversedSortDescriptor
{
    return [ODataSortDescriptor sortDescriptorWithExpression:_expression ascending:![self ascending]];
}

// PORT: Cappuccino's name for -compareObject:toObject:.
- (CPComparisonResult)compareObject:(id)a withObject:(id)b
{
    var x = [_expression expressionValueWithObject:a context:nil],
        y = [_expression expressionValueWithObject:b context:nil],
        result;

    if (x == y)
        result = CPOrderedSame;
    else if (x == nil)
        result = CPOrderedAscending;
    else if (y == nil)
        result = CPOrderedDescending;
    else
        result = [x compare:y];

    if (![self ascending])
        result = -result;

    return result;
}

- (CPString)description
{
    return [CPString stringWithFormat:@"(%@, %@)", _expression, [self ascending] ? @"ascending" : @"descending"];
}

@end
