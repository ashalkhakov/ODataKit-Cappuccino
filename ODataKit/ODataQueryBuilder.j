/*
 * ODataQueryBuilder.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataIncrementalStore/ODataQueryBuilder.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>

@import "ODataError.j"
@import "ODataExpression.j"
@import "ODataApply.j"
@import "ODataPropertyMapper.j"
@import "ODataResourceIdentifier.j"
@import "ODataPredicateTranslator.j"
@import "ODataSearchPredicate.j"
@import "ODataTemporalPredicate.j"

// LATER: ODataFunctionExpression (ODataFunctionExpression.j, which has
// ODataSortDescriptor). It is asked for by name before it is named, so this
// file loads without it.
@class ODataSortDescriptor
@class ODataSchema
@class ODataSchemaEntityType

@global OISIsKeyPathExpression
@global OISKeyPathOfExpression

var OISPercentEncode = function(/* CPString */ value)
{
    if (![value length])
        return @"";

    /* Portable RFC 3986 unreserved encoder. Avoids URLQueryAllowedCharacterSet,
       which is missing on some gnustep-base versions. */
    // PORT: encodeURIComponent() writes the UTF-8 bytes of everything but
    // the unreserved characters and ! * ' ( ), which are written here.
    try
    {
        return encodeURIComponent(value).replace(/[!*'()]/g, function(c)
        {
            return @"%" + c.charCodeAt(0).toString(16).toUpperCase();
        });
    }
    catch (e)
    {
        // Half of a surrogate pair: no UTF-8, as -dataUsingEncoding: has none.
        return @"";
    }
};

// $select items of paths as OData writes them (Name, Zoo.Lion/MaxRoar).
var OISSelectItems = function(/* CPArray */ paths, /* @ref */ error)
{
    var items = [CPMutableArray array];

    for (var i = 0; i < [paths count]; i++)
    {
        var item = [ODataSelectItem itemWithPath:[paths[i] componentsSeparatedByString:@"/"] error:error];

        if (!item)
            return nil;

        [items addObject:item];
    }

    return items;
};

var OISCollectCalls = function(/* ODataExpression */ e, /* CPMutableSet */ into)
{
    if (!e)
        return;

    if ([e kind] == ODataExpressionCall && ![e aggregate] && [e name].indexOf(".") == -1)
        [into addObject:[e name]];

    if ([e aggregate])
        [into addObject:@"aggregate"];

    if ([e kind] == ODataExpressionCall && [[e name] hasPrefix:@"Org.OData.Aggregation.V1."])
        [into addObject:[e name]];

    OISCollectCalls([e operand], into);
    OISCollectCalls([e left], into);
    OISCollectCalls([e right], into);
    OISCollectCalls([e body], into);

    var positional = [e arguments],
        named = [[e namedArguments] allValues];

    for (var i = 0; i < [positional count]; i++)
        OISCollectCalls(positional[i], into);

    for (var i = 0; i < [named count]; i++)
        OISCollectCalls(named[i], into);
};

// The predicate without those of a class ANDed at its top (searches,
// application time), which go into found: a search as its expression.
var OISWithout = function(/* CPPredicate */ predicate, /* Class */ cls, /* CPMutableArray */ found)
{
    if ([predicate isKindOfClass:cls])
    {
        [found addObject:[predicate isKindOfClass:[ODataSearchPredicate class]] ? [predicate search] : predicate];

        return nil;
    }

    if ([predicate isKindOfClass:[CPCompoundPredicate class]] &&
        [predicate compoundPredicateType] == CPAndPredicateType)
    {
        var rest = [CPMutableArray array],
            subpredicates = [predicate subpredicates];

        for (var i = 0; i < [subpredicates count]; i++)
        {
            var left = OISWithout(subpredicates[i], cls, found);

            if (left)
                [rest addObject:left];
        }

        if (![rest count])
            return nil;

        return [rest count] == 1 ? [rest firstObject] : [CPCompoundPredicate andPredicateWithSubpredicates:rest];
    }

    return predicate;
};

var OISWithoutSearches = function(/* CPPredicate */ predicate, /* CPMutableArray */ searches)
{
    return OISWithout(predicate, [ODataSearchPredicate class], searches);
};

var OISAllOf = function(/* CPArray */ searches)
{
    var search = [searches firstObject];

    for (var i = 1; i < [searches count]; i++)
        search = [ODataSearchExpression searchWithKind:ODataSearchAnd text:nil left:search right:searches[i] error:nil];

    return search;
};

// A resource path's names are written as they are, so each is checked as
// the expression builders check theirs: an entity set's or a navigation
// property's (an OData identifier), a cast's (a qualified name), a key's.
var OISPathName = function(/* CPString */ name, /* CPString */ what, /* BOOL */ qualified, /* @ref */ error)
{
    if (ODataIsIdentifier(name) || (qualified && ODataIsQualifiedName(name)))
        return YES;

    if (error)
        @deref(error) = OISError(ODataIncrementalStoreErrorInvalidName, [CPString stringWithFormat:@"\"%@\" is not %@", name || @"(nil)", what]);

    return NO;
};

// Set, or Set/NS.Type: the collection a fetch reads.
var OISCollectionPath = function(/* CPString */ path, /* @ref */ error)
{
    var segments = [path componentsSeparatedByString:@"/"];

    for (var i = 0; i < [segments count]; i++)
    {
        if (!OISPathName(segments[i], i ? @"a type cast in a resource path (a qualified name)" : @"an entity set's name (an OData identifier)", i > 0, error))
            return NO;
    }

    return YES;
};

// An identifier's entity set (a path, as a collection's), and its keys'
// names (written when there are several).
var OISIdentifierNames = function(/* ODataResourceIdentifier */ identifier, /* @ref */ error)
{
    if (!OISCollectionPath([identifier entitySet] || @"", error))
        return NO;

    var keys = [[identifier keys] allKeys];

    for (var i = 0; i < [keys count]; i++)
    {
        if (!OISPathName(keys[i], @"a key property's name (an OData identifier)", NO, error))
            return NO;
    }

    return YES;
};

// A literal a grouped row's value is compared with: a number, a string, a
// boolean or null; nil for anything else.
var OISGroupedLiteral = function(/* id */ value)
{
    if (value === nil || value === undefined || value === [CPNull null])
        return @"null";

    if ([value isKindOfClass:[CPString class]])
        return [CPString stringWithFormat:@"'%@'", [value stringByReplacingOccurrencesOfString:@"'" withString:@"''"]];

    if (![value isKindOfClass:[CPNumber class]])
        return nil;

    // A boolean, as YES and predicateWithFormat:'s YES are: a boolean of
    // JavaScript's (as ODataValue tells it), which no number is.
    if (typeof value === "boolean")
        return value ? @"true" : @"false";

    if ([value isKindOfClass:[CPDecimalNumber class]])
        return [value description];

    var d = [value doubleValue];

    if (isNaN(d) || !isFinite(d))
        return nil;

    return [value stringValue];
};

@implementation ODataQueryBuilder : CPObject
{
    ODataPropertyMapper _mapper @accessors(property=mapper);
    // Handed to the predicate translator; see ODataPredicateTranslator.
    Function            _keysForObjectID @accessors(property=keysForObjectID);
    CPURL               _serviceRoot @accessors(property=serviceRoot);
    // Address entities as Products/1 rather than Products(1); see
    // -[ODataResourceIdentifier pathWithKeyAsSegment:].
    BOOL                _keyAsSegment @accessors(property=keyAsSegment);
    // The OData version $filter is written in; see ODataPredicateTranslator.
    CPString            _version @accessors(property=version);
}

- (id)initWithMapper:(ODataPropertyMapper)mapper serviceRoot:(CPURL)serviceRoot
{
    self = [super init];

    if (!self)
        return nil;

    _mapper = mapper;
    _serviceRoot = [serviceRoot copy];
    _keyAsSegment = NO;

    return self;
}

// The service root, a path from it, and query options by name, their
// values percent-encoded; nil, and why, when that is no URL.
- (CPURL)composePath:(CPString)path query:(CPArray)items error:(@ref)error
{
    var root = [_serviceRoot absoluteString] || @"";

    if ([root length] && ![root hasSuffix:@"/"])
        root = root + @"/";

    var s = root + path;

    if ([items count])
    {
        s += @"?";

        var parts = [CPMutableArray array];

        for (var i = 0; i < [items count]; i++)
        {
            var pair = items[i],
                name = pair[0],
                value = [pair count] > 1 ? pair[1] : @"";

            [parts addObject:name + @"=" + OISPercentEncode(value)];
        }

        s += [parts componentsJoinedByString:@"&"];
    }

    var url = [CPURL URLWithString:s];

    if (!url)
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorTransport, [CPString stringWithFormat:@"Could not build URL for %@", path]);

        return nil;
    }

    return url;
}

