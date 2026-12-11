/*
 * ODataApply.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataKit/ODataApply.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// ODataKit — $apply: grouping and aggregating (OData Data Aggregation 4.0).
//
// $apply is a sequence of transformations, each on the result of the one
// before (Data Aggregation section 3):
//
//   filter(UnitPrice gt 10)/groupby((Category/CategoryName),aggregate(UnitPrice with sum as Total,$count as Products))
//
// These are read and written: filter, groupby (of property paths, with an
// aggregate), and aggregate, of property paths with sum, min, max,
// average or countdistinct, and of $count; identity, search, compute,
// orderby, top, skip, topcount, topsum, toppercent and their bottom kin,
// concat, and expand (of a navigation property, with a filter). The
// others (nest, the hierarchy transformations, rollup, custom methods) are
// ODataIncrementalStoreErrorUnsupportedExpression; what is not $apply at
// all is ODataIncrementalStoreErrorSyntax.

@import <Foundation/Foundation.j>
@import <CoreData/CPOrderedSet.j>

@import "ODataExpression.j"
@import "ODataError.j"
@import "OISNames.j"

@class ODataExpression
@class ODataQueryOptions
@class ODataMutableQueryOptions
@class ODataExpandItem
@class ODataSearchExpression
@class ODataAggregation

// ODataApplyKind
ODataApplyFilter = 0;      // filter
ODataApplyGroupBy = 1;     // groupPaths; aggregates (may be empty), or sequence
ODataApplyAggregate = 2;   // aggregates
ODataApplyIdentity = 3;    // identity: the input as it is
ODataApplySearch = 4;      // search
ODataApplyCompute = 5;     // compute
ODataApplyOrderBy = 6;     // orderBy
ODataApplyTop = 7;         // number
ODataApplySkip = 8;        // number
ODataApplyTopBottom = 9;   // method (topcount, bottomsum, ...), number, expression
ODataApplyConcat = 10;     // branches
ODataApplyExpand = 11;     // expandItem: expand(Category) or expand(Category,filter(...))
ODataApplyJoin = 12;       // join or outerjoin (method): path as alias, sequence (may be nil)
ODataApplyHierarchy = 13;  // ancestors, descendants or traverse (method): hierarchy, qualifier, nodePath, and the rest

// sum, min, max, average, countdistinct, or a custom one (a qualified name).
var OISIsAggregationMethod = function(method)
{
    return [[@"sum", @"min", @"max", @"average", @"countdistinct"] containsObject:method != nil ? method : @""] || OISIsQualifiedName(method);
};

var OISMethods = @"an aggregation method (sum, min, max, average, countdistinct or a qualified name)";

// An aggregate expression (Data Aggregation section 3.1.3), each as alias:
//   path with method        path, method (sum, min, max, average, countdistinct)
//   expression with method  expression, method: Price mul Quantity with sum
//   $count                  path nil, method nil
//   path/$count             path (to the collection), method $count: Sales/$count
//   custom aggregate        custom, the name a CustomAggregate annotation
//                           gives it (Forecast, or Forecast as F)
// A method with a dot in its name is a custom aggregation method
// (Custom.concat).
// A path may go through collection-valued navigation properties
// (Sales/Amount): the values of all of them.
//
// Built, its names are checked, as ODataExpression.j's builders check
// theirs: nil and an ODataIncrementalStoreErrorInvalidName for an alias
// or a custom aggregate's name that is no OData identifier, a path that
// is empty or not identifiers and qualified names, a method that is not
// sum, min, max, average, countdistinct or a qualified name ($count
// with a path, or none without), or no expression (nil: what built it
// failed, and has said why).
@implementation ODataAggregate : CPObject
{
    CPString        _custom @accessors(readonly, getter=custom);
    CPArray         _path @accessors(readonly, getter=path);
    ODataExpression _expression @accessors(readonly, getter=expression);
    CPString        _method @accessors(readonly, getter=method);
    CPString        _alias @accessors(readonly, getter=alias);
}

+ (id)aggregateOfPath:(CPArray)path method:(CPString)method alias:(CPString)alias error:(@ref)error
{
    if (!OISCheckName(OISIsODataIdentifier(alias), @"an aggregate's alias (an OData identifier)", alias, error))
        return nil;

    if (path != nil && !OISCheckPath(path, @"an aggregate's path segment (an OData identifier or a qualified name)", NO, NO, error))
        return nil;

    if (path == nil)
    {
        // $count of the input: no method, or $count.
        if (!OISCheckName(method == nil || method === @"$count", @"an aggregate of the input itself ($count)", method, error))
            return nil;
    }
    else if (method !== @"$count" && !OISCheckName(OISIsAggregationMethod(method), OISMethods, method, error))
        return nil;

    var a = [[self alloc] init];

    a._path = [path copy];
    a._method = method;
    a._alias = alias;

    return a;
}

+ (id)aggregateOfExpression:(ODataExpression)expression method:(CPString)method alias:(CPString)alias
                      error:(@ref)error
{
    if (!expression)
        return nil;

    if (!OISCheckName(OISIsAggregationMethod(method), OISMethods, method, error))
        return nil;

    if (!OISCheckName(OISIsODataIdentifier(alias), @"an aggregate's alias (an OData identifier)", alias, error))
        return nil;

    var a = [[self alloc] init];

    a._expression = expression;
    a._method = method;
    a._alias = alias;

    return a;
}

+ (id)aggregateOfCustom:(CPString)name alias:(CPString)alias error:(@ref)error
{
    if (!OISCheckName(OISIsODataIdentifier(name), @"a custom aggregate's name (an OData identifier)", name, error))
        return nil;

    if (!OISCheckName(OISIsODataIdentifier(alias), @"an aggregate's alias (an OData identifier)", alias, error))
        return nil;

    var a = [[self alloc] init];

    a._custom = name;
    a._alias = alias;

    return a;
}

// $count, of the input or of a collection at path.
- (BOOL)isCount
{
    return _custom == nil && !_expression && (_path == nil || _method === @"$count");
}

// A custom aggregate, or a custom aggregation method.
- (BOOL)isCustom
{
    return _custom != nil || (_method != nil && _method.indexOf(".") != -1);
}

- (CPString)description
{
    if (_custom != nil)
        return _alias === _custom ? _custom : _custom + " as " + _alias;

    if (_expression)
        return [_expression description] + " with " + _method + " as " + _alias;

    if (_path == nil)
        return "$count as " + _alias;

    if ([self isCount])
        return [_path componentsJoinedByString:@"/"] + "/$count as " + _alias;

    return [_path componentsJoinedByString:@"/"] + " with " + _method + " as " + _alias;
}

@end

// Each a path of segments.
var OISCheckGroupPaths = function(paths, error)
{
    for (var i = 0; paths && i < paths.length; i++)
    {
        if (!OISCheckPath(paths[i], @"a groupby path's segment (an OData identifier or a qualified name)", NO, NO, error))
            return NO;
    }

    return YES;
};

var OISApplyError = function(code, message, text)
{
    return OISError(code, "$apply: " + message + " in \"" + text + "\"");
};

// nil, a builder's refusal of a name read (which the stricter reading of
// paths leaves none of) said as the syntax error it is: a 400, not a 501.
var OISSyntax = function(error, text)
{
    if (error && [@deref(error) code] == ODataIncrementalStoreErrorInvalidName)
        @deref(error) = OISApplyError(ODataIncrementalStoreErrorSyntax, [@deref(error) localizedDescription], text);

    return nil;
};

// text split at separator where it is outside parentheses and quotes.
var OISSplitTop = function(text, separator)
{
    var parts = [],
        depth = 0,
        quoted = NO,
        start = 0;

    for (var i = 0; i < text.length; i++)
    {
        var c = text.charAt(i);

        if (c === "'")
            quoted = !quoted;  // '' inside a string toggles twice

        if (quoted)
            continue;

        if (c === "(")
            depth++;

        if (c === ")")
            depth--;

        if (c === separator && depth == 0)
        {
            parts.push(OISTrimmed(text.substring(start, i)));
            start = i + 1;
        }
    }

    parts.push(OISTrimmed(text.substring(start)));

    return parts;
};

// name(inside), or nil; the name through a @ref.
var OISCall = function(text, name)
{
    var open = text.indexOf("(");

    if (open == -1 || ![text hasSuffix:@")"])
        return nil;

    @deref(name) = OISTrimmed(text.substring(0, open));

    return text.substring(open + 1, text.length - 1);
};

var OISPath = function(text)
{
    var segments = text.split("/");

    for (var i = 0; i < segments.length; i++)
    {
        // An identifier, or a qualified name (a cast, a custom method): what
        // the builders take, so what is read is what can be written.
        if (!OISIsPathSegment(segments[i]))
            return nil;
    }

    return segments;
};

// Where word stands alone, outside parentheses and quotes, last: " as ",
// " with ". CPNotFound for nowhere.
var OISLastTopWord = function(text, word)
{
    var spaced = " " + word + " ",
        depth = 0,
        quoted = NO,
        found = CPNotFound;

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

        if (depth == 0 && c === " " && i + spaced.length <= text.length &&
            text.substring(i, i + spaced.length) === spaced)
            found = i;
    }

    return found;
};

// A count, a distance, a percentage: a number that is not negative, and
// nothing else; nil for anything else.
var OISNumber = function(value)
{
    var text = OISTrimmed(value);

    // (What NSScanner's -scanDouble: reads, when it reads to the end.)
    if (!/^[+-]?(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?$/.test(text))
        return nil;

    var d = parseFloat(text);

    return d >= 0 ? d : nil;
};

@implementation ODataApplyTransformation : CPObject
{
    int                   _kind @accessors(readonly, getter=kind);
    ODataExpression       _filter @accessors(readonly, getter=filter);
    CPArray               _groupPaths @accessors(readonly, getter=groupPaths);
    CPArray               _aggregates @accessors(readonly, getter=aggregates);
    // join's and outerjoin's (section 3.5.1): the collection-valued path, and
    // the alias its members are under; sequence the transformations applied to
    // each instance's collection.
    CPArray               _joinPath @accessors(readonly, getter=joinPath);
    CPString              _alias @accessors(readonly, getter=alias);
    BOOL                  _outer @accessors(readonly, getter=outer);
    // groupby's transformations when they are more than one aggregate
    // (groupby((Category),filter(...)/aggregate(...))): applied to each group.
    CPArray               _sequence @accessors(readonly, getter=sequence);
    ODataSearchExpression _search @accessors(readonly, getter=search);
    CPArray               _compute @accessors(readonly, getter=compute);
    CPArray               _orderBy @accessors(readonly, getter=orderBy);
    CPString              _method @accessors(readonly, getter=method);
    CPNumber              _number @accessors(readonly, getter=number);
    // topcount's (and its kin's) number when it is an expression of the
    // input, not a literal: topcount($these/$count div 3,Amount).
    ODataExpression       _numberExpression @accessors(readonly, getter=numberExpression);
    ODataExpression       _expression @accessors(readonly, getter=expression);
    CPArray               _branches @accessors(readonly, getter=branches);
    // expand's: the navigation property expanded (path, one name), and its
    // filter (options.filter, nil for none); expansion, the same as $expand
    // writes it (Category($filter=...)), from it.
    ODataExpandItem       _expandItem @accessors(readonly, getter=expandItem);
    // The hierarchical transformations (section 6), each over a recursive
    // hierarchy: its nodes, $root/SalesOrganizations (hierarchy, the path after
    // $root), the qualifier of its RecursiveHierarchy annotation, and the path
    // p from each input instance to its node's identifier (nodePath).
    //   ancestors(H,Q,p,T[,d][,keep start]) and descendants(...): sequence the
    //     T that picks the start instances (a bare condition is a filter),
    //     number the maximum distance d, keepStart.
    //   traverse(H,Q,p,preorder|postorder[,o]): traversal, and orderBy the o
    //     the roots (and here each node's children) are sorted by.
    CPArray               _hierarchy @accessors(readonly, getter=hierarchy);
    CPString              _qualifier @accessors(readonly, getter=qualifier);
    CPArray               _nodePath @accessors(readonly, getter=nodePath);
    BOOL                  _keepStart @accessors(readonly, getter=keepStart);
    CPString              _traversal @accessors(readonly, getter=traversal);
}

// PORT: an instance variable starts as nil, not as 0 or NO.
- (id)init
{
    self = [super init];

    if (!self)
        return nil;

    _kind = ODataApplyFilter;
    _outer = NO;
    _keepStart = NO;

    return self;
}

// Built: nil for a nil expression (what built it failed, and has said why).
+ (id)filterWithExpression:(ODataExpression)expression
{
    if (!expression)
        return nil;

    var t = [[self alloc] init];

    t._kind = ODataApplyFilter;
    t._filter = expression;
    t._groupPaths = [];
    t._aggregates = [];

    return t;
}

// Each path's names checked (identifiers and qualified names): nil and an
// ODataIncrementalStoreErrorInvalidName for one that is not.
+ (id)groupByPaths:(CPArray)paths aggregates:(CPArray)aggregates error:(@ref)error
{
    if (!OISCheckGroupPaths(paths, error))
        return nil;

    var t = [[self alloc] init];

    t._kind = ODataApplyGroupBy;
    t._groupPaths = [paths copy];
    t._aggregates = aggregates != nil ? [aggregates copy] : [];

    return t;
}

+ (id)groupByPaths:(CPArray)paths sequence:(CPArray)sequence error:(@ref)error
{
    if (!OISCheckGroupPaths(paths, error))
        return nil;

    var t = [[self alloc] init];

    t._kind = ODataApplyGroupBy;
    t._groupPaths = [paths copy];
    t._aggregates = [];
    t._sequence = [sequence copy];

    return t;
}

+ (id)aggregateWith:(CPArray)aggregates
{
    var t = [[self alloc] init];

    t._kind = ODataApplyAggregate;
    t._groupPaths = [];
    t._aggregates = [aggregates copy];

    return t;
}

- (CPString)description
{
    switch (_kind)
    {
        case ODataApplyFilter:
            return "filter(" + [_filter description] + ")";

        case ODataApplyAggregate:
            return "aggregate(" + [[_aggregates valueForKey:@"description"] componentsJoinedByString:@","] + ")";

        case ODataApplyIdentity:
            return @"identity";

        case ODataApplySearch:
            return "search(" + [_search description] + ")";

        case ODataApplyCompute:
            return "compute(" + [[_compute valueForKey:@"description"] componentsJoinedByString:@","] + ")";

        case ODataApplyOrderBy:
            return "orderby(" + [[_orderBy valueForKey:@"description"] componentsJoinedByString:@","] + ")";

        case ODataApplyTop:
            return "top(" + _number + ")";

        case ODataApplySkip:
            return "skip(" + _number + ")";

        case ODataApplyTopBottom:
            return _method + "(" + (_number != nil ? _number : [_numberExpression description]) + "," + [_expression description] + ")";

        case ODataApplyConcat:
            var branches = [];

            for (var i = 0; i < _branches.length; i++)
                branches.push([ODataApplyTransformation stringForTransformations:_branches[i]]);

            return "concat(" + branches.join(",") + ")";

        case ODataApplyExpand:
            // $apply's own syntax, which its reader reads back: the filter a
            // transformation, not a query option.
            var path = [[_expandItem path] componentsJoinedByString:@"/"],
                filter = [[_expandItem options] filter];

            return filter ? "expand(" + path + ",filter(" + [filter description] + "))" : "expand(" + path + ")";

        case ODataApplyJoin:
            var joined = [_joinPath componentsJoinedByString:@"/"] + " as " + _alias;

            if ([_sequence count])
                joined += "," + [ODataApplyTransformation stringForTransformations:_sequence];

            return (_outer ? "outerjoin" : "join") + "(" + joined + ")";

        case ODataApplyHierarchy:
            var parts = ["$root/" + [_hierarchy componentsJoinedByString:@"/"], _qualifier, [_nodePath componentsJoinedByString:@"/"]];

            if (_traversal != nil)
            {
                parts.push(_traversal);

                for (var i = 0; _orderBy && i < _orderBy.length; i++)
                    parts.push([_orderBy[i] description]);
            }
            else
            {
                parts.push([ODataApplyTransformation stringForTransformations:_sequence]);

                if (_number != nil)
                    parts.push(_number);

                if (_keepStart)
                    parts.push(@"keep start");
            }

            return _method + "(" + parts.join(",") + ")";

        case ODataApplyGroupBy:
            var paths = [];

            for (var i = 0; i < _groupPaths.length; i++)
                paths.push([_groupPaths[i] componentsJoinedByString:@"/"]);

            var grouped = "(" + paths.join(",") + ")";

            if ([_sequence count])
                return "groupby(" + grouped + "," + [ODataApplyTransformation stringForTransformations:_sequence] + ")";

            if (![_aggregates count])
                return "groupby(" + grouped + ")";

            return "groupby(" + grouped + ",aggregate(" + [[_aggregates valueForKey:@"description"] componentsJoinedByString:@","] + "))";
    }

    return @"";
}

// The transformations as $apply writes them.
+ (CPString)stringForTransformations:(CPArray)transformations
{
    return [[transformations valueForKey:@"description"] componentsJoinedByString:@"/"];
}

#pragma mark Reading

// Each an aggregate expression as alias (section 3.1.3): a path or an
// expression with a method, $count, or a path to a collection with /$count.
+ (CPArray)aggregatesIn:(CPString)inside text:(CPString)text error:(@ref)error
{
    var aggregates = [],
        raws = OISSplitTop(inside, ",");

    for (var i = 0; i < raws.length; i++)
    {
        var item = OISTrimmed(raws[i]),
            as = OISLastTopWord(item, @"as"),
            alias = as == CPNotFound ? nil : OISTrimmed(item.substring(as + 4)),
            what = as == CPNotFound ? item : OISTrimmed(item.substring(0, as));

        if (OISLastTopWord(what, @"from") != CPNotFound)
        {
            if (error)
                @deref(error) = OISApplyError(ODataIncrementalStoreErrorUnsupportedExpression, @"from is not supported", text);

            return nil;
        }

        // A custom aggregate is named alone, its alias optional (section 3.2.1.1,
        // type 4); one on a related collection (Sales/Forecast) is not supported.
        var named = OISPath(what);

        if (named && what !== @"$count" && ![what hasSuffix:@"/$count"] && OISLastTopWord(what, @"with") == CPNotFound)
        {
            if (named.length != 1)
            {
                if (error)
                    @deref(error) = OISApplyError(ODataIncrementalStoreErrorUnsupportedExpression,
                                                  what + ": a custom aggregate of a related collection is not supported", text);

                return nil;
            }

            if (alias != nil && [OISPath(alias) count] != 1)
            {
                if (error)
                    @deref(error) = OISApplyError(ODataIncrementalStoreErrorSyntax, "\"" + alias + "\" is not an alias", text);

                return nil;
            }

            var custom = [ODataAggregate aggregateOfCustom:named[0] alias:alias != nil ? alias : named[0] error:error];

            if (!custom)
                return OISSyntax(error, text);

            aggregates.push(custom);
            continue;
        }

        if ([OISPath(alias != nil ? alias : @"") count] != 1)
        {
            if (error)
                @deref(error) = OISApplyError(ODataIncrementalStoreErrorSyntax, "\"" + item + "\" is not an aggregate with an alias (as)", text);

            return nil;
        }

        // $count, or a collection's: Sales/$count.
        if (what === @"$count")
        {
            var count = [ODataAggregate aggregateOfPath:nil method:nil alias:alias error:error];

            if (!count)
                return OISSyntax(error, text);

            aggregates.push(count);
            continue;
        }

        if ([what hasSuffix:@"/$count"])
        {
            var counted = OISPath(what.substring(0, what.length - 7));

            if (!counted)
            {
                if (error)
                    @deref(error) = OISApplyError(ODataIncrementalStoreErrorSyntax, "\"" + what + "\" is not a path", text);

                return nil;
            }

            var pathCount = [ODataAggregate aggregateOfPath:counted method:@"$count" alias:alias error:error];

            if (!pathCount)
                return OISSyntax(error, text);

            aggregates.push(pathCount);
            continue;
        }

        var withAt = OISLastTopWord(what, @"with"),
            method = withAt == CPNotFound ? nil : OISTrimmed(what.substring(withAt + 6)),
            operand = withAt == CPNotFound ? nil : OISTrimmed(what.substring(0, withAt));

        if (![method length] || ![operand length])
        {
            // A custom aggregate is named alone; this service declares none.
            if (error)
                @deref(error) = OISApplyError([OISPath(what) count] ? ODataIncrementalStoreErrorUnsupportedExpression : ODataIncrementalStoreErrorSyntax,
                                              "\"" + what + "\" is not a path or an expression with a method (custom aggregates are not supported)", text);

            return nil;
        }

        // A custom method is namespace-qualified; which there are, the service says.
        var qualified = method.indexOf(".") != -1 && [OISPath(method) count] == 1;

        if (![[ODataAggregation methods] containsObject:method] && !qualified)
        {
            if (error)
                @deref(error) = OISApplyError(ODataIncrementalStoreErrorUnsupportedExpression, "the method " + method + " is not supported", text);

            return nil;
        }

        var path = OISPath(operand);

        if (path)
        {
            var ofPath = [ODataAggregate aggregateOfPath:path method:method alias:alias error:error];

            if (!ofPath)
                return OISSyntax(error, text);

            aggregates.push(ofPath);
            continue;
        }

        var expression = [ODataExpression expressionWithString:operand error:error];

        if (!expression)
            return nil;

        var aggregate = [ODataAggregate aggregateOfExpression:expression method:method alias:alias error:error];

        if (!aggregate)
            return OISSyntax(error, text);

        aggregates.push(aggregate);
    }

    return aggregates;
}

// search, compute, orderby, top, skip, and the top and bottom kin.
+ (id)readOther:(CPString)name inside:(CPString)inside text:(CPString)text error:(@ref)error
{
    var t = [[self alloc] init];

    t._groupPaths = [];
    t._aggregates = [];

    var trimmed = OISTrimmed(inside);

    if (name === @"search")
    {
        t._kind = ODataApplySearch;
        t._search = [ODataSearchExpression searchWithString:trimmed error:error];

        return t._search ? t : nil;
    }

    if (name === @"compute" || name === @"orderby")
    {
        var query = @{},
            options;

        [query setObject:trimmed forKey:"$" + name];
        options = [ODataQueryOptions optionsWithQuery:query error:error];

        if (!options)
            return nil;

        t._kind = name === @"compute" ? ODataApplyCompute : ODataApplyOrderBy;
        t._compute = [options compute];
        t._orderBy = [options orderBy];

        return t;
    }

    if (name === @"top" || name === @"skip")
    {
        t._kind = name === @"top" ? ODataApplyTop : ODataApplySkip;
        t._number = OISNumber(trimmed);

        if (t._number == nil || t._number != Math.floor(t._number))
        {
            if (error)
                @deref(error) = OISApplyError(ODataIncrementalStoreErrorSyntax, name + " takes a count", text);

            return nil;
        }

        return t;
    }

    var parts = OISSplitTop(trimmed, ",");

    t._kind = ODataApplyTopBottom;
    t._method = name;
    t._number = parts.length == 2 ? OISNumber(parts[0]) : nil;

    if (t._number == nil && parts.length == 2)
    {
        t._numberExpression = [ODataExpression expressionWithString:parts[0] error:nil];

        if (t._numberExpression && [t._numberExpression kind] == ODataExpressionLiteral)
            t._numberExpression = nil;  // a negative one
    }

    t._expression = t._number != nil || t._numberExpression ? [ODataExpression expressionWithString:parts[1] error:error] : nil;

    if (!t._expression)
    {
        if (error && !@deref(error))
            @deref(error) = OISApplyError(ODataIncrementalStoreErrorSyntax, name + " takes a number and a value", text);

        return nil;
    }

    return t;
}

+ (id)orderByItems:(CPArray)items
{
    var t = [[self alloc] init];

    t._kind = ODataApplyOrderBy;
    t._groupPaths = [];
    t._aggregates = [];
    t._orderBy = [items copy];

    return t;
}

+ (id)computeItems:(CPArray)items
{
    var t = [[self alloc] init];

    t._kind = ODataApplyCompute;
    t._groupPaths = [];
    t._aggregates = [];
    t._compute = [items copy];

    return t;
}

// expand(Nav) or expand(Nav,filter(...)) (section 3.2.4): an item of one
// navigation property, with a filter at most; nil and an
// ODataIncrementalStoreErrorInvalidName for another (a path of more, *,
// $ref or $count, other options), nil for a nil item.
+ (id)expandWithItem:(ODataExpandItem)item error:(@ref)error
{
    if (!item)
        return nil;

    var written = [[item options] queryItemsWithError:nil],
        filterAtMost = written && (written.length == 0 || (written.length == 1 && written[0][0] === @"$filter"));

    if (!OISCheckName([[item path] count] == 1 && ![item isStar] && ![item isRef] && ![item isCount] && filterAtMost,
                      @"what expand() takes (one navigation property, with a filter at most)", [item description], error))
        return nil;

    var t = [[self alloc] init];

    t._kind = ODataApplyExpand;
    t._groupPaths = [];
    t._aggregates = [];
    t._expandItem = item;

    return t;
}

- (CPString)expansion
{
    return [_expandItem description];
}

+ (id)searchWith:(ODataSearchExpression)search
{
    if (!search)
        return nil;

    var t = [[self alloc] init];

    t._kind = ODataApplySearch;
    t._groupPaths = [];
    t._aggregates = [];
    t._search = search;

    return t;
}

+ (id)top:(int)count
{
    var t = [[self alloc] init];

    t._kind = ODataApplyTop;
    t._groupPaths = [];
    t._aggregates = [];
    t._number = count;

    return t;
}

+ (id)skip:(int)count
{
    var t = [self top:count];

    t._kind = ODataApplySkip;

    return t;
}

// ancestors or descendants (method) of the nodes of $root/hierarchy, by
// the qualifier, each input's node at nodePath; sequence picks the start.
// nil and an ODataIncrementalStoreErrorInvalidName for another method, a
// qualifier that is no OData identifier, or a path (the hierarchy's, the
// node's) that is empty or not identifiers and qualified names.
+ (id)hierarchical:(CPString)method hierarchy:(CPArray)hierarchy qualifier:(CPString)qualifier
          nodePath:(CPArray)nodePath sequence:(CPArray)sequence
       maxDistance:(int)maxDistance keepStart:(BOOL)keepStart error:(@ref)error
{
    if (!OISCheckName([[@"ancestors", @"descendants", @"traverse"] containsObject:method != nil ? method : @""],
                      @"a hierarchy transformation (ancestors, descendants or traverse)", method, error) ||
        !OISCheckPath(hierarchy, @"a hierarchy's path segment (an OData identifier or a qualified name)", NO, NO, error) ||
        !OISCheckName(OISIsODataIdentifier(qualifier), @"a hierarchy's qualifier (an OData identifier)", qualifier, error) ||
        !OISCheckPath(nodePath, @"a node path's segment (an OData identifier or a qualified name)", NO, NO, error))
        return nil;

    var t = [[self alloc] init];

    t._kind = ODataApplyHierarchy;
    t._groupPaths = [];
    t._aggregates = [];
    t._method = method;
    t._hierarchy = [hierarchy copy];
    t._qualifier = qualifier;
    t._nodePath = [nodePath copy];
    t._sequence = [sequence copy];
    t._number = maxDistance ? maxDistance : nil;
    t._keepStart = !!keepStart;

    return t;
}

+ (id)traverseHierarchy:(CPArray)hierarchy qualifier:(CPString)qualifier
               nodePath:(CPArray)nodePath postorder:(BOOL)postorder orderBy:(CPArray)orderBy
                  error:(@ref)error
{
    var t = [self hierarchical:@"traverse" hierarchy:hierarchy qualifier:qualifier nodePath:nodePath sequence:[]
                   maxDistance:0 keepStart:NO error:error];

    if (!t)
        return nil;

    t._sequence = nil;
    t._traversal = postorder ? @"postorder" : @"preorder";
    t._orderBy = [orderBy copy];

    return t;
}

// ancestors, descendants and traverse (section 6).
+ (id)readHierarchical:(CPString)name inside:(CPString)inside text:(CPString)text error:(@ref)error
{
    var parts = OISSplitTop(inside, ","),
        traverse = name === @"traverse",
        usage = traverse ? @"traverse takes $root/set, a qualifier, a path, preorder or postorder, and an ordering"
                         : name + " takes $root/set, a qualifier, a path, transformations, a distance and keep start",
        hierarchy = parts.length >= 4 && [parts[0] hasPrefix:@"$root/"] ? OISPath(parts[0].substring(6)) : nil,
        qualifier = parts.length >= 4 ? OISPath(parts[1]) : nil,
        nodePath = parts.length >= 4 ? OISPath(parts[2]) : nil;

    if (!hierarchy || [qualifier count] != 1 || parts[1].indexOf(".") != -1 || !nodePath)
    {
        if (error)
            @deref(error) = OISApplyError(ODataIncrementalStoreErrorSyntax, usage, text);

        return nil;
    }

    var t = [[self alloc] init];

    t._kind = ODataApplyHierarchy;
    t._groupPaths = [];
    t._aggregates = [];
    t._method = name;
    t._hierarchy = hierarchy;
    t._qualifier = parts[1];
    t._nodePath = nodePath;

    var rest = parts.slice(4);

    if (traverse)
    {
        if (parts[3] !== @"preorder" && parts[3] !== @"postorder")
        {
            if (error)
                @deref(error) = OISApplyError(ODataIncrementalStoreErrorSyntax, usage, text);

            return nil;
        }

        t._traversal = parts[3];

        if (rest.length)
        {
            var options = [ODataQueryOptions optionsWithQuery:@{ @"$orderby": rest.join(",") } error:error];

            if (!options)
                return nil;

            t._orderBy = [options orderBy];
        }

        return t;
    }

    // T: transformations, or a condition standing for filter(condition)
    // (the spec's example 56 writes Name eq 'US').
    var sequenceError = nil;

    t._sequence = [self transformationsWithString:parts[3] error:@ref(sequenceError)];

    if (!t._sequence)
    {
        var condition = [ODataExpression expressionWithString:parts[3] error:nil];

        if (!condition)
        {
            if (error)
                @deref(error) = sequenceError;

            return nil;
        }

        t._sequence = [[self filterWithExpression:condition]];
    }

    for (var i = 0; i < rest.length; i++)
    {
        var argument = rest[i],
            distance = parseInt(argument, 10);

        if (argument === @"keep start" && i + 1 == rest.length)
            t._keepStart = YES;
        else if (i == 0 && distance >= 1 && argument === String(distance))
            t._number = distance;
        else
        {
            if (error)
                @deref(error) = OISApplyError(ODataIncrementalStoreErrorSyntax, usage, text);

            return nil;
        }
    }

    return t;
}

+ (CPArray)transformationsWithString:(CPString)text error:(@ref)error
{
    var transformations = [],
        trimmed = OISTrimmed(text);

    if (![trimmed length])
    {
        if (error)
            @deref(error) = OISApplyError(ODataIncrementalStoreErrorSyntax, @"no transformation", text);

        return nil;
    }

    var steps = OISSplitTop(trimmed, "/");

    for (var s = 0; s < steps.length; s++)
    {
        var part = steps[s],
            name = nil;

        if (OISTrimmed(part) === @"identity")
        {
            var identity = [[self alloc] init];

            identity._kind = ODataApplyIdentity;
            identity._groupPaths = [];
            identity._aggregates = [];
            transformations.push(identity);
            continue;
        }

        var inside = OISCall(part, @ref(name));

        if (inside == nil)
        {
            if (error)
                @deref(error) = OISApplyError(ODataIncrementalStoreErrorSyntax, "\"" + part + "\" is not a transformation", text);

            return nil;
        }

        if (name === @"filter")
        {
            var expression = [ODataExpression expressionWithString:inside error:error];

            if (!expression)
                return nil;

            transformations.push([self filterWithExpression:expression]);
        }
        else if (name === @"aggregate")
        {
            var aggregates = [self aggregatesIn:inside text:text error:error];

            if (!aggregates)
                return nil;

            transformations.push([self aggregateWith:aggregates]);
        }
        else if (name === @"groupby")
        {
            var groupParts = OISSplitTop(inside, ","),
                list = groupParts[0];

            if (![list hasPrefix:@"("] || ![list hasSuffix:@")"] || groupParts.length > 2)
            {
                if (error)
                    @deref(error) = OISApplyError(ODataIncrementalStoreErrorSyntax, @"groupby takes (paths) and an aggregate", text);

                return nil;
            }

            var paths = [],
                items = OISSplitTop(list.substring(1, list.length - 1), ",");

            for (var i = 0; i < items.length; i++)
            {
                var item = items[i];

                if ([item hasPrefix:@"rollup("] || item === @"$all")
                {
                    if (error)
                        @deref(error) = OISApplyError(ODataIncrementalStoreErrorUnsupportedExpression, @"rollup is not supported", text);

                    return nil;
                }

                var groupPath = OISPath(item);

                if (!groupPath)
                {
                    if (error)
                        @deref(error) = OISApplyError(ODataIncrementalStoreErrorSyntax, "\"" + item + "\" is not a property path", text);

                    return nil;
                }

                paths.push(groupPath);
            }

            if (groupParts.length < 2)
            {
                var plain = [self groupByPaths:paths aggregates:[] error:error];

                if (!plain)
                    return OISSyntax(error, text);

                transformations.push(plain);
                continue;
            }

            // The transformations applied to each group: one aggregate, the
            // usual case, or any sequence (section 3.2.3).
            var sequence = [self transformationsWithString:groupParts[1] error:error];

            if (!sequence)
                return nil;

            var only = sequence.length == 1 ? sequence[0] : nil,
                grouped = only && [only kind] == ODataApplyAggregate ? [self groupByPaths:paths aggregates:[only aggregates] error:error]
                                                                     : [self groupByPaths:paths sequence:sequence error:error];

            if (!grouped)
                return OISSyntax(error, text);

            transformations.push(grouped);
        }
        else if ([[@"search", @"compute", @"orderby", @"top", @"skip", @"topcount", @"topsum", @"toppercent",
                   @"bottomcount", @"bottomsum", @"bottompercent"] containsObject:name])
        {
            var other = [self readOther:name inside:inside text:text error:error];

            if (!other)
                return nil;

            transformations.push(other);
        }
        else if (name === @"concat")
        {
            // Each argument a sequence of its own, on the same input.
            var branches = [],
                branchTexts = OISSplitTop(inside, ",");

            for (var i = 0; i < branchTexts.length; i++)
            {
                var branch = [self transformationsWithString:branchTexts[i] error:error];

                if (!branch)
                    return nil;

                branches.push(branch);
            }

            if (branches.length < 2)
            {
                if (error)
                    @deref(error) = OISApplyError(ODataIncrementalStoreErrorSyntax, @"concat takes two sequences or more", text);

                return nil;
            }

            var concat = [[self alloc] init];

            concat._kind = ODataApplyConcat;
            concat._groupPaths = [];
            concat._aggregates = [];
            concat._branches = branches;
            transformations.push(concat);
        }
        else if (name === @"expand")
        {
            // expand(Nav) or expand(Nav, filter(...)): as $expand=Nav($filter=...).
            var expandParts = OISSplitTop(inside, ","),
                expandPath = OISPath(expandParts[0]),
                inner = nil,
                filter = expandParts.length == 2 ? OISCall(expandParts[1], @ref(inner)) : nil;

            if ([expandPath count] != 1 || expandParts.length > 2 || (expandParts.length == 2 && (filter == nil || inner !== @"filter")))
            {
                if (error)
                    @deref(error) = OISApplyError(expandParts.length == 2 && inner === @"expand" ? ODataIncrementalStoreErrorUnsupportedExpression
                                                                                                 : ODataIncrementalStoreErrorSyntax,
                                                  @"expand takes a navigation property and a filter", text);

                return nil;
            }

            // The filter read as an expression, and the expansion built of it:
            // nothing of the text goes out as it came.
            var options = [[ODataMutableQueryOptions alloc] init];

            if (filter != nil)
            {
                [options setFilter:[ODataExpression expressionWithString:filter error:error]];

                if (![options filter])
                    return nil;
            }

            var expandItem = [ODataExpandItem itemWithPath:expandPath options:options error:error],
                expand = expandItem ? [self expandWithItem:expandItem error:error] : nil;

            if (!expand)
                return OISSyntax(error, text);

            transformations.push(expand);
        }
        else if (name === @"join" || name === @"outerjoin")
        {
            // join(p as alias) or join(p as alias,transformations).
            var joinParts = OISSplitTop(inside, ","),
                first = joinParts[0],
                as = OISLastTopWord(first, @"as"),
                joinPath = as == CPNotFound ? nil : OISPath(OISTrimmed(first.substring(0, as))),
                alias = as == CPNotFound ? nil : OISTrimmed(first.substring(as + 4));

            if (!joinPath || [OISPath(alias != nil ? alias : @"") count] != 1 || joinParts.length > 2)
            {
                if (error)
                    @deref(error) = OISApplyError(ODataIncrementalStoreErrorSyntax, name + " takes a path as an alias, and transformations", text);

                return nil;
            }

            var joined = nil;

            if (joinParts.length == 2)
            {
                joined = [self transformationsWithString:joinParts[1] error:error];

                if (!joined)
                    return nil;
            }

            var join = [[self alloc] init];

            join._kind = ODataApplyJoin;
            join._groupPaths = [];
            join._aggregates = [];
            join._joinPath = joinPath;
            join._alias = alias;
            join._outer = name === @"outerjoin";
            join._sequence = joined;
            transformations.push(join);
        }
        else if ([[@"ancestors", @"descendants", @"traverse"] containsObject:name])
        {
            var hierarchical = [self readHierarchical:name inside:inside text:text error:error];

            if (!hierarchical)
                return nil;

            transformations.push(hierarchical);
        }
        else if (name === @"nest")
        {
            if (error)
                @deref(error) = OISApplyError(ODataIncrementalStoreErrorUnsupportedExpression, name + " is not supported", text);

            return nil;
        }
        else
        {
            if (error)
                @deref(error) = OISApplyError(ODataIncrementalStoreErrorSyntax, name + " is not a transformation", text);

            return nil;
        }
    }

    return transformations;
}

@end

#pragma mark - Evaluating

var OISAggregationMethods = nil;

var OISDecimal = function(n)
{
    // (CPNumber's -decimalValue is not implemented in Cappuccino: by its text.)
    return [n isKindOfClass:[CPDecimalNumber class]] ? n : [CPDecimalNumber decimalNumberWithString:String(n)];
};

// PORT: JavaScript has one number type, so a number is real when it is not
// whole: a whole double (2.0) is summed and averaged as an integer is, to
// a CPDecimalNumber.
var OISIsReal = function(n)
{
    if ([n isKindOfClass:[CPDecimalNumber class]])
        return NO;

    return typeof n === "number" && !Number.isInteger(n);
};

// A value, or each of a collection's (to-many relationships reached on
// the way), nulls left out.
var OISAddValues = function(values, value)
{
    if (value == nil || value === [CPNull null])
        return;

    if ([value isKindOfClass:[CPSet class]] || [value isKindOfClass:[CPArray class]] || [value isKindOfClass:[CPOrderedSet class]])
    {
        var members = [value objectEnumerator],
            member;

        while ((member = [members nextObject]) != nil)
            OISAddValues(values, member);

        return;
    }

    values.push(value);
};

// CAPPUCCINO: a CPSet tells its members by their UID, and equal
// CPDecimalNumbers (and CPDates) have each a UID of their own, so a CPSet
// of them counts every one. How many of values are different, by -isEqual:.
var OISCountDistinct = function(values)
{
    var plain = new Set(),
        others = [];

    for (var i = 0; i < values.length; i++)
    {
        var value = values[i],
            type = typeof value;

        if (type === "string" || type === "number" || type === "boolean")
        {
            plain.add(type + ":" + value);
            continue;
        }

        var seen = NO;

        for (var j = 0; j < others.length && !seen; j++)
            seen = [others[j] isEqual:value];

        if (!seen)
            others.push(value);
    }

    return plain.size + others.length;
};

// PORT: a CPDictionary's keys are strings, so a group is not found by its
// key (an array of values) as ODataKit's NSDictionary finds it: a key of
// strings, numbers, booleans and nulls is known by this text of it, and
// any other (nil here) by -isEqual: among the groups.
var OISGroupSignature = function(key)
{
    var parts = [];

    for (var i = 0; i < key.length; i++)
    {
        var value = key[i],
            type = typeof value;

        if (type === "string" || type === "number" || type === "boolean")
            parts.push(type.charAt(0) + value);
        else if (value === [CPNull null])
            parts.push("0");
        else
            return nil;
    }

    return JSON.stringify(parts);
};

// CAPPUCCINO: CPPredicate has no +predicateWithBlock:. A predicate that is
// a function of the object evaluated.
@implementation OISBlockPredicate : CPPredicate
{
    Function _block;
}

+ (id)predicateWithBlock:(Function)block
{
    var predicate = [[self alloc] init];

    predicate._block = block;

    return predicate;
}

- (BOOL)evaluateWithObject:(id)object
{
    return _block(object, nil);
}

- (BOOL)evaluateWithObject:(id)object substitutionVariables:(CPDictionary)variables
{
    return _block(object, variables);
}

- (CPString)predicateFormat
{
    return @"BLOCKPREDICATE";
}

@end

var OISRowOperand = function(e, error)
{
    if ([e kind] == ODataExpressionLiteral)
        return [CPExpression expressionForConstantValue:[e value] === [CPNull null] ? nil : [e value]];

    var path = [e memberPath];

    if ([e kind] == ODataExpressionMember && [path count])
        return [CPExpression expressionForKeyPath:[path componentsJoinedByString:@"."]];

    if (error)
        @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedExpression, [e description] + " over aggregated rows");

    return nil;
};

@implementation ODataAggregation : CPObject

// The methods it computes: sum, min, max, average, countdistinct.
+ (CPSet)methods
{
    if (!OISAggregationMethods)
        OISAggregationMethods = [CPSet setWithObjects:@"sum", @"min", @"max", @"average", @"countdistinct", nil];

    return OISAggregationMethods;
}

// A key path's values in objects: a collection's each, nulls left out.
+ (CPArray)valuesAtKeyPath:(CPString)keyPath inObjects:(CPArray)objects
{
    var values = [];

    for (var i = 0; objects && i < objects.length; i++)
        OISAddValues(values, [objects[i] valueForKeyPath:keyPath]);

    return values;
}

+ (id)aggregate:(ODataAggregate)aggregate over:(CPArray)objects
{
    if ([aggregate path] == nil)
        return objects.length;

    var keyPath = [[aggregate path] componentsJoinedByString:@"."],
        values = [];

    for (var i = 0; i < objects.length; i++)
        OISAddValues(values, [objects[i] valueForKeyPath:keyPath]);

    if ([aggregate isCount])
        return values.length;

    var method = [aggregate method];

    if (method === @"countdistinct")
        return OISCountDistinct(values);

    if (!values.length)
        return [CPNull null];

    if (method === @"min" || method === @"max")
    {
        var best = values[0],
            min = method === @"min";

        for (var i = 0; i < values.length; i++)
        {
            var order = [values[i] compare:best];

            if ((min && order == CPOrderedAscending) || (!min && order == CPOrderedDescending))
                best = values[i];
        }

        return best;
    }

    // sum and average: of numbers, exactly unless one is a double.
    var real = NO;

    for (var i = 0; i < values.length; i++)
    {
        if (![values[i] isKindOfClass:[CPNumber class]])
            return [CPNull null];

        if (OISIsReal(values[i]))
            real = YES;
    }

    if (real)
    {
        var realTotal = 0;

        for (var i = 0; i < values.length; i++)
            realTotal += [values[i] doubleValue];

        return method === @"average" ? realTotal / values.length : realTotal;
    }

    var total = [CPDecimalNumber zero];

    for (var i = 0; i < values.length; i++)
        total = [total decimalNumberByAdding:OISDecimal(values[i])];

    if (method === @"average")
        return [total decimalNumberByDividingBy:OISDecimal(values.length)];

    return total;
}

// Objects (anything answering key paths) grouped by the values at
// keyPaths, first seen first, and aggregated: one dictionary per group,
// each key path to its value (CPNull for none), each aggregate's alias to
// its value. An aggregate's path is a key path's components. sum, min,
// max and average leave out nulls and are CPNull over none; sum and
// average of integers and decimals are CPDecimalNumbers; $count and
// countdistinct are numbers. No key paths: one dictionary, even for no
// objects. A key path through a to-many relationship reaches all its
// members' values (a collection's values are each a value); a $count of a
// path counts them.
+ (CPArray)groupObjects:(CPArray)objects byKeyPaths:(CPArray)keyPaths aggregates:(CPArray)aggregates
{
    return [self groupObjects:objects byKeyPaths:keyPaths aggregates:aggregates custom:nil];
}

// The same, custom aggregates and custom methods valued by custom, a
// function given the aggregate and the group's objects (nil for null).
+ (CPArray)groupObjects:(CPArray)objects byKeyPaths:(CPArray)keyPaths aggregates:(CPArray)aggregates
                 custom:(Function)custom
{
    var order = [],            // each group's key, first seen first
        groups = [],           // each group's objects, as order
        placed = new Map(),    // a key's signature -> its place in order
        unplaced = [];         // the places of the keys that have none

    for (var i = 0; objects && i < objects.length; i++)
    {
        var object = objects[i],
            key = [];

        for (var k = 0; keyPaths && k < keyPaths.length; k++)
        {
            var value = [object valueForKeyPath:keyPaths[k]];

            key.push(value != nil ? value : [CPNull null]);
        }

        var signature = OISGroupSignature(key),
            place = -1;

        if (signature != nil)
            place = placed.has(signature) ? placed.get(signature) : -1;
        else
        {
            for (var u = 0; u < unplaced.length && place < 0; u++)
            {
                if ([order[unplaced[u]] isEqual:key])
                    place = unplaced[u];
            }
        }

        if (place < 0)
        {
            place = order.length;
            order.push(key);
            groups.push([]);

            if (signature != nil)
                placed.set(signature, place);
            else
                unplaced.push(place);
        }

        groups[place].push(object);
    }

    if (![keyPaths count] && !order.length)
    {
        order.push([]);
        groups.push([]);
    }

    var rows = [];

    for (var g = 0; g < order.length; g++)
    {
        var row = @{};

        for (var k = 0; keyPaths && k < keyPaths.length; k++)
            [row setObject:order[g][k] forKey:keyPaths[k]];

        for (var a = 0; aggregates && a < aggregates.length; a++)
        {
            var aggregate = aggregates[a];

            if ([aggregate isCustom])
            {
                var valued = custom ? custom(aggregate, groups[g]) : nil;

                [row setObject:valued != nil ? valued : [CPNull null] forKey:[aggregate alias]];
                continue;
            }

            [row setObject:[self aggregate:aggregate over:groups[g]] forKey:[aggregate alias]];
        }

        rows.push(row);
    }

    return rows;
}

// An expression's value with a grouped row (nested dictionaries): a
// literal, a path in the row, and add, sub, mul, div and minus of those.
// nil, with the reason, for anything else.
//
// isdefined(path), in a predicate over grouped rows: whether the row has
// that property at all (null or not), which it does not once it has been
// aggregated away.
+ (id)valueOfExpression:(ODataExpression)e inRow:(id)row error:(@ref)error
{
    if ([e kind] == ODataExpressionLiteral)
        return [e value];

    var path = [e memberPath];

    if ([e kind] == ODataExpressionMember && [path count])
    {
        var value = row;

        for (var i = 0; i < path.length; i++)
            value = [value isKindOfClass:[CPDictionary class]] ? [value objectForKey:path[i]] : [value valueForKey:path[i]];

        return value != nil ? value : [CPNull null];
    }

    var negate = [e kind] == ODataExpressionUnary && [e name] === @"-",
        arithmetic = [e kind] == ODataExpressionBinary && [[@"add", @"sub", @"mul", @"div", @"divby"] containsObject:[e name]];

    if (negate || arithmetic)
    {
        var l = [self valueOfExpression:negate ? [e operand] : [e left] inRow:row error:error],
            r = negate ? -1 : (l != nil ? [self valueOfExpression:[e right] inRow:row error:error] : nil);

        if (l == nil || r == nil)
            return nil;

        if (![l isKindOfClass:[CPNumber class]] || ![r isKindOfClass:[CPNumber class]])
            return [CPNull null];

        var op = negate ? @"mul" : [e name];

        // Decimals stay decimal; anything else is a double.
        if ([l isKindOfClass:[CPDecimalNumber class]] || [r isKindOfClass:[CPDecimalNumber class]])
        {
            var decimalA = OISDecimal(l),
                decimalB = OISDecimal(r);

            if (op === @"add")
                return [decimalA decimalNumberByAdding:decimalB];

            if (op === @"sub")
                return [decimalA decimalNumberBySubtracting:decimalB];

            if (op === @"mul")
                return [decimalA decimalNumberByMultiplyingBy:decimalB];

            return [decimalB isEqual:[CPDecimalNumber zero]] ? [CPNull null] : [decimalA decimalNumberByDividingBy:decimalB];
        }

        var a = [l doubleValue],
            b = [r doubleValue];

        if (op === @"add")
            return a + b;

        if (op === @"sub")
            return a - b;

        if (op === @"mul")
            return a * b;

        return b == 0 ? [CPNull null] : a / b;
    }

    if (error)
        @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedExpression, [e description] + " over aggregated rows");

    return nil;
}

// topcount, topsum, toppercent, bottomcount, bottomsum, bottompercent
// (section 3.2): the rows with the largest (smallest) values, as many as
// the count, or as make up the sum or the percent of the whole sum;
// values given in the order of the rows.
+ (CPArray)rows:(CPArray)rows values:(CPArray)values method:(CPString)method number:(double)number
{
    var top = [method hasPrefix:@"top"],
        indexes = [];

    for (var i = 0; i < rows.length; i++)
    {
        if ([values[i] isKindOfClass:[CPNumber class]])
            indexes.push(i);  // a null is none of them
    }

    indexes.sort(function(a, b)
    {
        var order = [values[a] compare:values[b]];

        return top ? -order : order;
    });

    var whole = 0;

    for (var i = 0; i < indexes.length; i++)
        whole += [values[indexes[i]] doubleValue];

    var goal = [method hasSuffix:@"percent"] ? whole * number / 100.0 : number,
        out = [],
        sum = 0;

    for (var i = 0; i < indexes.length; i++)
    {
        if ([method hasSuffix:@"count"])
        {
            if (out.length >= Math.floor(number))
                break;
        }
        else if (sum >= goal)
            break;

        out.push(rows[indexes[i]]);
        sum += [values[indexes[i]] doubleValue];
    }

    return out;
}

// An expression over the members of rows (dictionaries, nested for a
// path: Category/CategoryName is Category.CategoryName) as a predicate:
// comparisons with literals, and, or, not. nil with
// ODataIncrementalStoreErrorUnsupportedExpression for anything more.
+ (CPPredicate)predicateForExpression:(ODataExpression)e error:(@ref)error
{
    if ([e kind] == ODataExpressionUnary && [e name] === @"not")
    {
        var inner = [self predicateForExpression:[e operand] error:error];

        return inner ? [CPCompoundPredicate notPredicateWithSubpredicate:inner] : nil;
    }

    if ([e kind] == ODataExpressionBinary && ([e name] === @"and" || [e name] === @"or"))
    {
        var leftPredicate = [self predicateForExpression:[e left] error:error],
            rightPredicate = leftPredicate ? [self predicateForExpression:[e right] error:error] : nil;

        if (!rightPredicate)
            return nil;

        return [e name] === @"and" ? [CPCompoundPredicate andPredicateWithSubpredicates:[leftPredicate, rightPredicate]]
                                   : [CPCompoundPredicate orPredicateWithSubpredicates:[leftPredicate, rightPredicate]];
    }

    if ([e kind] == ODataExpressionCall && [e name] === @"isdefined")
    {
        var path = [[e arguments] count] == 1 ? [[e arguments][0] memberPath] : nil;

        if (![path count])
        {
            if (error)
                @deref(error) = OISError(ODataIncrementalStoreErrorSyntax, @"isdefined takes a property path");

            return nil;
        }

        // Defined: the row has the property, null or not.
        return [OISBlockPredicate predicateWithBlock:function(row, bindings)
        {
            var at = row;

            for (var i = 0; i < path.length; i++)
            {
                if (![at isKindOfClass:[CPDictionary class]] || [at objectForKey:path[i]] == nil)
                    return NO;

                at = [at objectForKey:path[i]];
            }

            return YES;
        }];
    }

    var operators = { "eq": CPEqualToPredicateOperatorType, "ne": CPNotEqualToPredicateOperatorType,
                      "gt": CPGreaterThanPredicateOperatorType, "ge": CPGreaterThanOrEqualToPredicateOperatorType,
                      "lt": CPLessThanPredicateOperatorType, "le": CPLessThanOrEqualToPredicateOperatorType },
        type = [e kind] == ODataExpressionBinary && Object.prototype.hasOwnProperty.call(operators, [e name]) ? operators[[e name]] : nil;

    if (type == nil)
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedExpression, [e description] + " over aggregated rows");

        return nil;
    }

    var left = OISRowOperand([e left], error),
        right = left ? OISRowOperand([e right], error) : nil;

    if (!right)
        return nil;

    return [CPComparisonPredicate predicateWithLeftExpression:left rightExpression:right modifier:CPDirectPredicateModifier
                                                         type:type options:0];
}

@end
