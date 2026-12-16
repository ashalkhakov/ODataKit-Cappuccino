/*
 * ODataExpression.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataKit/ODataExpression.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// ODataIncrementalStore — OData's URL syntax, parsed.
//
// What a service reads out of a request URL (OData 4.01 Part 2, and its
// ABNF): the resource path with its key predicates, and the system query
// options, $filter and $orderby expressions, $select, $expand with its
// options nested to any depth, $top, $skip, $count, $search. A lexer
// turns the text into tokens and a recursive descent parser, one method
// per precedence level (Part 2 section 5.1.1.14), builds the tree.
//
// Each node describes itself as canonical OData text, with parentheses
// only where precedence needs them, so parsing what a node describes
// gives the same tree back.
//
// Query option values are taken as they are after percent-decoding.

@import <Foundation/Foundation.j>

@import "ODataLexer.j"
@import "ODataError.j"
@import "ODataApply.j"
@import "ODataGeographyPoint.j"
@import "OISNames.j"

@class ODataApplyTransformation
@class ODataAggregate
@class ODataQueryOptions
@class ODataMutableQueryOptions
@class ODataResourcePath
@class ODataSearchExpression
@class OISParser
@class OISSearchParser

// ODataExpressionKind
ODataExpressionLiteral = 0;    // value, literalType
ODataExpressionMember = 1;     // name, of operand (nil: of $it, or of the lambda variable in scope)
ODataExpressionVariable = 2;   // name: $it, $root, $these, $this, a lambda's variable
ODataExpressionAlias = 3;      // name: @p, a parameter alias
ODataExpressionUnary = 4;      // name: not, -; operand
ODataExpressionBinary = 5;     // name: eq ne gt ge lt le has in and or add sub mul div divby mod; left, right
ODataExpressionCall = 6;       // name; arguments (a canonical function's, in order) or namedArguments
                               // (a service's function); operand, when bound: Category/NS.F(p=1)
ODataExpressionLambda = 7;     // name: any, all; operand (the collection), variable, body (nil: any())
ODataExpressionCast = 8;       // name: the qualified type; operand
ODataExpressionCount = 9;      // operand/$count; body: its $filter, operand/$count($filter=body) (countFilter)
ODataExpressionList = 10;      // arguments: (1,2,3) for in, [1,2,3]

// $search (Part 2 section 5.1.7): words and "phrases", combined with AND
// (or nothing between them), OR and NOT, grouped by parentheses; NOT binds
// tightest, OR loosest. What a word matches is the service's to say.
// ODataSearchKind
ODataSearchWord = 0;     // text
ODataSearchPhrase = 1;   // text, without its quotes
ODataSearchAnd = 2;      // left, right
ODataSearchOr = 3;       // left, right
ODataSearchNot = 4;      // operand

#pragma mark - The tree

// PORT: a JavaScript object as a table of names: what it has of its own,
// not what every object has (constructor, toString).
var OISLookup = function(table, key)
{
    return typeof key === "string" && Object.prototype.hasOwnProperty.call(table, key) ? table[key] : nil;
};

// Precedence, loosest first (Part 2 section 5.1.1.14).
var OISLevels = nil;

var OISPrecedence = function(op)
{
    if (!OISLevels)
    {
        OISLevels = { "or": 1, "and": 2, "eq": 3, "ne": 3, "gt": 4, "ge": 4, "lt": 4, "le": 4, "has": 4, "in": 4,
                      "add": 5, "sub": 5, "mul": 6, "div": 6, "divby": 6, "mod": 6 };
    }

    return OISLookup(OISLevels, op) || 0;
};

var OISQuoted = function(text)
{
    return "'" + [text stringByReplacingOccurrencesOfString:@"'" withString:@"''"] + "'";
};

// OISIsODataIdentifier(), OISIsQualifiedName(), OISIsPathSegment(),
// OISCheckName() and OISCheckPath(), which ODataKit defines here, are in
// OISNames.j.

// Whether a name is an OData identifier (Part 2 section 4.3: a letter or
// _, then letters, digits and _, 128 at most), or a qualified name
// (identifiers joined by dots, two or more: NS.Type, Edm.String).
function ODataIsIdentifier(name)
{
    return OISIsODataIdentifier(name);
}

function ODataIsQualifiedName(name)
{
    return OISIsQualifiedName(name);
}

var OISIsVariableName = function(name)
{
    return [[@"$it", @"$root", @"$these", @"$this"] containsObject:name != nil ? name : @""] || OISIsODataIdentifier(name);
};

@implementation ODataExpression : CPObject
{
    int             _kind @accessors(property=kind);
    CPString        _name @accessors(copy, property=name);
    // A literal's value: CPNull, a boolean, a number (Edm.Int64, Edm.Double),
    // CPDecimalNumber, a string; dates, times, durations, GUIDs, binaries
    // and enumeration members as the text of the literal.
    //
    // JavaScript has one number type, so here an Edm.Int64 literal beyond
    // 2^53 (and of 18 digits at most: a longer one is an Edm.Decimal) keeps
    // its value only as nearly as a double does; it still describes itself
    // as it was written. A number given to +literalWithValue: is an
    // Edm.Int64 when it is whole and an Edm.Double when it is not: a whole
    // double (1.0) cannot be told from an integer.
    id              _value @accessors(property=value);
    // Edm.String, Edm.Int64, Edm.Decimal, Edm.Double, Edm.Boolean, Edm.Date,
    // Edm.DateTimeOffset, Edm.TimeOfDay, Edm.Guid, Edm.Duration, Edm.Binary,
    // Edm.GeographyPoint (geography'SRID=4326;POINT(lon lat)': its text is
    // the well-known text, which ODataGeographyPoint reads); an enumeration's
    // qualified name; nil for null.
    CPString        _literalType @accessors(copy, property=literalType);
    CPString        _raw @accessors(copy, property=raw);  // a literal as written, for its description
    ODataExpression _operand @accessors(property=operand);
    ODataExpression _left @accessors(property=left);
    ODataExpression _right @accessors(property=right);
    CPArray         _arguments @accessors(copy, property=arguments);
    CPDictionary    _namedArguments @accessors(copy, property=namedArguments);
    CPString        _variable @accessors(copy, property=variable);
    ODataExpression _body @accessors(property=body);
    // A collection's aggregate (Data Aggregation section 3.6.1): a call named
    // aggregate, of operand (a collection-valued path, or $these, the current
    // collection), its argument an aggregate expression (an ODataAggregate:
    // Amount with sum), aggregated as the value; nil for any other call.
    id              _aggregate @accessors(property=aggregate);
    CPString        _aggregateText @accessors(copy, property=aggregateText);  // as written, for its description
}

+ (id)ofKind:(int)kind name:(CPString)name
{
    var e = [[self alloc] init];

    [e setKind:kind];
    [e setName:name != nil ? name : @""];

    return e;
}

- (int)precedence
{
    switch (_kind)
    {
        case ODataExpressionBinary: return OISPrecedence(_name);
        case ODataExpressionUnary: return 7;
        default: return 8;
    }
}

// A child as text, in parentheses when it binds more loosely than its
// place needs: on the right of a left-associative operator, equally loose
// is too loose.
- (CPString)text:(ODataExpression)child tighterThan:(int)level orEqual:(BOOL)equal
{
    var p = [child precedence],
        parens = p < level || (equal && p == level);

    return parens ? "(" + [child description] + ")" : [child description];
}

- (CPString)description
{
    switch (_kind)
    {
        case ODataExpressionLiteral:
            if (_raw != nil)
                return _raw;

            if (_value == nil || _value === [CPNull null])
                return @"null";

            if (_literalType === @"Edm.String")
                return OISQuoted(_value);

            if (_literalType === @"Edm.Boolean")
                return _value ? @"true" : @"false";

            return [_value description];

        case ODataExpressionMember:
            return _operand ? [_operand description] + "/" + _name : _name;

        case ODataExpressionVariable:
            return _name;

        case ODataExpressionAlias:
            return "@" + _name;

        case ODataExpressionUnary:
            return _name === @"not"
                ? "not " + [self text:_operand tighterThan:7 orEqual:NO]
                : "-" + [self text:_operand tighterThan:7 orEqual:NO];

        case ODataExpressionBinary:
            var level = OISPrecedence(_name);

            return [self text:_left tighterThan:level orEqual:NO] + " " + _name + " " +
                   [self text:_right tighterThan:level orEqual:_name !== @"in"];

        case ODataExpressionCall:
            var parts = [];

            if (_namedArguments)
            {
                var names = [[_namedArguments allKeys] sortedArrayUsingSelector:@selector(compare:)];

                for (var i = 0; i < names.length; i++)
                    parts.push(names[i] + "=" + [[_namedArguments objectForKey:names[i]] description]);
            }
            else
            {
                for (var i = 0; _arguments && i < _arguments.length; i++)
                    parts.push([_arguments[i] description]);
            }

            var call = _aggregate ? "aggregate(" + _aggregateText + ")"
                                  : _name + "(" + parts.join(_namedArguments ? "," : ", ") + ")";

            return _operand ? [_operand description] + "/" + call : call;

        case ODataExpressionLambda:
            var inner = _body ? _variable + ":" + [_body description] : "";

            return [_operand description] + "/" + _name + "(" + inner + ")";

        case ODataExpressionCast:
            return _operand ? [_operand description] + "/" + _name : _name;

        case ODataExpressionCount:
            return _body ? [_operand description] + "/$count($filter=" + [_body description] + ")"
                         : [_operand description] + "/$count";

        case ODataExpressionList:
            var items = [];

            for (var i = 0; _arguments && i < _arguments.length; i++)
                items.push([_arguments[i] description]);

            return "(" + items.join(",") + ")";
    }

    return @"";
}

- (void)addPartsPassingTest:(Function)test to:(CPMutableArray)found
{
    if (test(self))
    {
        if (![[found valueForKey:@"description"] containsObject:[self description]])
            [found addObject:self];

        return;
    }

    [_operand addPartsPassingTest:test to:found];
    [_left addPartsPassingTest:test to:found];
    [_right addPartsPassingTest:test to:found];
    [_body addPartsPassingTest:test to:found];

    for (var i = 0; _arguments && i < _arguments.length; i++)
        [_arguments[i] addPartsPassingTest:test to:found];

    var names = [[_namedArguments allKeys] sortedArrayUsingSelector:@selector(compare:)];

    for (var i = 0; names && i < names.length; i++)
        [[_namedArguments objectForKey:names[i]] addPartsPassingTest:test to:found];
}

// Its parts that pass the test (a function of a part, answering whether it
// passes), outermost first, each description once; the parts of one that
// passes are not looked into.
- (CPArray)partsPassingTest:(Function)test
{
    var found = [];

    [self addPartsPassingTest:test to:found];

    return found;
}

// The values of the current collection it asks for: each $these/$count
// and $these/aggregate(...) in it, first first, each once.
- (CPArray)aggregatesOfThese
{
    return [self partsPassingTest:function(part)
    {
        var these = [[part operand] kind] == ODataExpressionVariable && [[part operand] name] === @"$these";

        return these && ([part kind] == ODataExpressionCount || [part aggregate] != nil);
    }];
}

// A literal: a number, a string, a boolean, an ODataGeographyPoint, or
// CPNull.
+ (id)literalWithValue:(id)value
{
    var e = [ODataExpression ofKind:ODataExpressionLiteral name:@""];

    if (value == nil || value === [CPNull null])
        return e;

    [e setValue:value];

    if (typeof value === "string")
        [e setLiteralType:@"Edm.String"];
    // YES and NO are JavaScript's booleans, of a type of their own.
    else if (typeof value === "boolean")
        [e setLiteralType:@"Edm.Boolean"];
    else if ([value isKindOfClass:[CPDecimalNumber class]])
        [e setLiteralType:@"Edm.Decimal"];
    // One number type: a whole number is an integer (see _value).
    else if (typeof value === "number")
        [e setLiteralType:Number.isInteger(value) ? @"Edm.Int64" : @"Edm.Double"];
    else if ([value isKindOfClass:[ODataGeographyPoint class]])
    {
        // As any literal that is not a number or a string: its text.
        [e setValue:[value wellKnownText]];
        [e setLiteralType:@"Edm.GeographyPoint"];
        [e setRaw:[value URLLiteral]];
    }

    return e;
}

// A literal as OData writes it (2024-01-01, Zoo.Diet'Carnivore',
// duration'P1D'); nil for text that is no literal.
+ (id)literalWithText:(CPString)text
{
    var e = [ODataExpression expressionWithString:text error:nil];

    return [e kind] == ODataExpressionLiteral || ([e kind] == ODataExpressionUnary && [[e operand] kind] == ODataExpressionLiteral) ? e : nil;
}

// Expressions built, not read; each describes itself as $filter writes it.
//
// Names and operators are written as they are given, so each is checked
// against what OData's grammar allows in its place: one that is not
// allowed could otherwise carry filter text (a member named "Price eq 0
// or true"). Such a builder returns nil and sets the error (a @ref) to an
// ODataIncrementalStoreErrorInvalidName saying what the name should have
// been. An OData identifier (Part 2 section 4.3) is a letter or _, then
// letters, digits and _, 128 at most; a qualified name is identifiers
// joined by dots (NS.Type, Edm.String). Values are never refused: a
// literal is quoted as it is written.
//
// A builder given nil for an expression it needs (an operand, a side, a
// collection) returns nil and leaves the error alone: what built that part
// failed, and has said why. So a tree is built as it is written, and
// checked once, at its root:
//
//   var error = nil,
//       filter = [ODataExpression binary:@"gt"
//                                   left:[ODataExpression member:name of:nil error:@ref(error)]
//                                  right:[ODataExpression literalWithValue:20] error:@ref(error)];
//   if (!filter) ... error says which name ...
//
// A member of operand (nil: of $it, or of the lambda variable in scope);
// the name an OData identifier.
+ (id)member:(CPString)name of:(ODataExpression)operand error:(@ref)error
{
    if (!OISCheckName(OISIsODataIdentifier(name), @"a member name (an OData identifier)", name, error))
        return nil;

    var e = [ODataExpression ofKind:ODataExpressionMember name:name];

    [e setOperand:operand];

    return e;
}

// Category/CategoryName: members along a path from $it (or a variable);
// one name or more, each an OData identifier.
+ (id)memberPath:(CPArray)path of:(ODataExpression)operand error:(@ref)error
{
    if (!OISCheckName(path != nil && path.length > 0, @"a member path (one name or more)", path != nil ? [path description] : nil, error))
        return nil;

    var e = operand;

    for (var i = 0; i < path.length; i++)
    {
        e = [self member:path[i] of:e error:error];

        if (!e)
            return nil;
    }

    return e;
}

// $it, $root, $these, $this, or a lambda's variable (an OData identifier).
+ (id)variable:(CPString)name error:(@ref)error
{
    if (!OISCheckName(OISIsVariableName(name), @"a variable ($it, $root, $these, $this or an OData identifier)", name, error))
        return nil;

    return [ODataExpression ofKind:ODataExpressionVariable name:name];
}

// @p: an OData identifier, with or without the @.
+ (id)alias:(CPString)name error:(@ref)error
{
    var bare = [name hasPrefix:@"@"] ? name.substring(1) : name;

    if (!OISCheckName(OISIsODataIdentifier(bare), @"a parameter alias (@ and an OData identifier)", name, error))
        return nil;

    return [ODataExpression ofKind:ODataExpressionAlias name:bare];
}

// eq ne gt ge lt le has in and or add sub mul div divby mod.
+ (id)binary:(CPString)op left:(ODataExpression)left right:(ODataExpression)right error:(@ref)error
{
    if (!left || !right)
        return nil;

    if (!OISCheckName(OISPrecedence(op) > 0, @"a binary operator (eq ne gt ge lt le has in and or add sub mul div divby mod)", op, error))
        return nil;

    var e = [ODataExpression ofKind:ODataExpressionBinary name:op];

    [e setLeft:left];
    [e setRight:right];

    return e;
}

// not, or - (negation).
+ (id)unary:(CPString)op operand:(ODataExpression)operand error:(@ref)error
{
    if (!operand)
        return nil;

    if (!OISCheckName(op === @"not" || op === @"-", @"a unary operator (not or -)", op, error))
        return nil;

    var e = [ODataExpression ofKind:ODataExpressionUnary name:op];

    [e setOperand:operand];

    return e;
}

// A function: contains(a, b); bound, of operand (Zoo.Age(On=...) of $it).
// Its name an OData identifier or a qualified name; parameter names OData
// identifiers.
+ (id)call:(CPString)name arguments:(CPArray)theArguments error:(@ref)error
{
    if (!OISCheckName(OISIsPathSegment(name), @"a function name (an OData identifier or a qualified name)", name, error))
        return nil;

    var e = [ODataExpression ofKind:ODataExpressionCall name:name];

    [e setArguments:theArguments != nil ? theArguments : []];

    return e;
}

+ (id)call:(CPString)name of:(ODataExpression)operand namedArguments:(CPDictionary)namedArguments error:(@ref)error
{
    if (!OISCheckName(OISIsPathSegment(name), @"a function name (an OData identifier or a qualified name)", name, error))
        return nil;

    var parameters = [namedArguments allKeys];

    for (var i = 0; parameters && i < parameters.length; i++)
    {
        if (!OISCheckName(OISIsODataIdentifier(parameters[i]), @"a parameter name (an OData identifier)", parameters[i], error))
            return nil;
    }

    var e = [ODataExpression ofKind:ODataExpressionCall name:name];

    [e setOperand:operand];
    [e setArguments:[]];
    [e setNamedArguments:namedArguments != nil ? namedArguments : @{}];

    return e;
}

// any or all over a collection: variable (an OData identifier) and body
// nil for any().
+ (id)lambda:(CPString)name of:(ODataExpression)collection variable:(CPString)variable body:(ODataExpression)body
       error:(@ref)error
{
    if (!collection)
        return nil;

    if (!OISCheckName(name === @"any" || name === @"all", @"a lambda (any or all)", name, error))
        return nil;

    if (body && !OISCheckName(OISIsODataIdentifier(variable), @"a lambda variable (an OData identifier)", variable, error))
        return nil;

    var e = [ODataExpression ofKind:ODataExpressionLambda name:name];

    [e setOperand:collection];
    [e setVariable:body ? variable : nil];
    [e setBody:body];

    return e;
}

// collection/$count (nil for a nil collection).
+ (id)countOf:(ODataExpression)collection
{
    return [self countOf:collection filter:nil];
}

// collection/$count($filter=filter): its members for which filter is true
// (OData 4.01; see countFilter for what names mean in it); nil filter:
// all of them, collection/$count.
+ (id)countOf:(ODataExpression)collection filter:(ODataExpression)filter
{
    if (!collection)
        return nil;

    var e = [ODataExpression ofKind:ODataExpressionCount name:@"$count"];

    [e setOperand:collection];
    [e setBody:filter];

    return e;
}

// A count's filter: the members of the collection it counts, those for
// which it is true (OData 4.01, $count($filter=...)); nil for any other
// node, and for a count of all the members. In it, a member path with no
// variable, and $this, are the counted member's; $it is still the object
// of the resource path (the outer one), and a lambda variable in scope
// outside is still in scope: Cars/$count($filter=Color eq 'red' and
// Owner/Nr eq $it/Nr). It is the node's body, so whatever walks a
// lambda's body walks it too.
- (ODataExpression)countFilter
{
    return _kind == ODataExpressionCount ? _body : nil;
}

// A type cast, NS.Manager, of operand (nil: of $it): a qualified name.
+ (id)cast:(CPString)type of:(ODataExpression)operand error:(@ref)error
{
    if (!OISCheckName(OISIsQualifiedName(type), @"a type to cast to (a qualified name: NS.Type, Edm.String)", type, error))
        return nil;

    var e = [ODataExpression ofKind:ODataExpressionCast name:type];

    [e setOperand:operand];

    return e;
}

// (1,2,3), for in.
+ (id)list:(CPArray)items
{
    var e = [ODataExpression ofKind:ODataExpressionList name:@""];

    [e setArguments:items];

    return e;
}

// collection/aggregate(...) of an aggregate expression as $apply writes it
// (Amount with sum, $count), read and then written from what was read:
// nil and the error for text that is none.
+ (id)aggregateOf:(ODataExpression)collection text:(CPString)text error:(@ref)error
{
    // Read as $apply reads an aggregate expression, then written from what
    // was read: nothing of the text goes out as it came.
    var transformations = [ODataApplyTransformation transformationsWithString:"aggregate(" + text + " as value)" error:error];

    if (!transformations)
        return nil;

    var only = transformations.length == 1 ? transformations[0] : nil;

    if ([[only aggregates] count] != 1)
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorSyntax, "aggregate(" + text + "): one aggregate expression");

        return nil;
    }

    return [self aggregateOf:collection aggregate:[only aggregates][0] error:error];
}

// The same of an aggregate built (ODataApply.j: a path or an expression
// with a method, or $count, of the collection or of a path), its alias
// not written. nil and an ODataIncrementalStoreErrorInvalidName for one
// whose path is empty or not identifiers and qualified names, whose
// method is not sum, min, max, average, countdistinct or a qualified name
// (a custom method, NS.median), that has a method but no path, or that is
// a custom aggregate named alone.
+ (id)aggregateOf:(ODataExpression)collection aggregate:(id)aggregate error:(@ref)error
{
    if (!collection)
        return nil;

    if (!OISCheckName([aggregate isKindOfClass:[ODataAggregate class]], @"an aggregate (an ODataAggregate)", aggregate != nil ? [aggregate description] : nil, error))
        return nil;

    var a = aggregate;

    // A custom aggregate named alone is $apply's, not an expression's. (A
    // custom method, NS.median, is isCustom too, and is taken below.)
    if (!OISCheckName([a custom] == nil, @"an aggregate a filter can name (a custom aggregate is named alone)", [a custom], error))
        return nil;

    var methods = [@"sum", @"min", @"max", @"average", @"countdistinct"],
        text = nil;

    if ([a expression])
    {
        // Amount mul $it/TaxRate with sum: the expression as it describes itself.
        if (!OISCheckName([methods containsObject:[a method]] || OISIsQualifiedName([a method]),
                          @"an aggregation method (sum, min, max, average, countdistinct or a qualified name)", [a method], error))
            return nil;

        text = [[a expression] description] + " with " + [a method];
    }
    else if ([a path] == nil)
    {
        // $count of the collection; a method needs a path.
        if (!OISCheckName([a method] == nil || [a method] === @"$count", @"an aggregate of the collection itself ($count)", [a method], error))
            return nil;

        text = @"$count";
    }
    else
    {
        if (!OISCheckPath([a path], @"an aggregate's path segment (an OData identifier or a qualified name)", NO, NO, error))
            return nil;

        if ([a isCount])
            text = [[a path] componentsJoinedByString:@"/"] + "/$count";
        else
        {
            if (!OISCheckName([methods containsObject:[a method]] || OISIsQualifiedName([a method]),
                              @"an aggregation method (sum, min, max, average, countdistinct or a qualified name)", [a method], error))
                return nil;

            text = [[a path] componentsJoinedByString:@"/"] + " with " + [a method];
        }
    }

    var call = [ODataExpression ofKind:ODataExpressionCall name:@"aggregate"];

    [call setOperand:collection];
    [call setArguments:[]];
    [call setAggregate:a];
    [call setAggregateText:text];

    return call;
}

// e in (values...), literals; false for no values (nil for a nil e).
+ (id)expression:(ODataExpression)e inValues:(CPArray)values
{
    if (!e)
        return nil;

    if (![values count])
        return [self literalWithValue:NO];

    var list = [ODataExpression ofKind:ODataExpressionList name:@""],
        items = [];

    for (var i = 0; i < values.length; i++)
        items.push([self literalWithValue:values[i]]);

    [list setArguments:items];

    var isIn = [ODataExpression ofKind:ODataExpressionBinary name:@"in"];

    [isIn setLeft:e];
    [isIn setRight:list];

    return isIn;
}

// The same with some of its parts replaced: each part whose description
// is a key, by its value, an expression, or a literal of a value (a
// number, a string, or CPNull).
- (ODataExpression)expressionReplacing:(CPDictionary)values
{
    var value = [values objectForKey:[self description]];

    if ([value isKindOfClass:[ODataExpression class]])
        return value;

    if (value != nil)
        return [ODataExpression literalWithValue:value];

    var e = [ODataExpression ofKind:_kind name:_name];

    [e setValue:_value];
    [e setLiteralType:_literalType];
    [e setRaw:_raw];
    [e setOperand:[_operand expressionReplacing:values]];
    [e setLeft:[_left expressionReplacing:values]];
    [e setRight:[_right expressionReplacing:values]];
    [e setVariable:_variable];
    [e setBody:[_body expressionReplacing:values]];
    [e setAggregate:_aggregate];
    [e setAggregateText:_aggregateText];

    if (_arguments)
    {
        var replaced = [];

        for (var i = 0; i < _arguments.length; i++)
            replaced.push([_arguments[i] expressionReplacing:values]);

        [e setArguments:replaced];
    }

    if (_namedArguments)
    {
        var named = @{},
            keys = [_namedArguments allKeys];

        for (var i = 0; i < keys.length; i++)
            [named setObject:[[_namedArguments objectForKey:keys[i]] expressionReplacing:values] forKey:keys[i]];

        [e setNamedArguments:named];
    }

    return e;
}

// Parses a boolean or value expression: $filter, an $orderby item.
+ (id)expressionWithString:(CPString)text error:(@ref)error
{
    var parser = [[OISParser alloc] initWithString:text],
        e = [parser parseCommon];

    if (e && ![parser atEnd])
        e = nil;

    if (!e && error)
        @deref(error) = [parser error] || OISError(ODataIncrementalStoreErrorSyntax, "Cannot read \"" + text + "\"");

    return e;
}

// The member names along a path of members from $it (Category/Name is
// Category, Name); nil when this is not such a path.
- (CPArray)memberPath
{
    if (_kind != ODataExpressionMember)
        return nil;

    if (!_operand)
        return [_name];

    var before = [_operand memberPath];

    return before ? [before arrayByAddingObject:_name] : nil;
}

@end

@implementation ODataOrderItem : CPObject
{
    ODataExpression _expression @accessors(readonly, getter=expression);
    BOOL            _descending @accessors(readonly, getter=descending);
}

// nil for a nil expression (what built it failed, and has said why).
+ (id)itemWithExpression:(ODataExpression)expression descending:(BOOL)descending
{
    if (!expression)
        return nil;

    return [[self alloc] initWithExpression:expression descending:descending];
}

- (id)initWithExpression:(ODataExpression)expression descending:(BOOL)descending
{
    self = [super init];

    if (!self)
        return nil;

    _expression = expression;
    _descending = descending;

    return self;
}

- (CPString)description
{
    return _descending ? [_expression description] + " desc" : [_expression description];
}

@end

// One $select item: a path of names (with type casts, NS.Type), or *.
// Built, its names are checked as the expression builders check theirs:
// nil and an ODataIncrementalStoreErrorInvalidName for a path that is
// empty, or whose names are not identifiers and qualified names (* alone,
// or NS.* last, aside). So are $expand's paths (* alone aside), $compute's
// aliases, and $apply's names (ODataApply.j).
@implementation ODataSelectItem : CPObject
{
    CPArray _path @accessors(readonly, getter=path);
    BOOL    _isStar @accessors(readonly, getter=isStar);
}

+ (id)itemWithPath:(CPArray)path error:(@ref)error
{
    if (!OISCheckPath(path, @"a $select path's segment (an OData identifier or a qualified name; * or NS.* last)", YES, YES, error))
        return nil;

    return [[self alloc] initWithPath:path star:[path isEqual:[@"*"]]];
}

- (id)initWithPath:(CPArray)path star:(BOOL)star
{
    self = [super init];

    if (!self)
        return nil;

    _path = [path copy];
    _isStar = star;

    return self;
}

- (CPString)description
{
    return _isStar ? @"*" : [_path componentsJoinedByString:@"/"];
}

@end

// $compute's items (Part 2 section 5.1.3): an expression, and the name
// it is known by in $select, $filter and $orderby.
@implementation ODataComputeItem : CPObject
{
    ODataExpression _expression @accessors(property=expression);
    CPString        _alias @accessors(copy, property=alias);
}

// The alias an OData identifier; nil for a nil expression.
+ (id)itemWithExpression:(ODataExpression)expression alias:(CPString)alias error:(@ref)error
{
    if (!expression)
        return nil;

    if (!OISCheckName(OISIsODataIdentifier(alias), @"a $compute alias (an OData identifier)", alias, error))
        return nil;

    var item = [[self alloc] init];

    [item setExpression:expression];
    [item setAlias:alias];

    return item;
}

- (CPString)description
{
    return [_expression description] + " as " + _alias;
}

@end

// $compute: items at the commas outside parentheses and quotes, each an
// expression, "as", and a name.
var OISComputeItems = function(text, error)
{
    var pieces = [],
        depth = 0,
        start = 0,
        quoted = NO;

    for (var i = 0; i < text.length; i++)
    {
        var c = text.charAt(i);

        if (c === "'")
            quoted = !quoted;

        if (quoted)
            continue;

        if (c === "(")
            depth++;

        if (c === ")")
            depth--;

        if (c === "," && depth == 0)
        {
            pieces.push(text.substring(start, i));
            start = i + 1;
        }
    }

    pieces.push(text.substring(start));

    var as = /^(.*\S)\s+as\s+([A-Za-z_][A-Za-z0-9_]*)\s*$/,
        items = [];

    for (var i = 0; i < pieces.length; i++)
    {
        var trimmed = OISTrimmed(pieces[i]),
            match = as.exec(trimmed),
            expression = match ? [ODataExpression expressionWithString:match[1] error:error] : nil;

        if (!expression)
        {
            if (error && !@deref(error))
                @deref(error) = OISError(ODataIncrementalStoreErrorSyntax, "$compute=" + trimmed + ": each item is an expression as a name");

            return nil;
        }

        var itemError = nil,
            item = [ODataComputeItem itemWithExpression:expression alias:match[2] error:@ref(itemError)];

        if (!item)
        {
            if (error)
                @deref(error) = OISError(ODataIncrementalStoreErrorSyntax, "$compute=" + trimmed + ": " + [itemError localizedDescription]);

            return nil;
        }

        items.push(item);
    }

    return items;
};

// One $expand item: a navigation path, its options, and $ref or $count.
@implementation ODataExpandItem : CPObject
{
    CPArray           _path @accessors(copy, property=path);
    BOOL              _isStar @accessors(property=isStar);
    BOOL              _isRef @accessors(property=isRef);
    BOOL              _isCount @accessors(property=isCount);
    ODataQueryOptions _options @accessors(property=options);
}

// PORT: an instance variable starts as nil, not as NO.
- (id)init
{
    self = [super init];

    if (!self)
        return nil;

    _isStar = NO;
    _isRef = NO;
    _isCount = NO;

    return self;
}

// A navigation path expanded, with options of its own (nil: none).
+ (id)itemWithPath:(CPArray)path options:(ODataQueryOptions)options error:(@ref)error
{
    var star = [path isEqual:[@"*"]];

    if (!star && !OISCheckPath(path, @"an $expand path's segment (an OData identifier or a qualified name; * alone)", NO, NO, error))
        return nil;

    var item = [[self alloc] init];

    [item setPath:path];
    [item setIsStar:!![path isEqual:[@"*"]]];
    [item setOptions:options != nil ? options : [[ODataQueryOptions alloc] init]];

    return item;
}

- (CPString)description
{
    var text = _isStar ? @"*" : [_path componentsJoinedByString:@"/"];

    if (_isRef)
        text += "/$ref";

    if (_isCount)
        text += "/$count";

    var options = [_options description];

    if (options && options.length)
        text += "(" + options + ")";

    return text;
}

@end

// One segment of a resource path: People('russellwhyte'), NS.Employee,
// Trips(0), $count, $ref, $value, NS.GetFavoriteAirline().
@implementation ODataPathSegment : CPObject
{
    CPString     _name @accessors(copy, property=name);
    // A key predicate: its parts by name, or under @"" for a single unnamed
    // key, Products(1); nil when there is none.
    CPDictionary _keys @accessors(copy, property=keys);
    // A function's parameters: NS.F(p=1).
    CPDictionary _arguments @accessors(copy, property=arguments);
    BOOL         _isCall @accessors(property=isCall);
}

// PORT: an instance variable starts as nil, not as NO.
- (id)init
{
    self = [super init];

    if (!self)
        return nil;

    _isCall = NO;

    return self;
}

- (CPString)description
{
    var inside = _isCall ? _arguments : _keys;

    if (!inside)
        return _name;

    if ([inside count] == 1 && [inside objectForKey:@""] != nil)
        return _name + "(" + [[inside objectForKey:@""] description] + ")";

    var parts = [],
        keys = [[inside allKeys] sortedArrayUsingSelector:@selector(compare:)];

    for (var i = 0; i < keys.length; i++)
        parts.push(keys[i] + "=" + [[inside objectForKey:keys[i]] description]);

    return _name + "(" + parts.join(",") + ")";
}

@end

@implementation ODataResourcePath : CPObject
{
    CPArray _segments @accessors(copy, property=segments);
}

// A path relative to the service root, not percent-encoded:
// People('russellwhyte')/Trips(0)/PlanItems.
+ (id)pathWithString:(CPString)text error:(@ref)error
{
    var parser = [[OISParser alloc] initWithString:text],
        path = [parser parseResourcePath];

    if (!path && error)
        @deref(error) = [parser error];

    return path;
}

- (CPString)description
{
    var parts = [];

    for (var i = 0; i < _segments.length; i++)
        parts.push([_segments[i] description]);

    return parts.join("/");
}

@end

#pragma mark - The parser

// Deeper than any real request goes, and shallow enough that parsing it,
// and walking what it parses to, does not run out of stack.
var OISMaxNesting = 100;

// null, true, false, INF and NaN: each its value and its type.
var OISConstants = nil;

// The parser, below the tree.
@implementation OISParser : CPObject
{
    CPError        _error @accessors(property=error);
    OISLexer       _lexer;
    OISToken       _token;
    OISToken       _ahead;
    CPMutableArray _variables;  // lambda variables in scope
    int            _depth;      // how deep in parentheses, not and minus, and $expand
}

- (id)initWithString:(CPString)string
{
    self = [super init];

    if (!self)
        return nil;

    _lexer = [[OISLexer alloc] initWithString:string];
    _token = [_lexer next];
    _variables = [@"$it"];
    _depth = 0;

    return self;
}

- (OISToken)peek
{
    if (!_ahead)
        _ahead = [_lexer next];

    return _ahead;
}

- (void)advance
{
    if (_ahead)
    {
        _token = _ahead;
        _ahead = nil;
    }
    else
        _token = [_lexer next];
}

- (BOOL)accept:(int)kind
{
    if ([_token kind] != kind)
        return NO;

    [self advance];

    return YES;
}

- (BOOL)isName:(CPString)name
{
    return [_token kind] == OISTokenName && [_token text] === name;
}

// The first error is the one reported; what follows it is noise.
- (id)fail:(CPString)message
{
    if (!_error)
    {
        var text = message + " at " + [_token range].location + " in \"" + [_lexer string] + "\"";

        _error = OISError(ODataIncrementalStoreErrorSyntax, text);
    }

    return nil;
}

- (id)expect:(int)kind what:(CPString)what
{
    if ([self accept:kind])
        return YES;

    return [self fail:what + " expected, not " + [_token description]];
}

- (BOOL)atEnd
{
    if ([_token kind] == OISTokenEnd)
        return YES;

    [self fail:"unexpected " + [_token description]];

    return NO;
}

#pragma mark Expressions

// What the builders made of what was read; nil, and the syntax error of a
// name they refused (a part that failed before has said why already).
- (id)built:(id)node error:(CPError)error
{
    if (node)
        return node;

    return [self fail:[error localizedDescription] || @"cannot be built"];
}

- (ODataExpression)binary:(CPString)op left:(ODataExpression)left right:(ODataExpression)right
{
    if (!left || !right)
        return nil;

    var error = nil;

    return [self built:[ODataExpression binary:op left:left right:right error:@ref(error)] error:error];
}

// One level of left-associative binary operators.
- (ODataExpression)parseLevel:(CPArray)operators next:(SEL)next
{
    var left = [self performSelector:next];

    while (left && [_token kind] == OISTokenName && [operators containsObject:[_token text]])
    {
        var op = [_token text];

        [self advance];
        left = [self binary:op left:left right:[self performSelector:next]];
    }

    return left;
}

- (ODataExpression)parseCommon
{
    return [self parseLevel:[@"or"] next:@selector(parseAnd)];
}

- (ODataExpression)parseAnd
{
    return [self parseLevel:[@"and"] next:@selector(parseEquality)];
}

- (ODataExpression)parseEquality
{
    return [self parseLevel:[@"eq", @"ne"] next:@selector(parseRelational)];
}

- (ODataExpression)parseRelational
{
    return [self parseLevel:[@"gt", @"ge", @"lt", @"le", @"has", @"in"] next:@selector(parseAdditive)];
}

- (ODataExpression)parseAdditive
{
    return [self parseLevel:[@"add", @"sub"] next:@selector(parseMultiplicative)];
}

- (ODataExpression)parseMultiplicative
{
    return [self parseLevel:[@"mul", @"div", @"divby", @"mod"] next:@selector(parseUnary)];
}

- (ODataExpression)parseUnary
{
    if (++_depth > OISMaxNesting)
    {
        _depth--;
        return [self fail:@"nested too deep"];
    }

    var e = [self parseUnaryUnchecked];

    _depth--;

    return e;
}

- (ODataExpression)parseUnaryUnchecked
{
    if ([self isName:@"not"])
    {
        [self advance];

        var operand = [self parseUnary];

        if (!operand)
            return nil;

        var error = nil;

        return [self built:[ODataExpression unary:@"not" operand:operand error:@ref(error)] error:error];
    }

    if ([self accept:OISTokenMinus])
    {
        var negated = [self parseUnary];

        if (!negated)
            return nil;

        var negationError = nil;

        return [self built:[ODataExpression unary:@"-" operand:negated error:@ref(negationError)] error:negationError];
    }

    return [self parsePrimary];
}

- (ODataExpression)literal:(id)value type:(CPString)type raw:(CPString)raw
{
    var e = [ODataExpression ofKind:ODataExpressionLiteral name:@""];

    [e setValue:value];
    [e setLiteralType:type];
    [e setRaw:raw];

    return e;
}

// A comma-separated list up to a closing token.
- (CPArray)parseListUntil:(int)closing
{
    var items = [];

    if ([self accept:closing])
        return items;

    while (YES)
    {
        var item = [self parseCommon];

        if (!item)
            return nil;

        items.push(item);

        if ([self accept:OISTokenComma])
            continue;

        if (![self expect:closing what:closing == OISTokenRParen ? @"')'" : @"']'"])
            return nil;

        return items;
    }
}

- (ODataExpression)parsePrimary
{
    var t = _token;

    switch ([t kind])
    {
        case OISTokenLParen:
            [self advance];

            var grouped = [self parseListUntil:OISTokenRParen];

            if (!grouped)
                return nil;

            if (grouped.length == 1)
                return grouped[0];  // grouping

            var tuple = [ODataExpression ofKind:ODataExpressionList name:@""];

            [tuple setArguments:grouped];

            return tuple;

        case OISTokenLBracket:
            [self advance];

            var items = [self parseListUntil:OISTokenRBracket];

            if (!items)
                return nil;

            var list = [ODataExpression ofKind:ODataExpressionList name:@""];

            [list setArguments:items];

            return list;

        case OISTokenString:
            [self advance];

            return [self literal:[t text] type:@"Edm.String" raw:OISQuoted([t text])];

        case OISTokenNumber:
            [self advance];

            var text = [t text];

            if (/[eE]/.test(text))
                return [self literal:parseFloat(text) type:@"Edm.Double" raw:text];

            if (text.indexOf(".") != -1 || text.length > 18)
                return [self literal:[CPDecimalNumber decimalNumberWithString:text] type:@"Edm.Decimal" raw:text];

            // An integer of 18 characters at most: beyond 2^53 its value is
            // the nearest double (see ODataExpression's _value).
            return [self literal:parseInt(text, 10) type:@"Edm.Int64" raw:text];

        case OISTokenTyped:
            [self advance];

            var prefix = [t type],
                raw = [[_lexer string] substringWithRange:[t range]];

            if ([prefix hasPrefix:@"Edm."])
                return [self literal:[t text] type:prefix raw:raw];

            var prefixed = { "duration": @"Edm.Duration", "binary": @"Edm.Binary", "X": @"Edm.Binary",
                             "geography": @"Edm.Geography", "geometry": @"Edm.Geometry" };

            // A point is the geography this kit has a value for.
            if (prefix === @"geography" && [ODataGeographyPoint pointWithWellKnownText:[t text]])
                return [self literal:[t text] type:@"Edm.GeographyPoint" raw:raw];

            return [self literal:[t text] type:OISLookup(prefixed, prefix) || prefix raw:raw];

        case OISTokenAlias:
            [self advance];

            var error = nil,
                alias = [self built:[ODataExpression alias:[t text] error:@ref(error)] error:error];

            return alias ? [self parsePathAfter:alias] : nil;

        case OISTokenName:
            return [self parseName];

        default:
            return [self fail:"unexpected " + [t description]];
    }
}

- (ODataExpression)parseName
{
    var name = [_token text];

    if (!OISConstants)
    {
        OISConstants = { "null": [[CPNull null], @""], "true": [YES, @"Edm.Boolean"], "false": [NO, @"Edm.Boolean"],
                         "INF": [Infinity, @"Edm.Double"], "NaN": [NaN, @"Edm.Double"] };
    }

    var constant = OISLookup(OISConstants, name);

    if (constant)
    {
        [self advance];

        return [self literal:constant[0] type:constant[1].length ? constant[1] : nil raw:name];
    }

    [self advance];

    var e,
        error = nil;

    if ([_token kind] == OISTokenLParen)
        e = [self parseCallNamed:name];
    else if ([_variables containsObject:name] || [[@"$root", @"$these", @"$this"] containsObject:name])
        e = [self built:[ODataExpression variable:name error:@ref(error)] error:error];
    else if (name.indexOf(".") != -1)
        e = [self built:[ODataExpression cast:name of:nil error:@ref(error)] error:error];
    else
        e = [self built:[ODataExpression member:name of:nil error:@ref(error)] error:error];

    return e ? [self parsePathAfter:e] : nil;
}

// name(...): a canonical function's arguments in order (the geo. ones
// too: geo.distance, geo.length, geo.intersects); a service's function (a
// qualified name) by name, p=value.
- (ODataExpression)parseCallNamed:(CPString)name
{
    [self advance];  // (

    var error = nil,
        canonical = name === @"geo.distance" || name === @"geo.length" || name === @"geo.intersects";

    if (!canonical && name.indexOf(".") != -1)
    {
        var named = @{};

        if (![self accept:OISTokenRParen])
        {
            while (YES)
            {
                if ([_token kind] != OISTokenName)
                    return [self fail:"a parameter name expected, not " + [_token description]];

                var parameter = [_token text];

                [self advance];

                if (![self expect:OISTokenEquals what:@"'='"])
                    return nil;

                var value = [self parseCommon];

                if (!value)
                    return nil;

                [named setObject:value forKey:parameter];

                if ([self accept:OISTokenComma])
                    continue;

                if (![self expect:OISTokenRParen what:@"')'"])
                    return nil;

                break;
            }
        }

        return [self built:[ODataExpression call:name of:nil namedArguments:named error:@ref(error)] error:error];
    }

    var theArguments = [self parseListUntil:OISTokenRParen];

    if (!theArguments)
        return nil;

    return [self built:[ODataExpression call:name arguments:theArguments error:@ref(error)] error:error];
}

// What follows a path's start: /Member, /NS.Cast, /NS.Function(...),
// /$count, /any(x:...), /all(x:...).
- (ODataExpression)parsePathAfter:(ODataExpression)operand
{
    var current = operand;

    while (current && [_token kind] == OISTokenSlash)
    {
        [self advance];

        if ([_token kind] != OISTokenName)
            return [self fail:"a name expected after '/', not " + [_token description]];

        var name = [_token text],
            next;

        [self advance];

        if ((name === @"any" || name === @"all") && [_token kind] == OISTokenLParen)
            next = [self parseLambda:name over:current];
        else if (name === @"$count")
        {
            next = [ODataExpression countOf:current];

            if ([_token kind] == OISTokenLParen && ![self parseCountOptionsOf:next])
                return nil;
        }
        else if (name === @"aggregate" && [_token kind] == OISTokenLParen)
            next = [self parseAggregateOf:current];
        else if ([_token kind] == OISTokenLParen)
        {
            next = [self parseCallNamed:name];
            [next setOperand:current];
        }
        else
        {
            var error = nil;

            next = name.indexOf(".") != -1 ? [ODataExpression cast:name of:current error:@ref(error)]
                                           : [ODataExpression member:name of:current error:@ref(error)];
            next = [self built:next error:error];
        }

        current = next;
    }

    return current;
}

// collection/$count($filter=...): the members counted, those that pass
// (4.01 ABNF collectionPathExpr: count [ OPEN expandCountOption *( SEMI
// expandCountOption ) CLOSE ], an option $filter or $search, with or
// without the $). One $filter; $search is not supported here.
- (BOOL)parseCountOptionsOf:(ODataExpression)count
{
    [self advance];  // (

    while (YES)
    {
        if ([_token kind] != OISTokenName)
        {
            [self fail:"$filter expected in $count(...), not " + [_token description]];
            return NO;
        }

        var option = [_token text];

        if (option === @"$search" || option === @"search")
        {
            if (!_error)
                _error = OISError(ODataIncrementalStoreErrorUnsupportedExpression, @"$search in $count(...) is not supported");

            return NO;
        }

        if (!(option === @"$filter" || option === @"filter"))
        {
            [self fail:"$filter expected in $count(...), not " + option];
            return NO;
        }

        if ([count body])
        {
            [self fail:@"one $filter in $count(...)"];
            return NO;
        }

        [self advance];

        if (![self expect:OISTokenEquals what:@"'='"])
            return NO;

        var filter = [self parseCommon];

        if (!filter)
            return NO;

        [count setBody:filter];

        if ([self accept:OISTokenSemicolon])
            continue;

        return [self expect:OISTokenRParen what:@"')'"] != nil;
    }
}

// collection/aggregate(aggregate expression): the argument is $apply's
// syntax (Amount with sum), not an expression's, and is read as that.
- (ODataExpression)parseAggregateOf:(ODataExpression)collection
{
    var start = CPMaxRange([_token range]),
        depth = 0;

    while ([_token kind] != OISTokenEnd)
    {
        if ([_token kind] == OISTokenLParen)
            depth++;

        if ([_token kind] == OISTokenRParen && --depth == 0)
            break;

        [self advance];
    }

    if ([_token kind] != OISTokenRParen)
        return [self fail:@"')' expected after aggregate("];

    var text = OISTrimmed([_lexer string].substring(start, [_token range].location));

    [self advance];  // )

    var error = nil,
        transformations = [ODataApplyTransformation transformationsWithString:"aggregate(" + text + " as value)" error:@ref(error)],
        only = [transformations count] == 1 ? transformations[0] : nil;

    if ([[only aggregates] count] != 1)
    {
        if (!_error)
            _error = error || OISError(ODataIncrementalStoreErrorSyntax, "aggregate(" + text + "): one aggregate expression");

        return nil;
    }

    // Written from what was read, as the builder writes it.
    return [self built:[ODataExpression aggregateOf:collection aggregate:[only aggregates][0] error:@ref(error)] error:error];
}

- (ODataExpression)parseLambda:(CPString)name over:(ODataExpression)collection
{
    [self advance];  // (

    var error = nil;

    if ([self accept:OISTokenRParen])
    {
        if (name === @"all")
            return [self fail:@"all() needs a variable and a condition"];

        return [self built:[ODataExpression lambda:name of:collection variable:nil body:nil error:@ref(error)] error:error];
    }

    if ([_token kind] != OISTokenName)
        return [self fail:"a lambda variable expected, not " + [_token description]];

    var variable = [_token text];

    [self advance];

    if (![self expect:OISTokenColon what:@"':'"])
        return nil;

    _variables.push(variable);

    var body = [self parseCommon];

    _variables.pop();

    if (!body || ![self expect:OISTokenRParen what:@"')'"])
        return nil;

    return [self built:[ODataExpression lambda:name of:collection variable:variable body:body error:@ref(error)] error:error];
}

#pragma mark Query options

// A path of names joined by '/': Category/Name, NS.Type/Prop.
- (CPArray)parseNamePath
{
    var path = [];

    while (YES)
    {
        if ([_token kind] != OISTokenName)
            return [self fail:"a name expected, not " + [_token description]];

        path.push([_token text]);
        [self advance];

        if ([_token kind] == OISTokenSlash && [[self peek] kind] == OISTokenName && ![[[self peek] text] hasPrefix:@"$"])
        {
            [self advance];
            continue;
        }

        return path;
    }
}

- (CPArray)parseOrderBy
{
    var items = [];

    while (YES)
    {
        var expression = [self parseCommon];

        if (!expression)
            return nil;

        var descending = NO;

        if ([self isName:@"desc"] || [self isName:@"asc"])
        {
            descending = [_token text] === @"desc";
            [self advance];
        }

        items.push([[ODataOrderItem alloc] initWithExpression:expression descending:descending]);

        if (![self accept:OISTokenComma])
            return items;
    }
}

- (CPArray)parseSelect
{
    var items = [];

    while (YES)
    {
        if ([self accept:OISTokenStar])
            items.push([[ODataSelectItem alloc] initWithPath:[] star:YES]);
        else
        {
            var path = [self parseNamePath];

            if (!path)
                return nil;

            if ([_token kind] == OISTokenSlash && [[self peek] kind] == OISTokenStar)  // NS.Type/*
            {
                [self advance];
                [self advance];
                path = [path arrayByAddingObject:@"*"];
            }

            var error = nil,
                item = [self built:[ODataSelectItem itemWithPath:path error:@ref(error)] error:error];

            if (!item)
                return nil;

            items.push(item);
        }

        if (![self accept:OISTokenComma])
            return items;
    }
}

- (CPArray)parseExpand
{
    if (++_depth > OISMaxNesting)
    {
        _depth--;
        return [self fail:@"$expand nested too deep"];
    }

    var items = [self parseExpandUnchecked];

    _depth--;

    return items;
}

- (CPArray)parseExpandUnchecked
{
    var items = [];

    while (YES)
    {
        var item;

        if ([self accept:OISTokenStar])
        {
            item = [[ODataExpandItem alloc] init];
            [item setOptions:[[ODataQueryOptions alloc] init]];
            [item setIsStar:YES];
            [item setPath:[]];
        }
        else
        {
            var path = [self parseNamePath];

            if (!path)
                return nil;

            var error = nil;

            item = [self built:[ODataExpandItem itemWithPath:path options:nil error:@ref(error)] error:error];

            if (!item)
                return nil;
        }

        if ([_token kind] == OISTokenSlash)
        {
            [self advance];

            if ([self isName:@"$ref"])
                [item setIsRef:YES];
            else if ([self isName:@"$count"])
                [item setIsCount:YES];
            else
                return [self fail:"$ref or $count expected, not " + [_token description]];

            [self advance];
        }

        if ([self accept:OISTokenLParen])
        {
            // Nested options, separated by ';' (Part 2 section 5.1.3).
            while (YES)
            {
                if ([_token kind] != OISTokenName || ![[_token text] hasPrefix:@"$"])
                    return [self fail:"a query option expected, not " + [_token description]];

                var option = [_token text];

                [self advance];

                if (![self expect:OISTokenEquals what:@"'='"] || ![self parseOption:option into:[item options]])
                    return nil;

                if ([self accept:OISTokenSemicolon])
                    continue;

                if (![self expect:OISTokenRParen what:@"';' or ')'"])
                    return nil;

                break;
            }
        }

        items.push(item);

        if (![self accept:OISTokenComma])
            return items;
    }
}

- (BOOL)parseCountValue
{
    if ([self isName:@"true"] || [self isName:@"false"])
    {
        var value = [_token text] === @"true";

        [self advance];

        return value;
    }

    return [self fail:"true or false expected, not " + [_token description]];
}

- (CPNumber)parseInteger
{
    if ([_token kind] != OISTokenNumber || /[.eE-]/.test([_token text]))
        return [self fail:"a whole number expected, not " + [_token description]];

    var value = parseInt([_token text], 10);

    [self advance];

    return value;
}

// One system query option's value, into the options. Its text is what the
// parser is at.
- (BOOL)parseOption:(CPString)option into:(ODataQueryOptions)options
{
    if (option === @"$filter")
    {
        [options setFilter:[self parseCommon]];
        return [options filter] != nil;
    }

    if (option === @"$orderby")
    {
        [options setOrderBy:[self parseOrderBy]];
        return [options orderBy] != nil;
    }

    if (option === @"$select")
    {
        [options setSelect:[self parseSelect]];
        return [options select] != nil;
    }

    if (option === @"$expand")
    {
        [options setExpand:[self parseExpand]];
        return [options expand] != nil;
    }

    if (option === @"$top")
    {
        [options setTop:[self parseInteger]];
        return [options top] != nil;
    }

    if (option === @"$skip")
    {
        [options setSkip:[self parseInteger]];
        return [options skip] != nil;
    }

    if (option === @"$count")
    {
        [options setIncludeCount:[self parseCountValue]];
        return [options includeCount] != nil;
    }

    if (option === @"$levels")
    {
        if ([self isName:@"max"])
        {
            [self advance];
            [options setLevels:-1];
            return YES;
        }

        [options setLevels:[self parseInteger]];
        return [options levels] != nil;
    }

    if ([[@"$at", @"$from", @"$to", @"$toInclusive"] containsObject:option])
    {
        // A literal, kept as written for the filter made of it.
        var start = [_token range].location,
            e = [self parseCommon];

        if (!e)
            return NO;

        var end = [_token kind] == OISTokenEnd ? [_lexer string].length : [_token range].location;

        [options setTemporal:option expression:e text:OISTrimmed([_lexer string].substring(start, end))];

        return YES;
    }

    if (option === @"$compute")
    {
        // Items as the top level reads them, up to the end of the option.
        var start = [_token range].location,
            depth = 0;

        while ([_token kind] != OISTokenEnd && !(depth == 0 && ([_token kind] == OISTokenSemicolon || [_token kind] == OISTokenRParen)))
        {
            if ([_token kind] == OISTokenLParen)
                depth++;

            if ([_token kind] == OISTokenRParen)
                depth--;

            [self advance];
        }

        var end = [_token kind] == OISTokenEnd ? [_lexer string].length : [_token range].location,
            error = nil;

        [options setCompute:OISComputeItems([_lexer string].substring(start, end), @ref(error))];

        if (![options compute])
        {
            if (!_error)
                _error = error;

            return NO;
        }

        return YES;
    }

    if (option === @"$search")
    {
        // Its own grammar; kept as written, up to the end of the option.
        var start = [_token range].location,
            depth = 0;

        while ([_token kind] != OISTokenEnd && !(depth == 0 && ([_token kind] == OISTokenSemicolon || [_token kind] == OISTokenRParen)))
        {
            if ([_token kind] == OISTokenLParen)
                depth++;

            if ([_token kind] == OISTokenRParen)
                depth--;

            [self advance];
        }

        var end = [_token kind] == OISTokenEnd ? [_lexer string].length : [_token range].location;

        [options setSearch:OISTrimmed([_lexer string].substring(start, end))];

        var error = nil;

        [options setSearchExpression:[ODataSearchExpression searchWithString:[options search] error:@ref(error)]];

        if (![options searchExpression])
        {
            if (!_error)
                _error = error;

            return NO;
        }

        return YES;
    }

    [self fail:"no query option " + option];

    return NO;
}

#pragma mark Resource paths

- (ODataResourcePath)parseResourcePath
{
    var segments = [];

    while ([_token kind] != OISTokenEnd)
    {
        var segment = [[ODataPathSegment alloc] init],
            t = _token,
            next = [[self peek] kind];

        // (Not an empty segment, Forms//Document: still none at all.)
        if (segments.length > 0 && [t kind] != OISTokenSlash && next != OISTokenSlash && next != OISTokenEnd && next != OISTokenLParen)
        {
            // A key as a segment of its own, of more than one token
            // (Forms/a:b, Items/2024-01-01T10:00): as written, up to the next '/'.
            var start = [t range].location;

            while ([_token kind] != OISTokenSlash && [_token kind] != OISTokenEnd)
                [self advance];

            var end = [_token kind] == OISTokenEnd ? [_lexer string].length : [_token range].location;

            [segment setName:[_lexer string].substring(start, end)];
            segments.push(segment);

            if ([_token kind] == OISTokenEnd)
                break;

            [self advance];
            continue;
        }

        if ([t kind] == OISTokenName)
            [segment setName:[t text]];
        else if ([t kind] == OISTokenNumber || [t kind] == OISTokenString || [t kind] == OISTokenTyped)
        {
            // A key as a segment of its own (Products/1): the service knows.
            [segment setName:[t kind] == OISTokenString ? [t text] : [[_lexer string] substringWithRange:[t range]]];
        }
        else
            return [self fail:"a path segment expected, not " + [t description]];

        [self advance];

        if ([self accept:OISTokenLParen])
        {
            var qualified = [segment name].indexOf(".") != -1,
                parts = @{};

            if (![self accept:OISTokenRParen])
            {
                while (YES)
                {
                    if ([_token kind] == OISTokenName && [[self peek] kind] == OISTokenEquals)
                    {
                        var name = [_token text];

                        [self advance];
                        [self advance];

                        var value = [self parseCommon];

                        if (!value)
                            return nil;

                        [parts setObject:value forKey:name];
                    }
                    else
                    {
                        var only = [self parseCommon];

                        if (!only)
                            return nil;

                        [parts setObject:only forKey:@""];
                    }

                    if ([self accept:OISTokenComma])
                        continue;

                    if (![self expect:OISTokenRParen what:@"')'"])
                        return nil;

                    break;
                }
            }

            if (qualified)
            {
                [segment setIsCall:YES];
                [segment setArguments:parts];
            }
            else
                [segment setKeys:parts];
        }

        segments.push(segment);

        if ([_token kind] == OISTokenEnd)
            break;

        if (![self expect:OISTokenSlash what:@"'/'"])
            return nil;
    }

    var path = [[ODataResourcePath alloc] init];

    [path setSegments:segments];

    return path;
}

@end

#pragma mark - Entry points

// A custom query option's name (4.01 ABNF customName): not a system
// option's ($) nor an alias's (@), and written as it is, so only what a
// query string carries unencoded, and no & or =.
var OISIsCustomOptionName = function(name)
{
    if (typeof name !== "string" || !name.length)
        return NO;

    var first = name.charAt(0);

    if (first === "$" || first === "@")
        return NO;

    return /^[A-Za-z0-9\-._~!()*+,;:\/?'@$]+$/.test(name);
};

// In ODataKit ODataQueryOptions is read only and ODataMutableQueryOptions
// has the setters; here the setters the parser uses are the class's own
// (there are no class extensions), and the mutable class changes what
// some of them do.
@implementation ODataQueryOptions : CPObject
{
    ODataExpression       _filter @accessors(property=filter);
    CPArray               _orderBy @accessors(copy, property=orderBy);
    CPArray               _select @accessors(copy, property=select);
    CPArray               _expand @accessors(copy, property=expand);
    CPNumber              _top @accessors(property=top);
    CPNumber              _skip @accessors(property=skip);
    // $count=true: a count along with the rows. (Not count: an id's -count
    // would then be ambiguous wherever this is seen.)
    BOOL                  _includeCount @accessors(property=includeCount);  // YES, NO, or nil for none
    CPNumber              _levels @accessors(property=levels);  // -1: max
    CPString              _search @accessors(copy, property=search);
    ODataSearchExpression _searchExpression @accessors(property=searchExpression);
    // $apply (OData Data Aggregation): its transformations (ODataApply.j).
    CPArray               _apply @accessors(copy, property=apply);
    CPArray               _compute @accessors(copy, property=compute);
    // Application time (OData-Temporal section 4.2): a point ($at), or an
    // interval ($from with $to, closed-open, or $toInclusive, closed-closed),
    // each a literal.
    ODataExpression       _temporalAt @accessors(property=temporalAt);
    ODataExpression       _temporalFrom @accessors(property=temporalFrom);
    ODataExpression       _temporalTo @accessors(property=temporalTo);
    ODataExpression       _temporalToInclusive @accessors(property=temporalToInclusive);
    // The same as written ($at -> 2024-10-01), for a filter made of them.
    CPDictionary          _temporalText @accessors(copy, property=temporalText);
    CPDictionary          _aliases @accessors(copy, property=aliases);  // @p -> value
    // Taken as written: $format (json, or a media type with parameters), and
    // $skiptoken, which only the service that wrote it can read.
    CPString              _format @accessors(copy, property=format);
    CPString              _skipToken @accessors(copy, property=skipToken);
    // The service's own options, not OData's: by name, as written.
    CPDictionary          _customOptions @accessors(copy, property=customOptions);
}

- (id)init
{
    self = [super init];

    if (!self)
        return nil;

    _orderBy = [];
    _select = [];
    _expand = [];
    _compute = [];
    _temporalText = @{};
    _aliases = @{};
    _customOptions = @{};

    return self;
}

- (id)copy
{
    return [self mutableCopy];
}

- (id)mutableCopy
{
    var copy = [[ODataMutableQueryOptions alloc] init];

    [copy setFilter:_filter];
    [copy setOrderBy:_orderBy];
    [copy setSelect:_select];
    [copy setExpand:_expand];
    [copy setTop:_top];
    [copy setSkip:_skip];
    [copy setIncludeCount:_includeCount];
    [copy setLevels:_levels];
    [copy setSearch:_search];
    [copy setSearchExpression:_searchExpression];
    [copy setApply:_apply];
    [copy setCompute:_compute];
    [copy setTemporalAt:_temporalAt];
    [copy setTemporalFrom:_temporalFrom];
    [copy setTemporalTo:_temporalTo];
    [copy setTemporalToInclusive:_temporalToInclusive];
    [copy setTemporalText:_temporalText];
    [copy setAliases:_aliases];
    [copy setFormat:_format];
    [copy setSkipToken:_skipToken];
    [copy setCustomOptions:_customOptions];

    return copy;
}

// The options of a query string, as a dictionary of decoded values
// ($filter, $orderby, ...; other keys are custom options and aliases).
+ (id)optionsWithQuery:(CPDictionary)query error:(@ref)error
{
    var options = [[ODataQueryOptions alloc] init],
        aliases = @{},
        keys = [[query allKeys] sortedArrayUsingSelector:@selector(compare:)];

    for (var i = 0; keys && i < keys.length; i++)
    {
        var key = keys[i],
            value = [query objectForKey:key];

        if (typeof value !== "string")
            continue;

        var parser = [[OISParser alloc] initWithString:value],
            ok;

        if ([key hasPrefix:@"@"])
        {
            var e = [parser parseCommon];

            ok = e && [parser atEnd];

            if (ok)
                [aliases setObject:e forKey:key.substring(1)];
        }
        else if ([key hasPrefix:@"$"])
        {
            // 4.01 allows system query options without the $; 4.0 does not.
            if (key === @"$format")
            {
                [options setFormat:value];
                continue;
            }

            if (key === @"$skiptoken")
            {
                [options setSkipToken:value];
                continue;
            }

            var temporal = [@"$at", @"$from", @"$to", @"$toInclusive"];

            if ([temporal containsObject:key])
            {
                var literal = [parser parseCommon];

                if (!literal || ![parser atEnd])
                {
                    if (error)
                        @deref(error) = [parser error] || OISError(ODataIncrementalStoreErrorSyntax, key + "=" + value);

                    return nil;
                }

                [options setTemporal:key expression:literal text:OISTrimmed(value)];
                continue;
            }

            if (key === @"$compute")
            {
                [options setCompute:OISComputeItems(value, error)];

                if (![options compute])
                    return nil;

                continue;
            }

            if (key === @"$apply")
            {
                [options setApply:[ODataApplyTransformation transformationsWithString:value error:error]];

                if (![options apply])
                    return nil;

                continue;
            }

            if (key === @"$search")
            {
                // Its own grammar, with "phrases" the OData lexer has no token for.
                [options setSearch:OISTrimmed(value)];
                [options setSearchExpression:[ODataSearchExpression searchWithString:[options search] error:error]];

                if (![options searchExpression])
                    return nil;

                continue;
            }

            if (key === @"$deltatoken" ||
                key === @"$schemaversion" || key === @"$id" || key === @"$index")
                continue;

            ok = [parser parseOption:key into:options] && [parser atEnd];
        }
        else
        {
            var custom = [[options customOptions] mutableCopy];

            [custom setObject:value forKey:key];
            [options setCustomOptions:custom];
            continue;
        }

        if (!ok)
        {
            if (error)
                @deref(error) = [parser error];

            return nil;
        }
    }

    [options setAliases:aliases];

    return options;
}

- (void)setTemporal:(CPString)option expression:(ODataExpression)e text:(CPString)text
{
    // The ivars: a mutable copy's setters come back here.
    if (option === @"$at")
        _temporalAt = e;
    else if (option === @"$from")
        _temporalFrom = e;
    else if (option === @"$to")
        _temporalTo = e;
    else
        _temporalToInclusive = e;

    var texts = [_temporalText mutableCopy];

    if (e && text != nil)
        [texts setObject:text forKey:option];
    else
        [texts removeObjectForKey:option];

    [self setTemporalText:texts];
}

// The options as a query string's items, each [name, value], the value not
// percent-encoded: $at, $from, $to, $toInclusive, $filter, $search,
// $apply, $orderby, $top, $skip, $count, $compute, $select, $expand,
// $levels, $format, $skiptoken, then aliases and custom options by name.
// A name is written as it is, so nil and an ODataIncrementalStoreError-
// InvalidName for an alias that is no OData identifier, or a custom
// option's name that starts with $ or @ or holds &, =, %, # or a space.
// -description is the same inside an $expand: name=value, with ;.
- (CPArray)queryItemsWithError:(@ref)error
{
    // The names written as they are: aliases' and custom options', checked.
    var aliasNames = [_aliases allKeys],
        customNames = [_customOptions allKeys];

    for (var i = 0; aliasNames && i < aliasNames.length; i++)
    {
        if (!OISCheckName(OISIsODataIdentifier(aliasNames[i]), @"a parameter alias's name (an OData identifier)", aliasNames[i], error))
            return nil;
    }

    for (var i = 0; customNames && i < customNames.length; i++)
    {
        if (!OISCheckName(OISIsCustomOptionName(customNames[i]), @"a custom query option's name (not $ or @ first; no &, =, %, # or spaces)", customNames[i], error))
            return nil;
    }

    var items = [],
        add = function(name, value)
        {
            if (value != nil)
                items.push([name, value]);
        };

    add(@"$at", [_temporalAt description]);
    add(@"$from", [_temporalFrom description]);
    add(@"$to", [_temporalTo description]);
    add(@"$toInclusive", [_temporalToInclusive description]);
    add(@"$filter", [_filter description]);
    add(@"$search", _searchExpression ? [_searchExpression description] : _search);

    if ([_apply count])
        add(@"$apply", [ODataApplyTransformation stringForTransformations:_apply]);

    if ([_orderBy count])
        add(@"$orderby", [[_orderBy valueForKey:@"description"] componentsJoinedByString:@","]);

    if (_top != nil)
        add(@"$top", [_top stringValue]);

    if (_skip != nil)
        add(@"$skip", [_skip stringValue]);

    if (_includeCount != nil)
        add(@"$count", _includeCount ? @"true" : @"false");

    if ([_compute count])
        add(@"$compute", [[_compute valueForKey:@"description"] componentsJoinedByString:@","]);

    if ([_select count])
        add(@"$select", [[_select valueForKey:@"description"] componentsJoinedByString:@","]);

    if ([_expand count])
        add(@"$expand", [[_expand valueForKey:@"description"] componentsJoinedByString:@","]);

    if (_levels != nil)
        add(@"$levels", _levels < 0 ? @"max" : [_levels stringValue]);

    add(@"$format", _format);
    add(@"$skiptoken", _skipToken);

    aliasNames = [aliasNames sortedArrayUsingSelector:@selector(compare:)];

    for (var i = 0; aliasNames && i < aliasNames.length; i++)
        add("@" + aliasNames[i], [[_aliases objectForKey:aliasNames[i]] description]);

    customNames = [customNames sortedArrayUsingSelector:@selector(compare:)];

    for (var i = 0; customNames && i < customNames.length; i++)
        add(customNames[i], [_customOptions objectForKey:customNames[i]]);

    return items;
}

- (CPString)description
{
    var parts = [];

    if (_filter)
        parts.push("$filter=" + [_filter description]);

    if ([_orderBy count])
        parts.push("$orderby=" + [[_orderBy valueForKey:@"description"] componentsJoinedByString:@","]);

    if ([_select count])
        parts.push("$select=" + [[_select valueForKey:@"description"] componentsJoinedByString:@","]);

    if ([_expand count])
        parts.push("$expand=" + [[_expand valueForKey:@"description"] componentsJoinedByString:@","]);

    if (_top != nil)
        parts.push("$top=" + _top);

    if (_skip != nil)
        parts.push("$skip=" + _skip);

    if (_includeCount != nil)
        parts.push("$count=" + (_includeCount ? "true" : "false"));

    if (_levels != nil)
        parts.push(_levels < 0 ? "$levels=max" : "$levels=" + _levels);

    if (_search != nil)
        parts.push("$search=" + _search);

    if ([_compute count])
        parts.push("$compute=" + [[_compute valueForKey:@"description"] componentsJoinedByString:@","]);

    return parts.join(";");
}

@end


// Options built, not read: each property may be set.
@implementation ODataMutableQueryOptions : ODataQueryOptions

// Sets search too, as the expression writes it.
- (void)setSearchExpression:(ODataSearchExpression)searchExpression
{
    [self setSearch:[searchExpression description]];
    [super setSearchExpression:searchExpression];
}

- (void)setTemporalAt:(ODataExpression)e
{
    [self setTemporal:@"$at" expression:e text:[e description]];
}

- (void)setTemporalFrom:(ODataExpression)e
{
    [self setTemporal:@"$from" expression:e text:[e description]];
}

- (void)setTemporalTo:(ODataExpression)e
{
    [self setTemporal:@"$to" expression:e text:[e description]];
}

- (void)setTemporalToInclusive:(ODataExpression)e
{
    [self setTemporal:@"$toInclusive" expression:e text:[e description]];
}

@end

#pragma mark - $search

// A recursive descent over characters: $search has a grammar of its own.
// (Its instance variables are set and read by ODataSearchExpression, as
// ODataKit's @public ones are.)
@implementation OISSearchParser : CPObject
{
    CPString _text;
    int      _at;
    CPError  _error;
    int      _depth;
}

- (void)skipSpace
{
    while (_at < _text.length && OISIsSpace(_text.charAt(_at)))
        _at++;
}

- (id)fail:(CPString)message
{
    if (!_error)
        _error = OISError(ODataIncrementalStoreErrorSyntax, "$search: " + message + " at " + _at + " in \"" + _text + "\"");

    return nil;
}

// The next word, not consumed; nil at a parenthesis, a quote or the end.
- (CPString)peekWord
{
    [self skipSpace];

    var end = _at;

    while (end < _text.length)
    {
        var c = _text.charAt(end);

        if (c === "(" || c === ")" || c === "\"" || OISIsSpace(c))
            break;

        end++;
    }

    return end > _at ? _text.substring(_at, end) : nil;
}

- (BOOL)atKeyword:(CPString)keyword
{
    if ([self peekWord] !== keyword)
        return NO;

    _at += keyword.length;

    return YES;
}

- (ODataSearchExpression)parseOr
{
    var left = [self parseAnd];

    while (left && [self atKeyword:@"OR"])
    {
        var right = [self parseAnd];

        if (!right)
            return nil;

        left = [ODataSearchExpression searchWithKind:ODataSearchOr text:nil left:left right:right error:nil];
    }

    return left;
}

- (BOOL)startsTerm
{
    [self skipSpace];

    if (_at >= _text.length)
        return NO;

    var c = _text.charAt(_at);

    if (c === ")")
        return NO;

    return [self peekWord] !== @"OR";
}

- (ODataSearchExpression)parseAnd
{
    var left = [self parseUnary];

    while (left)
    {
        var explicitAnd = [self atKeyword:@"AND"];

        if (!explicitAnd && ![self startsTerm])
            break;

        var right = [self parseUnary];

        if (!right)
            return nil;

        left = [ODataSearchExpression searchWithKind:ODataSearchAnd text:nil left:left right:right error:nil];
    }

    return left;
}

- (ODataSearchExpression)parseUnary
{
    if (++_depth > OISMaxNesting)
    {
        _depth--;
        return [self fail:@"nested too deep"];
    }

    var e = [self parseUnaryUnchecked];

    _depth--;

    return e;
}

- (ODataSearchExpression)parseUnaryUnchecked
{
    if ([self atKeyword:@"NOT"])
    {
        var operand = [self parseUnary];

        return operand ? [ODataSearchExpression searchWithKind:ODataSearchNot text:nil left:operand right:nil error:nil] : nil;
    }

    [self skipSpace];

    if (_at >= _text.length)
        return [self fail:@"a word or a phrase is missing"];

    var c = _text.charAt(_at);

    if (c === "(")
    {
        _at++;

        var inner = [self parseOr];

        if (!inner)
            return nil;

        [self skipSpace];

        if (_at >= _text.length || _text.charAt(_at) !== ")")
            return [self fail:@"a ) is missing"];

        _at++;

        return inner;
    }

    if (c === "\"")
    {
        // "a phrase", with \" and \\ inside (4.01).
        var phrase = "";

        _at++;

        while (_at < _text.length)
        {
            var d = _text.charAt(_at++);

            if (d === "\"")
            {
                if (!phrase.length)
                    return [self fail:@"a phrase is empty"];

                var phraseError = nil,
                    builtPhrase = [ODataSearchExpression searchWithKind:ODataSearchPhrase text:phrase left:nil right:nil error:@ref(phraseError)];

                return builtPhrase || [self fail:[phraseError localizedDescription]];
            }

            if (d === "\\" && _at < _text.length)
                d = _text.charAt(_at++);

            phrase += d;
        }

        return [self fail:@"a phrase is not closed"];
    }

    if (c === ")")
        return [self fail:@"a word or a phrase is missing"];

    var word = [self peekWord];

    if (word === @"AND" || word === @"OR")
        return [self fail:word + " needs a word before it"];

    _at += word.length;

    var error = nil,
        built = [ODataSearchExpression searchWithKind:ODataSearchWord text:word left:nil right:nil error:@ref(error)];

    return built || [self fail:[error localizedDescription]];
}

@end

// A search word (4.01 ABNF searchWord): no space, parenthesis or double
// quote, not a single quote first, and not AND, OR or NOT.
var OISIsSearchWord = function(word)
{
    if (typeof word !== "string" || !word.length || [word hasPrefix:@"'"])
        return NO;

    if ([[@"AND", @"OR", @"NOT"] containsObject:word])
        return NO;

    for (var i = 0; i < word.length; i++)
    {
        var c = word.charAt(i);

        if (c === "(" || c === ")" || c === "\"" || OISIsSpace(c))
            return NO;
    }

    return YES;
};

@implementation ODataSearchExpression : CPObject
{
    int                   _kind @accessors(property=kind);
    CPString              _text @accessors(copy, property=text);
    ODataSearchExpression _left @accessors(property=left);
    ODataSearchExpression _right @accessors(property=right);
}

+ (id)searchWithString:(CPString)text error:(@ref)error
{
    var parser = [[OISSearchParser alloc] init];

    parser._text = text != nil ? text : @"";
    // PORT: an instance variable starts as nil, not as 0.
    parser._at = 0;
    parser._depth = 0;

    var e = [parser parseOr];

    [parser skipSpace];

    if (e && parser._at < parser._text.length)
        e = [parser fail:@"unexpected text"];

    if (!e && error)
        @deref(error) = parser._error || OISError(ODataIncrementalStoreErrorSyntax, @"$search is empty");

    return e;
}

// Built: a word is a search word (no space, parenthesis or ", not ' first,
// not AND, OR or NOT) and a phrase has text, else nil and an
// ODataIncrementalStoreErrorInvalidName; AND and OR need left and right,
// NOT left (its operand), else nil, what built them having said why.
+ (id)searchWithKind:(int)kind text:(CPString)text left:(ODataSearchExpression)left
               right:(ODataSearchExpression)right error:(@ref)error
{
    switch (kind)
    {
        case ODataSearchWord:
            if (!OISCheckName(OISIsSearchWord(text), @"a search word (no space, parenthesis or \", not ' first, not AND, OR or NOT)", text, error))
                return nil;

            break;

        case ODataSearchPhrase:
            if (!OISCheckName([text length] > 0, @"a search phrase (some text)", text, error))
                return nil;

            break;

        case ODataSearchAnd:
        case ODataSearchOr:
            if (!left || !right)
                return nil;

            break;

        case ODataSearchNot:
            if (!left)
                return nil;

            break;
    }

    return [self ofKind:kind text:text left:left right:right];
}

+ (id)ofKind:(int)kind text:(CPString)text left:(ODataSearchExpression)left right:(ODataSearchExpression)right
{
    var e = [[self alloc] init];

    [e setKind:kind];
    [e setText:text];
    [e setLeft:left];
    [e setRight:right];

    return e;
}

- (ODataSearchExpression)operand
{
    return _kind == ODataSearchNot ? _left : nil;
}

// Whether texts answer it: a word or phrase is in one of them, regardless
// of case and diacritics.
- (BOOL)matchesTexts:(CPArray)texts
{
    switch (_kind)
    {
        case ODataSearchWord:
        case ODataSearchPhrase:
            for (var i = 0; texts && i < texts.length; i++)
            {
                var text = texts[i];

                if (typeof text !== "string")
                    continue;

                if ([text rangeOfString:_text options:CPCaseInsensitiveSearch | CPDiacriticInsensitiveSearch].location != CPNotFound)
                    return YES;
            }

            return NO;

        case ODataSearchAnd: return [_left matchesTexts:texts] && [_right matchesTexts:texts];
        case ODataSearchOr: return [_left matchesTexts:texts] || [_right matchesTexts:texts];
        case ODataSearchNot: return ![_left matchesTexts:texts];
    }

    return NO;
}

// The expression as $search writes it.
- (CPString)description
{
    switch (_kind)
    {
        case ODataSearchWord:
            return _text;

        case ODataSearchPhrase:
            var escaped = [[_text stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"]
                              stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];

            return "\"" + escaped + "\"";

        case ODataSearchAnd: return "(" + [_left description] + " AND " + [_right description] + ")";
        case ODataSearchOr: return "(" + [_left description] + " OR " + [_right description] + ")";
        case ODataSearchNot: return "NOT " + [_left description];
    }

    return @"";
}

@end