// Whether the entity's set can be searched (Capabilities.SearchRestrictions).
- (BOOL)searches:(CPEntityDescription)entity
{
    var schema = [_mapper schema];

    if (!schema)
        return YES;

    var root = entity;

    while ([root superentity])
        root = [root superentity];

    var restrictions = [schema capability:@"Capabilities.SearchRestrictions" forEntitySet:[_mapper entitySetForEntity:root]];

    return !([restrictions isKindOfClass:[CPDictionary class]] && [restrictions objectForKey:@"Searchable"] === NO);
}

// Whether the service has Data Aggregation for the entity's set
// (Aggregation.ApplySupported, or the container's ApplySupportedDefaults;
// null for either is none), and so aggregate() in $filter and $orderby.
- (BOOL)aggregates:(CPEntityDescription)entity
{
    var schema = [_mapper schema];

    if (!schema)
        return NO;

    var root = entity;

    while ([root superentity])
        root = [root superentity];

    var apply = [schema capability:@"Aggregation.ApplySupported" forEntitySet:[_mapper entitySetForEntity:root]],
        defaults = [schema containerName] ? [schema annotation:@"Aggregation.ApplySupportedDefaults" forTarget:[schema containerName]] : nil;

    if (apply === [CPNull null] || defaults === [CPNull null])
        return NO;

    return apply != nil || defaults != nil;
}

// Whether the service expands this navigation property of the entity's
// set (Capabilities.ExpandRestrictions): an expansion only saves requests,
// so one it refuses is left out.
- (BOOL)expands:(CPString)wire entity:(CPEntityDescription)entity
{
    var schema = [_mapper schema];

    if (!schema)
        return YES;

    var root = entity;

    while ([root superentity])
        root = [root superentity];

    var restrictions = [schema capability:@"Capabilities.ExpandRestrictions" forEntitySet:[_mapper entitySetForEntity:root]];

    if (![restrictions isKindOfClass:[CPDictionary class]])
        return YES;

    if ([restrictions objectForKey:@"Expandable"] === NO)
        return NO;

    var paths = [[restrictions objectForKey:@"NonExpandableProperties"] isKindOfClass:[CPArray class]] ? [restrictions objectForKey:@"NonExpandableProperties"] : [];

    for (var i = 0; i < [paths count]; i++)
    {
        var path = paths[i],
            name = [path isKindOfClass:[CPDictionary class]] ? [path objectForKey:@"$NavigationPropertyPath"] : path;

        if ([name isEqual:wire])
            return NO;
    }

    return YES;
}

// Nav($select=Key) for each to-one relationship not already expanded.
// Core Data asks for every to-one relationship as soon as a fault fires,
// and a row does not name its related entities; without this, firing N
// faults costs N more requests. A service that ignores the nested $select
// sends the whole related entity, which is cached too. A subentity's own
// behind its type's cast, Ns.Type/Nav($select=Key) (#49): a row of that
// type brings it, the others nothing.
- (CPArray)toOneKeyExpansionsForEntity:(CPEntityDescription)entity except:(CPSet)expanded error:(@ref)error
{
    var out = [CPMutableArray array];

    if (![self addToOneKeyExpansionsOf:entity cast:nil except:expanded root:entity into:out error:error])
        return nil;

    return out;
}

- (BOOL)addToOneKeyExpansionsOf:(CPEntityDescription)entity
                           cast:(CPString)cast
                         except:(CPSet)expanded
                           root:(CPEntityDescription)root
                           into:(CPMutableArray)out
                          error:(@ref)error
{
    var names = [[[entity relationshipsByName] allKeys] sortedArrayUsingSelector:@selector(compare:)];

    for (var i = 0; i < [names count]; i++)
    {
        var name = names[i],
            rel = [[entity relationshipsByName] objectForKey:name];

        // A subentity's inherited ones are its base's, expanded already.
        if (cast && [[[entity superentity] relationshipsByName] objectForKey:name])
            continue;

        // One the service does not serve is kept by the store, not read.
        if ([rel isToMany] || ![rel destinationEntity] || ![_mapper servesProperty:rel])
            continue;

        var wire = [_mapper propertyForRelationship:rel];

        if ([expanded containsObject:cast ? cast + @"/" + wire : wire] || ![self expands:wire entity:root])
            continue;

        var keys = [CPMutableArray array],
            keyAttributes = [_mapper keyAttributesForEntity:[rel destinationEntity]];

        for (var k = 0; k < [keyAttributes count]; k++)
        {
            var item = [ODataSelectItem itemWithPath:[[_mapper propertyForAttribute:keyAttributes[k]]] error:error];

            if (!item)
                return NO;

            [keys addObject:item];
        }

        if (![keys count])
            continue;

        var options = [[ODataMutableQueryOptions alloc] init];

        [options setSelect:keys];

        var item = [ODataExpandItem itemWithPath:cast ? [cast, wire] : [wire] options:options error:error];

        if (!item)
            return NO;

        [out addObject:item];
    }

    // Only a subentity whose type the service names ($metadata), as $select's.
    if (![_mapper schema])
        return YES;

    var subentities = [[entity subentities] sortedArrayUsingDescriptors:[[CPSortDescriptor sortDescriptorWithKey:@"name" ascending:YES]]];

    for (var i = 0; i < [subentities count]; i++)
    {
        var subentity = subentities[i],
            qualified = [_mapper entityTypeForEntity:subentity] ? [_mapper qualifiedTypeForEntity:subentity] : nil;

        if (qualified && ![self addToOneKeyExpansionsOf:subentity cast:qualified except:expanded root:root into:out error:error])
            return NO;
    }

    return YES;
}

// $select for rows read as objects: the attributes the model has that the
// service's type has too, and each subentity's own behind its type cast
// (Zoo.Lion/MaxRoar), so a service sends nothing the store would drop.
// *select nil, for every property, without $metadata, when a subentity
// names no type, when the set's Capabilities.SelectSupport says it has
// none, or for an open type, whose dynamic properties no $select can name
// ahead. NO, and the error, for a name that cannot be written.
- (BOOL)select:(@ref)select forEntity:(CPEntityDescription)entity error:(@ref)error
{
    @deref(select) = nil;

    var schema = [_mapper schema];

    if (!schema)
        return YES;

    var root = entity;

    while ([root superentity])
        root = [root superentity];

    var support = [schema capability:@"Capabilities.SelectSupport" forEntitySet:[_mapper entitySetForEntity:root]];

    if ([support isKindOfClass:[CPDictionary class]] && [support objectForKey:@"Supported"] === NO)
        return YES;

    var names = [CPMutableArray array];

    if (![self select:entity cast:nil into:names] || ![names count])
        return YES;

    @deref(select) = OISSelectItems(names, error);

    return @deref(select) != nil;
}

- (BOOL)select:(CPEntityDescription)entity cast:(CPString)cast into:(CPMutableArray)names
{
    var type = [_mapper entityTypeForEntity:entity];

    if (!type)
        return NO;

    var own = [CPMutableArray array],
        attributes = [[entity attributesByName] allValues];

    for (var i = 0; i < [attributes count]; i++)
    {
        var attribute = attributes[i];

        if ([attribute isTransient])
            continue;

        if ([_mapper attributeHoldsDynamicProperties:attribute])
            return NO;

        if (![_mapper servesProperty:attribute])
            continue;

        if (cast && [[[entity superentity] attributesByName] objectForKey:[attribute name]])
            continue;  // the base type's, selected already

        var wire = [_mapper propertyForAttribute:attribute];

        if (![[_mapper schema] property:wire ofEntityType:type])
            continue;

        [own addObject:cast ? cast + @"/" + wire : wire];
    }

    // Stream properties too: not in the model, but their media ETags and
    // links come only with them.
    var base = cast && [entity superentity] ? [_mapper entityTypeForEntity:[entity superentity]] : nil,
        inherited = base ? [[_mapper schema] streamPropertiesOfEntityType:base] : [],
        streams = [[_mapper schema] streamPropertiesOfEntityType:type];

    for (var i = 0; i < [streams count]; i++)
    {
        var stream = streams[i];

        if ([inherited containsObject:stream])
            continue;

        [own addObject:cast ? cast + @"/" + stream : stream];
    }

    [names addObjectsFromArray:[own sortedArrayUsingSelector:@selector(compare:)]];

    var subentities = [[entity subentities] sortedArrayUsingDescriptors:[[CPSortDescriptor sortDescriptorWithKey:@"name" ascending:YES]]];

    for (var i = 0; i < [subentities count]; i++)
    {
        var subentity = subentities[i],
            qualified = [_mapper qualifiedTypeForEntity:subentity];

        if (!qualified || ![self select:subentity cast:qualified into:names])
            return NO;
    }

    return YES;
}

// An object's, or a relationship's members': its properties, and its
// to-one relationships' keys; nil, and an ODataIncrementalStoreError-
// InvalidName, for a model's name that cannot be written.
- (ODataMutableQueryOptions)readingOptionsForEntity:(CPEntityDescription)entity error:(@ref)error
{
    var options = [[ODataMutableQueryOptions alloc] init],
        select = nil;

    if (![self select:@ref(select) forEntity:entity error:error])
        return nil;

    if (select)
        [options setSelect:select];

    [options setExpand:[self toOneKeyExpansionsForEntity:entity except:[CPSet set] error:error]];

    return [options expand] ? options : nil;
}

// A canonical function the set's Capabilities.FilterFunctions leaves out
// (Part 1 section 13.3, item 20); nil when it lists none, which lets every
// function be tried.
- (CPString)refusedFunctionIn:(ODataExpression)filter entity:(CPEntityDescription)entity
{
    var schema = [_mapper schema];

    if (!schema)
        return nil;

    var root = entity;

    while ([root superentity])
        root = [root superentity];

    var listed = [schema capability:@"Capabilities.FilterFunctions" forEntitySet:[_mapper entitySetForEntity:root]];

    if (![listed isKindOfClass:[CPArray class]] || ![listed count])
        return nil;

    var used = [CPMutableSet set];

    OISCollectCalls(filter, used);

    var names = [[used allObjects] sortedArrayUsingSelector:@selector(compare:)];

    for (var i = 0; i < [names count]; i++)
    {
        // A vocabulary's function by its namespace, or by the alias Aggregation.
        var name = names[i],
            vocabulary = @"Org.OData.Aggregation.V1.",
            aliased = [name hasPrefix:vocabulary] ? @"Aggregation." + [name substringFromIndex:[vocabulary length]] : nil;

        if (![listed containsObject:name] && !(aliased && [listed containsObject:aliased]))
            return name;
    }

    return nil;
}

- (ODataPredicateTranslator)translatorFor:(CPEntityDescription)entity
{
    var t = [[ODataPredicateTranslator alloc] initWithMapper:_mapper entity:entity];

    [t setKeysForObjectID:_keysForObjectID];

    if (_version)
        [t setVersion:_version];

    [t setWritesAggregates:[self aggregates:entity]];

    return t;
}

// Application time as its query options: $at, or $from with $to or
// $toInclusive, literals typed by the entity's period.
- (BOOL)addApplicationTime:(CPArray)temporal entity:(CPEntityDescription)entity
                        to:(ODataMutableQueryOptions)options error:(@ref)error
{
    if (![temporal count])
        return YES;

    var root = entity;

    while ([root superentity])
        root = [root superentity];

    var startName = [[root userInfo] objectForKey:ODataUserInfoPeriodStart],
        start = startName ? [[root attributesByName] objectForKey:startName] : nil;

    if (!start || [temporal count] > 1)
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedPredicate,
                                     start ? @"One application-time predicate a fetch"
                                           : [CPString stringWithFormat:@"%@ has no application time (OData.periodStart)", [entity name]]);

        return NO;
    }

    var p = [temporal firstObject],
        literal = function(/* CPDate */ date)
        {
            return [ODataExpression literalWithText:[[_mapper values] literalForValue:date attribute:start]];
        };

    if ([p at])
        [options setTemporalAt:literal([p at])];
    else
    {
        [options setTemporalFrom:literal([p from])];

        if ([p to] && [p toInclusive])
            [options setTemporalToInclusive:literal([p to])];
        else if ([p to])
            [options setTemporalTo:literal([p to])];
    }

    return YES;
}

// Every query the store sends is typed first (ODataKit's
// ODataQueryOptions: an ODataExpression filter, order items, expand items
// with options of their own, $apply's transformations) and written by
// this, the one place a URL's query is written. Its names are checked as
// they are built and as they are written (ODataExpression.j), and so are a
// resource path's this class writes (an entity set's, a cast's, a key's, a
// navigation property's): nil, and an ODataIncrementalStoreErrorInvalidName,
// for one OData does not allow there.
- (CPURL)URLForPath:(CPString)path options:(ODataQueryOptions)options error:(@ref)error
{
    var items = options ? [options queryItemsWithError:error] : [];

    return items ? [self composePath:path query:items error:error] : nil;
}

- (CPURL)URLForFetch:(CPFetchRequest)fetch entity:(CPEntityDescription)entity error:(@ref)error
{
    var options = [self optionsForFetch:fetch entity:entity error:error];

    if (!options)
        return nil;

    // The entity set, with a type cast for a derived type (Animals/Zoo.Lion).
    var set = [_mapper collectionPathForEntity:entity];

    if (!OISCollectionPath(set, error))
        return nil;

    return [self URLForPath:[fetch resultType] == CPCountResultType ? set + @"/$count" : set options:options error:error];
}

// A fetch request's query, typed: what -URLForFetch:entity:error: sends
// (for a count, the options /$count takes).
- (ODataMutableQueryOptions)optionsForFetch:(CPFetchRequest)fetch entity:(CPEntityDescription)entity error:(@ref)error
{
    var options = [[ODataMutableQueryOptions alloc] init],
        temporal = [CPMutableArray array],
        timeless = OISWithout([fetch predicate], [ODataTemporalPredicate class], temporal);

    if (![self addApplicationTime:temporal entity:entity to:options error:error])
        return nil;

    var searches = [CPMutableArray array],
        predicate = OISWithoutSearches(timeless, searches);

    if (predicate)
    {
        [options setFilter:[[self translatorFor:entity] expressionForPredicate:predicate error:error]];

        if (![options filter])
            return nil;

        var refused = [self refusedFunctionIn:[options filter] entity:entity];

        if (refused)
        {
            if (error)
                @deref(error) = OISError(ODataIncrementalStoreErrorNotAllowedByService,
                                         [CPString stringWithFormat:@"%@: the service does not filter with %@ (Capabilities.FilterFunctions)", [entity name], refused]);

            return nil;
        }
    }

    if ([searches count])
    {
        if (![self searches:entity])
        {
            if (error)
                @deref(error) = OISError(ODataIncrementalStoreErrorNotAllowedByService,
                                         [CPString stringWithFormat:@"%@: the service does not search (Capabilities.SearchRestrictions)", [entity name]]);

            return nil;
        }

        [options setSearchExpression:OISAllOf(searches)];
    }

    // /$count takes $filter alone (Part 2 section 4.8): TripPin answers
    // 400 to $orderby there.
    if ([fetch resultType] == CPCountResultType)
        return options;

    if ([[fetch sortDescriptors] count])
    {
        var items = [CPMutableArray array],
            sorted = [CPMutableSet set],
            descriptors = [fetch sortDescriptors];

        for (var i = 0; i < [descriptors count]; i++)
        {
            var desc = descriptors[i],
                by;

            // LATER: ODataFunctionExpression
            if (CPClassFromString(@"ODataSortDescriptor") && [desc isKindOfClass:[ODataSortDescriptor class]])
            {
                // Any expression $filter could hold: a function's result, say.
                by = [[self translatorFor:entity] expressionForValue:[desc expression] error:error];
            }
            else
            {
                // category.name is Category/CategoryName: a dot would be a type cast.
                by = [[self translatorFor:entity] expressionForValue:[CPExpression expressionForKeyPath:[desc key] || @""] error:error];
            }

            if (!by)
                return nil;

            [sorted addObject:[by description]];
            [items addObject:[ODataOrderItem itemWithExpression:by descending:![desc ascending]]];
        }

        // The key breaks ties. Paging resumes after the last row of a page by
        // its sort values, so with ties a service can skip rows: Northwind
        // returns 60 of 77 products sorted by category name alone.
        var keyAttributes = [_mapper keyAttributesForEntity:entity];

        for (var i = 0; i < [keyAttributes count]; i++)
        {
            var name = [_mapper propertyForAttribute:keyAttributes[i]];

            if ([sorted containsObject:name])
                continue;

            var item = [ODataOrderItem itemWithExpression:[ODataExpression member:name of:nil error:error] descending:NO];

            if (!item)
                return nil;

            [items addObject:item];
        }

        [options setOrderBy:items];
    }

    if ([fetch fetchLimit] > 0)
        [options setTop:[fetch fetchLimit]];

    if ([fetch fetchOffset] > 0)
        [options setSkip:[fetch fetchOffset]];

    // A dictionary's key paths through to-one relationships: $select cannot
    // follow a navigation property (services answer 400), so each is an
    // $expand with its own $select, nested: Category($select=CategoryName).
    var through = [CPMutableDictionary dictionary];

    if ([fetch resultType] == CPDictionaryResultType && [[fetch propertiesToFetch] count])
    {
        var names = [CPMutableArray array],
            computed = [CPMutableArray array],
            // The bag itself: every dynamic property, which no $select names.
            all = NO,
            properties = [fetch propertiesToFetch];

        for (var i = 0; i < [properties count]; i++)
        {
            var prop = properties[i],
                path = [prop isKindOfClass:[CPString class]] ? prop
                     : [prop isKindOfClass:[CPExpressionDescription class]] && OISIsKeyPathExpression([prop expression])
                       ? OISKeyPathOfExpression([prop expression]) : nil;

            if ([prop isKindOfClass:[CPAttributeDescription class]])
                path = [prop name];

            var first = [[path componentsSeparatedByString:@"."] firstObject],
                named = first ? [[entity propertiesByName] objectForKey:first] : nil;

            if (named && ![_mapper servesProperty:named])
            {
                if (error)
                    @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedRequest,
                                             [CPString stringWithFormat:@"%@.%@ is not the service's (OData.served NO): no dictionary result has it", [entity name], first]);

                return nil;
            }

            if (first && [_mapper attributeHoldsDynamicProperties:[[entity attributesByName] objectForKey:first]])
            {
                // One dynamic property, by its name.
                if ([path isEqualToString:first])
                    all = YES;
                else
                    [names addObject:[_mapper propertyPathForKeyPath:path entity:entity]];

                continue;
            }

            if (path && path.indexOf(".") != -1)
            {
                if (![self addPath:path entity:entity to:through error:error])
                    return nil;

                continue;
            }

            if ([prop isKindOfClass:[CPExpressionDescription class]])
            {
                var expression = [prop expression];

                if (OISIsKeyPathExpression(expression))
                {
                    [names addObject:[_mapper propertyPathForKeyPath:OISKeyPathOfExpression(expression) entity:entity]];
                    continue;
                }

                // Computed by the service: $compute=<expression> as <name>.
                var value = [[self translatorFor:entity] expressionForValue:expression error:error];

                if (!value)
                    return nil;

                var item = [ODataComputeItem itemWithExpression:value alias:[prop name] error:error];

                if (!item)
                    return nil;

                [computed addObject:item];
                [names addObject:[prop name]];
            }
            else if ([prop isKindOfClass:[CPAttributeDescription class]])
                [names addObject:[_mapper propertyForAttribute:prop]];
            else if ([prop isKindOfClass:[CPString class]])
            {
                var attr = [[entity attributesByName] objectForKey:prop];

                [names addObject:attr ? [_mapper propertyForAttribute:attr] : [_mapper wireName:prop]];
            }
        }

        if ([computed count])
            [options setCompute:computed];

        // Only related values asked for: the key, not every property.
        if (![names count] && [through count])
        {
            var keyAttributes = [_mapper keyAttributesForEntity:entity];

            for (var i = 0; i < [keyAttributes count]; i++)
                [names addObject:[_mapper propertyForAttribute:keyAttributes[i]]];
        }

        if ([names count] && !all)
        {
            [options setSelect:OISSelectItems(names, error)];

            if (![options select])
                return nil;
        }
    }
    else if ([fetch resultType] == CPManagedObjectResultType || [fetch resultType] == CPManagedObjectIDResultType)
    {
        // Object IDs too: their rows are cached the same.
        var select = nil;

        if (![self select:@ref(select) forEntity:entity error:error])
            return nil;

        if (select)
            [options setSelect:select];
    }

    var expansions = [[self expansionsForKeyPaths:[fetch relationshipKeyPathsForPrefetching] entity:entity error:error] mutableCopy];

    if (!expansions)
        return nil;

    var expanded = [CPMutableSet set],
        prefetched = [fetch relationshipKeyPathsForPrefetching];

    for (var i = 0; i < [prefetched count]; i++)
    {
        var founds = [self relationshipsNamed:[[prefetched[i] componentsSeparatedByString:@"."] firstObject] of:entity];

        for (var f = 0; f < [founds count]; f++)
        {
            var found = founds[f],
                cast = [found count] > 1 ? found[1] : nil,
                wire = [_mapper propertyForRelationship:found[0]];

            [expanded addObject:cast ? cast + @"/" + wire : wire];
        }
    }

    if ([fetch resultType] == CPManagedObjectResultType || [fetch resultType] == CPManagedObjectIDResultType)
    {
        var keys = [self toOneKeyExpansionsForEntity:entity except:expanded error:error];

        if (!keys)
            return nil;

        [expansions addObjectsFromArray:keys];
    }

    if ([through count])
    {
        // A relationship expanded for a value is not expanded again to prefetch it.
        for (var i = [expansions count] - 1; i >= 0; i--)
        {
            if ([through objectForKey:[[expansions[i] path] firstObject]])
                [expansions removeObjectAtIndex:i];
        }

        var navigations = [[through allKeys] sortedArrayUsingSelector:@selector(compare:)];

        for (var i = 0; i < [navigations count]; i++)
        {
            var item = [self expansion:navigations[i] node:[through objectForKey:navigations[i]] error:error];

            if (!item)
                return nil;

            [expansions addObject:item];
        }
    }

    [options setExpand:expansions];

    return options;
}

// A key path through to-one relationships, into a tree of expansions:
// navigation (wire name) -> { select: properties, expand: the same again }.
- (BOOL)addPath:(CPString)keyPath entity:(CPEntityDescription)entity to:(CPMutableDictionary)tree error:(@ref)error
{
    var parts = [keyPath componentsSeparatedByString:@"."],
        level = tree,
        at = entity;

    for (var i = 0; i + 1 < [parts count]; i++)
    {
        var relationship = [[at relationshipsByName] objectForKey:parts[i]];

        if (!relationship || [relationship isToMany])
        {
            if (error)
                @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedRequest,
                                         [CPString stringWithFormat:@"%@: a dictionary's key path goes through to-one relationships only", keyPath]);

            return NO;
        }

        var navigation = [_mapper propertyForRelationship:relationship],
            node = [level objectForKey:navigation];

        if (!node)
        {
            // PORT: select an array, each name in it once, where ODataKit
            // has an ordered set (Cappuccino has none).
            node = [CPMutableDictionary dictionary];
            [node setObject:[CPMutableArray array] forKey:@"select"];
            [node setObject:[CPMutableDictionary dictionary] forKey:@"expand"];
            [level setObject:node forKey:navigation];
        }

        at = [relationship destinationEntity];

        if (i + 2 == [parts count])
        {
            var attribute = [[at attributesByName] objectForKey:[parts lastObject]];

            if (!attribute)
            {
                if (error)
                    @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedRequest, [CPString stringWithFormat:@"%@: not an attribute", keyPath]);

                return NO;
            }

            var wire = [_mapper propertyForAttribute:attribute];

            if (![[node objectForKey:@"select"] containsObject:wire])
                [[node objectForKey:@"select"] addObject:wire];
        }

        level = [node objectForKey:@"expand"];
    }

    return YES;
}

- (ODataExpandItem)expansion:(CPString)navigation node:(CPDictionary)node error:(@ref)error
{
    var options = [[ODataMutableQueryOptions alloc] init],
        select = [node objectForKey:@"select"];

    if ([select count])
    {
        [options setSelect:OISSelectItems(select, error)];

        if (![options select])
            return nil;
    }

    var expand = [node objectForKey:@"expand"],
        nested = [CPMutableArray array],
        names = [[expand allKeys] sortedArrayUsingSelector:@selector(compare:)];

    for (var i = 0; i < [names count]; i++)
    {
        var item = [self expansion:names[i] node:[expand objectForKey:names[i]] error:error];

        if (!item)
            return nil;

        [nested addObject:item];
    }

    [options setExpand:nested];

    return [ODataExpandItem itemWithPath:[navigation] options:options error:error];
}

// $apply for a fetch that groups and aggregates: its predicate as
// filter(), then groupby((paths),aggregate(...)), or aggregate(...) alone
// (Data Aggregation section 3), then the steps given (filter, orderby,
// skip, top). Paths are wire paths (Category/CategoryName).
- (CPURL)URLForAggregateFetch:(CPFetchRequest)fetch
                       entity:(CPEntityDescription)entity
                   groupPaths:(CPArray)paths
                   aggregates:(CPArray)aggregates
                        after:(CPArray)after
                        error:(@ref)error
{
    var options = [self optionsForAggregateFetch:fetch entity:entity groupPaths:paths aggregates:aggregates after:after error:error],
        set = [_mapper collectionPathForEntity:entity];

    return options && OISCollectionPath(set, error) ? [self URLForPath:set options:options error:error] : nil;
}

// A grouping fetch's: $apply, with the steps after the grouping.
- (ODataMutableQueryOptions)optionsForAggregateFetch:(CPFetchRequest)fetch entity:(CPEntityDescription)entity
                                          groupPaths:(CPArray)paths aggregates:(CPArray)aggregates
                                               after:(CPArray)after error:(@ref)error
{
    var options = [[ODataMutableQueryOptions alloc] init],
        searches = [CPMutableArray array],
        predicate = OISWithoutSearches([fetch predicate], searches),
        steps = [CPMutableArray array];

    if (predicate)
    {
        var filter = [[self translatorFor:entity] expressionForPredicate:predicate error:error];

        if (!filter)
            return nil;

        [steps addObject:[ODataApplyTransformation filterWithExpression:filter]];
    }

    var grouped = [paths count] ? [ODataApplyTransformation groupByPaths:paths aggregates:aggregates error:error]
                                : [ODataApplyTransformation aggregateWith:aggregates];

    if (!grouped)
        return nil;

    [steps addObject:grouped];

    if ([after count])
        [steps addObjectsFromArray:after];

    [options setApply:steps];

    if ([searches count])
        [options setSearchExpression:OISAllOf(searches)];

    return options;
}

// The same, as $filter writes it.
- (CPString)groupedFilterForPredicate:(CPPredicate)predicate names:(CPDictionary)names
{
    return [[self groupedFilterExpressionForPredicate:predicate names:names] description];
}

// A grouping fetch's havingPredicate as a filter of the grouped rows:
// comparisons of what the rows hold (names: a grouped key path, or an
// aggregate's name, to its path in the rows, Category/CategoryName or
// Total) with numbers, strings, booleans and nil, and AND, OR and NOT of
// those; nil for anything else.
// (A name the builders refuse is nil too, as anything it cannot write.)
- (ODataExpression)groupedFilterExpressionForPredicate:(CPPredicate)predicate names:(CPDictionary)names
{
    if ([predicate isKindOfClass:[CPCompoundPredicate class]])
    {
        var compound = predicate,
            parts = [CPMutableArray array],
            subpredicates = [compound subpredicates];

        for (var i = 0; i < [subpredicates count]; i++)
        {
            var part = [self groupedFilterExpressionForPredicate:subpredicates[i] names:names];

            if (!part)
                return nil;

            [parts addObject:part];
        }

        if (![parts count])
            return nil;

        switch ([compound compoundPredicateType])
        {
            case CPNotPredicateType:
                return [parts count] == 1 ? [ODataExpression unary:@"not" operand:parts[0] error:nil] : nil;

            case CPAndPredicateType:
            case CPOrPredicateType:
                var out = [parts firstObject];

                for (var i = 1; i < [parts count]; i++)
                    out = [ODataExpression binary:[compound compoundPredicateType] == CPAndPredicateType ? @"and" : @"or" left:out right:parts[i] error:nil];

                return out;

            default:
                return nil;
        }
    }

    if (![predicate isKindOfClass:[CPComparisonPredicate class]])
        return nil;

    var cmp = predicate;

    if ([cmp comparisonPredicateModifier] != CPDirectPredicateModifier || [cmp options])
        return nil;

    var left = [cmp leftExpression],
        right = [cmp rightExpression],
        type = [cmp predicateOperatorType];

    if ([left expressionType] == CPConstantValueExpressionType && OISIsKeyPathExpression(right))
    {
        var swap = left;

        left = right;
        right = swap;

        var mirrored = {};

        mirrored[CPLessThanPredicateOperatorType] = CPGreaterThanPredicateOperatorType;
        mirrored[CPGreaterThanPredicateOperatorType] = CPLessThanPredicateOperatorType;
        mirrored[CPLessThanOrEqualToPredicateOperatorType] = CPGreaterThanOrEqualToPredicateOperatorType;
        mirrored[CPGreaterThanOrEqualToPredicateOperatorType] = CPLessThanOrEqualToPredicateOperatorType;

        if (mirrored.hasOwnProperty(type))
            type = mirrored[type];
    }

    if (!OISIsKeyPathExpression(left) || [right expressionType] != CPConstantValueExpressionType)
        return nil;

    var path = [names objectForKey:OISKeyPathOfExpression(left)],
        literal = OISGroupedLiteral([right constantValue]),
        operators = {};

    operators[CPEqualToPredicateOperatorType] = @"eq";
    operators[CPNotEqualToPredicateOperatorType] = @"ne";
    operators[CPLessThanPredicateOperatorType] = @"lt";
    operators[CPLessThanOrEqualToPredicateOperatorType] = @"le";
    operators[CPGreaterThanPredicateOperatorType] = @"gt";
    operators[CPGreaterThanOrEqualToPredicateOperatorType] = @"ge";

    var op = operators.hasOwnProperty(type) ? operators[type] : nil,
        value = literal ? [ODataExpression literalWithText:literal] : nil;

    if (!path || !value || !op)
        return nil;

    return [ODataExpression binary:op left:[ODataExpression memberPath:[path componentsSeparatedByString:@"/"] of:nil error:nil] right:value error:nil];
}

// The same, as $orderby writes it.
- (CPString)groupedOrderForSortDescriptors:(CPArray)descriptors names:(CPDictionary)names
{
    var items = [self groupedOrderItemsForSortDescriptors:descriptors names:names];

    if (![items count])
        return nil;

    var written = [CPMutableArray array];

    for (var i = 0; i < [items count]; i++)
        [written addObject:[items[i] description]];

    return [written componentsJoinedByString:@","];
}

// Its sort descriptors as an orderby of the grouped rows: each a name's
// path, compared with compare:; nil for anything else.
// (A name the builders refuse is nil too, as anything it cannot write.)
- (CPArray)groupedOrderItemsForSortDescriptors:(CPArray)descriptors names:(CPDictionary)names
{
    var items = [CPMutableArray array];

    for (var i = 0; i < [descriptors count]; i++)
    {
        var descriptor = descriptors[i],
            path = [descriptor key] ? [names objectForKey:[descriptor key]] : nil;

        // (sel_isEqual: libobjc2's selectors carry types, so == may not match.)
        if (!path || ![descriptor selector] || !sel_isEqual([descriptor selector], @selector(compare:)))
            return nil;

        // (Cappuccino has no comparator, as gnustep-base has none: a
        // descriptor made with one has no compare: there either.)
        var item = [ODataOrderItem itemWithExpression:[ODataExpression memberPath:[path componentsSeparatedByString:@"/"] of:nil error:nil]
                                           descending:![descriptor ascending]];

        if (!item)
            return nil;

        [items addObject:item];
    }

    return [items count] ? items : nil;
}

// Prefetch key paths as $expand items, a path through relationships
// nested (suppliers.products is Suppliers($expand=Products): 4.0 has no
// paths in $expand), and paths that share a start merged under it. A
// relationship of a subentity's is expanded behind its type's cast
// (Default.Inspection/Answers), as only its rows have it; one of no
// subentity's (Core Data prefetches, deleting an object, the relationships
// of every kind of its root's) is not expanded, as no row has it.
- (CPArray)expansionsForKeyPaths:(CPArray)paths entity:(CPEntityDescription)entity error:(@ref)error
{
    var order = [CPMutableArray array],                // expansions (cast/wire), first seen first
        children = [CPMutableDictionary dictionary],   // expansion -> key paths beneath
        destinations = [CPMutableDictionary dictionary],
        segments = [CPMutableDictionary dictionary];   // expansion -> its path's segments

    for (var i = 0; i < [paths count]; i++)
    {
        var parts = [paths[i] componentsSeparatedByString:@"."],
            // Each subentity's of the name (siblings may each have one), behind
            // its own cast.
            founds = [self relationshipsNamed:[parts firstObject] of:entity];

        for (var f = 0; f < [founds count]; f++)
        {
            var found = founds[f],
                rel = found[0],
                cast = [found count] > 1 ? found[1] : nil;

            if (![_mapper servesProperty:rel])
                continue;  // kept by the store, not read

            var wire = [_mapper propertyForRelationship:rel];

            if (![self expands:wire entity:entity])
                continue;

            var expansion = cast ? cast + @"/" + wire : wire;

            if (![children objectForKey:expansion])
            {
                [order addObject:expansion];
                [children setObject:[CPMutableArray array] forKey:expansion];
                [segments setObject:cast ? [cast, wire] : [wire] forKey:expansion];

                if ([rel destinationEntity])
                    [destinations setObject:[rel destinationEntity] forKey:expansion];
            }

            if ([parts count] > 1)
                [[children objectForKey:expansion] addObject:[[parts subarrayWithRange:CPMakeRange(1, [parts count] - 1)] componentsJoinedByString:@"."]];
        }
    }

    var items = [CPMutableArray array];

    for (var i = 0; i < [order count]; i++)
    {
        var wire = order[i],
            destination = [destinations objectForKey:wire],
            beneath = [children objectForKey:wire],
            nested = [[beneath count] && destination ? [self expansionsForKeyPaths:beneath entity:destination error:error] : [] mutableCopy];

        if (!nested)
            return nil;

        var options = [[ODataMutableQueryOptions alloc] init];

        if (destination)
        {
            // Its rows as a fetch's are: trimmed, and naming their to-ones.
            var select = nil;

            if (![self select:@ref(select) forEntity:destination error:error])
                return nil;

            if (select)
                [options setSelect:select];

            var named = [CPMutableSet set];

            for (var b = 0; b < [beneath count]; b++)
            {
                var rel = [[destination relationshipsByName] objectForKey:[[beneath[b] componentsSeparatedByString:@"."] firstObject]];

                if (rel)
                    [named addObject:[_mapper propertyForRelationship:rel]];
            }

            var keys = [self toOneKeyExpansionsForEntity:destination except:named error:error];

            if (!keys)
                return nil;

            [nested addObjectsFromArray:keys];
        }

        [options setExpand:nested];

        var item = [ODataExpandItem itemWithPath:[segments objectForKey:wire] options:options error:error];

        if (!item)
            return nil;

        [items addObject:item];
    }

    return items;
}

// The relationships of the name: the entity's own, alone; else each
// subentity's, at any depth, whose type the service names, with that
// type's qualified name to cast to (siblings may each have one of the name:
// an inspection's answers and a survey's). One a subentity has, its own
// subentities inherit: its cast covers them. Each an array: the
// relationship, and the cast when there is one. None when no kind of the
// entity has one.
- (CPArray)relationshipsNamed:(CPString)name of:(CPEntityDescription)entity
{
    var own = [[entity relationshipsByName] objectForKey:name];

    if (own)
        return [[own]];

    var found = [CPMutableArray array];

    if ([_mapper schema])
        [self addRelationshipsNamed:name ofSubentitiesOf:entity into:found];

    return found;
}

- (void)addRelationshipsNamed:(CPString)name ofSubentitiesOf:(CPEntityDescription)entity into:(CPMutableArray)found
{
    var subentities = [[entity subentities] sortedArrayUsingDescriptors:[[CPSortDescriptor sortDescriptorWithKey:@"name" ascending:YES]]];

    for (var i = 0; i < [subentities count]; i++)
    {
        var subentity = subentities[i],
            rel = [[subentity relationshipsByName] objectForKey:name],
            cast = [_mapper entityTypeForEntity:subentity] ? [_mapper qualifiedTypeForEntity:subentity] : nil;

        // Its own, behind its cast; else its subentities' (theirs too, by
        // inheritance, when the service names no type of its own to cast to).
        if (rel && cast)
            [found addObject:[rel, cast]];
        else
            [self addRelationshipsNamed:name ofSubentitiesOf:subentity into:found];
    }
}

- (CPURL)URLForIdentifier:(ODataResourceIdentifier)identifier error:(@ref)error
{
    if (!OISIdentifierNames(identifier, error))
        return nil;

    return [self composePath:[identifier pathWithKeyAsSegment:_keyAsSegment] query:[] error:error];
}

// Entity(key)/Nav/$ref?$id=<target>: removes one entity from a collection-
// valued navigation property (Part 1 section 11.4.6.2).
- (CPURL)URLForReferenceFromEntityURL:(CPURL)entity
                         relationship:(CPRelationshipDescription)relationship
                               target:(CPURL)target
{
    var navigation = [_mapper propertyForRelationship:relationship];

    if (!ODataIsIdentifier(navigation))
        return nil;

    var s = [CPString stringWithFormat:@"%@/%@/$ref?$id=%@", [entity absoluteString], navigation, OISPercentEncode([target absoluteString] || @"")];

    return [CPURL URLWithString:s];
}

- (CPURL)URLForIdentifier:(ODataResourceIdentifier)identifier
             relationship:(CPRelationshipDescription)relationship
                    error:(@ref)error
{
    var navigation = [_mapper propertyForRelationship:relationship];

    if (!OISIdentifierNames(identifier, error) || !OISPathName(navigation, @"a navigation property's name (an OData identifier)", NO, error))
        return nil;

    var path = [identifier pathWithKeyAsSegment:_keyAsSegment] + @"/" + navigation,
        options = [relationship destinationEntity] ? [self readingOptionsForEntity:[relationship destinationEntity] error:error] : nil;

    if ([relationship destinationEntity] && !options)
        return nil;

    return [self URLForPath:path options:options error:error];
}

// For reading one entity: the entity URL with its to-one keys expanded.
- (CPURL)URLForReadingIdentifier:(ODataResourceIdentifier)identifier
                          entity:(CPEntityDescription)entity
                           error:(@ref)error
{
    if (!OISIdentifierNames(identifier, error))
        return nil;

    var options = [self readingOptionsForEntity:entity error:error];

    return options ? [self URLForPath:[identifier pathWithKeyAsSegment:_keyAsSegment] options:options error:error] : nil;
}

@end
