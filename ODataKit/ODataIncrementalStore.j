/*
 * ODataIncrementalStore.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataIncrementalStore/ODataIncrementalStore.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 *
 * ODataKit's store asks its service and waits for the answer.  A browser
 * cannot wait, so this one is a store that takes its time, as FreeCoreData
 * for Cappuccino has them (CPIncrementalStore.j): it is asked to prepare a
 * fetch, a save, a row or a relationship, does then what ODataKit's does
 * inside -executeRequest:..., and answers at once, afterwards, from what it
 * has read.  The methods are ODataKit's, in its order, where they are the
 * same; what talks to the service is written again, with a function to
 * call when the answer is here, and says so ("port only").
 *
 * JSON is plain JavaScript objects and arrays, as ODataTransport.j has it.
 */

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>

@import "ODataError.j"
@import "ODataValue.j"
@import "ODataTransport.j"
@import "ODataConfiguration.j"
@import "ODataClient.j"
@import "ODataPropertyMapper.j"
@import "ODataResourceIdentifier.j"
@import "ODataSchema.j"
@import "ODataExpression.j"
@import "ODataApply.j"
@import "ODataQueryBuilder.j"
@import "ODataModelBuilder.j"
@import "ODataHistory.j"

ODataIncrementalStoreType = @"ODataIncrementalStore";

/* Port only: how many fetches' answers are kept for -executeRequest:... */
var OISAnswersKept = 32;

/* Port only: $metadata as read by +_prepareStoreAtURL:..., by service root,
   for the store about to be made. */
var OISMetadataRead = {};

/* Port only: the target of an exchange, which calls a function. */
@implementation OISCallback : CPObject
{
    Function _function;
}

+ (id)callbackWithFunction:(Function)aFunction
{
    var callback = [[self alloc] init];

    callback._function = aFunction;

    return callback;
}

- (void)exchangeDidFinish:(ODataExchange)exchange
{
    _function(exchange);
}

@end

/* Port only: the path of an object the save has yet to post, standing in a
   request's body until it is sent. */
@implementation OISPendingPath : CPObject
{
    CPManagedObjectID _temporaryID @accessors(property=temporaryID);
}

+ (id)pathOfObjectWithID:(CPManagedObjectID)temporaryID
{
    var path = [[self alloc] init];

    [path setTemporaryID:temporaryID];

    return path;
}

@end

/* What one object's save sends: a body, the relationships that wait for
   another object to be posted, and $ref requests (method, URL, body). */
@implementation OISWrite : CPObject
{
    JSObject _body @accessors(property=body);
    CPArray  _deferred @accessors(property=deferred);
    CPArray  _references @accessors(property=references);
}

- (id)init
{
    if (self = [super init])
    {
        _body = {};
        _deferred = [];
        _references = [];
    }

    return self;
}

- (BOOL)hasBody
{
    return Object.keys(_body).length > 0;
}

@end

OISWriteInsert = 0;
OISWriteUpdate = 1;
OISWriteDeferred = 2;

function OISKeyIsSet(value)
{
    if (value == nil || value === [CPNull null])
        return NO;

    if (typeof value === "number")
        return value !== 0;

    if (typeof value === "string")
        return value.length > 0;

    return YES;
}

/* What a PATCH says of dynamic properties that were old and are now new:
   each one that differs, and null for each one gone (a POST: old is nil). */
function OISDynamicChanges(old, now)
{
    var before = [old isKindOfClass:[CPDictionary class]] ? old : @{},
        after = [now isKindOfClass:[CPDictionary class]] ? now : @{},
        changes = @{},
        names = [after allKeys],
        index;

    for (index = 0; index < names.length; index++)
        if (![[after objectForKey:names[index]] isEqual:[before objectForKey:names[index]]])
            [changes setObject:[after objectForKey:names[index]] forKey:names[index]];

    names = [before allKeys];

    for (index = 0; index < names.length; index++)
        if ([after objectForKey:names[index]] == nil)
            [changes setObject:[CPNull null] forKey:names[index]];

    return changes;
}

/* The type cast a single entity's context ends with, if any:
   $metadata#Events/Default.Service(Id,Default.Service/Garage)/$entity is
   Default.Service (its select list, which has '/'s of its own, set aside). */
function OISCastInContext(context)
{
    if (typeof context !== "string")
        return nil;

    var hash = context.indexOf("#");

    if (hash === -1)
        return nil;

    var path = context.substring(hash + 1);

    if (!path.endsWith("/$entity"))
        return nil;

    path = path.substring(0, path.length - "/$entity".length);

    if (path.endsWith(")"))
    {
        var depth = 0;

        for (var index = path.length - 1; index >= 0; index--)
        {
            var c = path.charAt(index);

            if (c === ")")
                depth++;
            else if (c === "(" && --depth === 0)
            {
                path = path.substring(0, index);
                break;
            }
        }
    }

    var parts = path.split("/"),
        last = parts[parts.length - 1];

    return (last.indexOf(".") !== -1 && last.charAt(0) !== "$" && last.indexOf("(") === -1) ? last : nil;
}

/* What -fetchRemoteChangesWithCompletionHandler: knows of one entity set:
   its rows as last read (object ID -> row; CPNull for one this store wrote
   since, whose row it has not seen), and the delta link to read the next
   changes from, where the service gave one. */
@implementation OISTracking : CPObject
{
    CDValueMap _rows @accessors(property=rows);
    CPURL      _deltaLink @accessors(property=deltaLink);
}

- (id)init
{
    if (self = [super init])
        _rows = [CDValueMap map];

    return self;
}

@end

/* A batch update's or delete's result: what the store found, as the
   request asked for it. */
@implementation OISBatchUpdateResult : CPBatchUpdateResult
{
    id  _storeResult     @accessors(property=storeResult);
    int _storeResultType @accessors(property=storeResultType);
}

- (id)result
{
    return [self storeResult];
}

- (int)resultType
{
    return [self storeResultType];
}

@end

@implementation OISBatchDeleteResult : CPBatchDeleteResult
{
    id  _storeResult     @accessors(property=storeResult);
    int _storeResultType @accessors(property=storeResultType);
}

- (id)result
{
    return [self storeResult];
}

- (int)resultType
{
    return [self storeResultType];
}

@end

/* A plain JavaScript object answers no message. */
function OISIsPending(value)
{
    return value != nil && value.isa !== undefined && [value isKindOfClass:[OISPendingPath class]];
}

function OISRefused(value)
{
    return value === NO;
}

/* Port only: whether an annotation's value is a record (a CPDictionary: a
   plain JavaScript object answers no message). */
function OISIsRecord(value)
{
    return value != nil && value.isa !== undefined && [value isKindOfClass:[CPDictionary class]];
}

/* The property paths a record's member lists ({"$PropertyPath": "Name"}). */
function OISPropertyPaths(record, member)
{
    var paths = [],
        list = OISIsRecord(record) ? [record objectForKey:member] : nil;

    if (!Array.isArray(list))
        return paths;

    for (var index = 0; index < list.length; index++)
    {
        var item = list[index],
            path = OISIsRecord(item) ? ([item objectForKey:@"$PropertyPath"] || [item objectForKey:@"$NavigationPropertyPath"]) : item;

        if (typeof path === "string" && paths.indexOf(path) === -1)
            paths.push(path);
    }

    return paths;
}

/* The key paths a predicate uses, from the fetched entity. */
function OISCollectKeyPaths(predicate, into)
{
    if ([predicate isKindOfClass:[CPCompoundPredicate class]])
    {
        var subpredicates = [predicate subpredicates];

        for (var index = 0; index < subpredicates.length; index++)
            OISCollectKeyPaths(subpredicates[index], into);
    }
    else if ([predicate isKindOfClass:[CPComparisonPredicate class]])
    {
        var sides = [[predicate leftExpression], [predicate rightExpression]];

        for (var index = 0; index < sides.length; index++)
            if ([sides[index] expressionType] === CPKeyPathExpressionType && into.indexOf([sides[index] keyPath]) === -1)
                into.push([sides[index] keyPath]);
    }
}

function OISIsObject(json)
{
    return json !== null && json !== undefined && typeof json === "object" && !Array.isArray(json);
}

/* Port only: whether two JSON values are the same (NSObject's -isEqual:,
   of what NSJSONSerialization makes). */
function OISSameJSON(a, b)
{
    if (a === b)
        return YES;

    if (Array.isArray(a))
    {
        if (!Array.isArray(b) || a.length !== b.length)
            return NO;

        for (var index = 0; index < a.length; index++)
            if (!OISSameJSON(a[index], b[index]))
                return NO;

        return YES;
    }

    if (OISIsObject(a))
    {
        if (!OISIsObject(b) || Array.isArray(b))
            return NO;

        var names = Object.keys(a);

        if (names.length !== Object.keys(b).length)
            return NO;

        for (var index = 0; index < names.length; index++)
            if (!b.hasOwnProperty(names[index]) || !OISSameJSON(a[names[index]], b[names[index]]))
                return NO;

        return YES;
    }

    return NO;
}

/* Port only: a text without its percent escapes; as it is when they are
   not ones. */
function OISWithoutPercentEncoding(text)
{
    try
    {
        return decodeURIComponent(text);
    }
    catch (exception)
    {
        return text;
    }
}

/* Port only: what follows the last '/' of a text. */
/* Rows compared without their control information, which changes with
   every read (a context, a session in a link) though the entity does not. */
function OISSameRow(a, b)
{
    var plain = function(row)
    {
        var out = {};

        for (var key in row)
            if (row.hasOwnProperty(key) && (key.charAt(0) !== "@" || key === "@odata.etag"))
                out[key] = row[key];

        return out;
    };

    return OISSameJSON(plain(a), plain(b));
}

function OISLastPathComponent(text)
{
    var trimmed = (text || @"").replace(/\/+$/, "");

    return trimmed.substring(trimmed.lastIndexOf("/") + 1);
}

/* A key path grouped by or fetched: given as a string, a property, or as
   Apple's Core Data passes a string on, an expression description of it. */
function OISKeyPathOf(property)
{
    if (typeof property === "string")
        return property;

    if (property == nil || property.isa === undefined)
        return nil;

    if ([property isKindOfClass:[CPExpressionDescription class]])
    {
        var e = [property expression];

        return ([e expressionType] === CPKeyPathExpressionType) ? [e keyPath] : nil;
    }

    if ([property isKindOfClass:[CPPropertyDescription class]])
        return [property name];

    return nil;
}

/* An aggregate (sum:, min:, max:, average:, count:), as against a value
   computed from each row. */
function OISIsAggregate(description)
{
    var e = [description expression];

    return [e expressionType] === CPFunctionExpressionType && [@"sum:", @"min:", @"max:", @"average:", @"count:"].indexOf([e function]) !== -1;
}

/* The attribute a key path ends at, through to-one relationships. */
function OISAttributeAtKeyPath(entity, keyPath)
{
    var parts = keyPath.split("."),
        at = entity;

    for (var index = 0; index + 1 < parts.length; index++)
    {
        var rel = [[at relationshipsByName] objectForKey:parts[index]];

        if (rel == nil || [rel isToMany])
            return nil;

        at = [rel destinationEntity];
    }

    return [[at attributesByName] objectForKey:parts[parts.length - 1]];
}

/* Sets value at a key path in nested dictionaries. */
function OISSetKeyPath(row, keyPath, value)
{
    var parts = keyPath.split("."),
        at = row;

    for (var index = 0; index + 1 < parts.length; index++)
    {
        var inner = [at objectForKey:parts[index]];

        if (inner == nil || inner.isa === undefined || ![inner isKindOfClass:[CPDictionary class]])
        {
            inner = @{};
            [at setObject:inner forKey:parts[index]];
        }

        at = inner;
    }

    [at setObject:(value != nil) ? value : [CPNull null] forKey:parts[parts.length - 1]];
}

@implementation ODataIncrementalStore : CPIncrementalStore
{
    ODataClient         _client;
    ODataPropertyMapper _mapper;
    ODataQueryBuilder   _builder;
    id                  _schema;
    CPArray             _metadataProblems;

    CDValueMap          _nodeCache;   /* object ID -> node */
    CDValueMap          _members;     /* object ID -> {relationship: [object ID]} */
    CDValueMap          _etags;
    CDValueMap          _versions;
    CDValueMap          _deferred;    /* object ID -> [relationship name] */
    CDValueMap          _editLinks;
    CPArray             _unposted;    /* temporary IDs a save has yet to post */
    CDValueMap          _streams;     /* object ID -> {stream name ("" media): what its row said of it} */
    CDValueMap          _streamFiles; /* object ID -> {stream name: {data, etag, type}} downloaded */
    JSObject            _tracking;    /* entity name -> OISTracking, for -fetchRemoteChangesWithCompletionHandler: */
    CDValueMap          _kept;        /* object ID -> {property name: what the service does not serve (OData.served NO), as saved} */

    /* Port only. */
    CDValueMap          _related;     /* object ID -> {relationship: object ID or CPNull}, to-ones asked for */
    CPArray             _answers;     /* fetches prepared: {request, signature, offset, objectIDs | count | rows} */
    CDValueMap          _assigned;    /* temporary ID -> the permanent ID its POST gave */
    BOOL                _savePrepared;
    BOOL                _batchRefused;
    ODataHistoryLog     _history;     /* with CPPersistentHistoryTrackingKey */
    CPArray             _batchResults; /* port only: batch updates and deletes prepared: {request, result} */
}

+ (CPString)storeType
{
    return ODataIncrementalStoreType;
}

+ (void)registerStore
{
    [CPPersistentStoreCoordinator registerStoreClass:self forStoreType:[self storeType]];
}

/* Port only: these three answer through a handler, handler(result, error),
   where ODataKit's wait for the service and return (+schemaForServiceAtURL:
   options:error: and the others). */
+ (void)schemaForServiceAtURL:(CPURL)url options:(CPDictionary)options completionHandler:(Function)handler
{
    var configuration = [[ODataConfiguration alloc] initWithURL:url options:options],
        client = [[ODataClient alloc] initWithConfiguration:configuration],
        transport = [options objectForKey:ODataIncrementalStoreTransportOption];

    if ([transport respondsToSelector:@selector(startExchange:)])
        [client setTransport:transport];

    [client metadataWithCompletionHandler:function(metadata, metadataError)
    {
        var error = metadataError,
            schema = metadata != nil ? [ODataSchema schemaWithData:metadata error:@ref(error)] : nil;

        handler(schema, schema ? nil : error);
    }];
}

+ (void)modelForServiceAtURL:(CPURL)url options:(CPDictionary)options completionHandler:(Function)handler
{
    [self schemaForServiceAtURL:url options:options completionHandler:function(schema, error)
    {
        handler(schema ? [ODataModelBuilder modelWithSchema:schema] : nil, error);
    }];
}

+ (CPDictionary)metadataForSchema:(ODataSchema)schema
{
    var model = [ODataModelBuilder modelWithSchema:schema],
        metadata = @{};

    // NSStoreModelVersionHashesVersion is in every store's metadata Core
    // Data writes, though not in its headers; without it, Apple's
    // -isConfiguration:compatibleWithStoreMetadata: takes any model for a
    // match. FreeCoreData compares the hashes either way.
    [metadata setObject:[self storeType] forKey:CPStoreTypeKey];
    [metadata setObject:[model entityVersionHashesByName] forKey:CPStoreModelVersionHashesKey];
    [metadata setObject:[[model versionIdentifiers] allObjects] forKey:CPStoreModelVersionIdentifiersKey];
    [metadata setObject:3 forKey:@"NSStoreModelVersionHashesVersion"];

    return metadata;
}

+ (void)metadataForServiceAtURL:(CPURL)url options:(CPDictionary)options completionHandler:(Function)handler
{
    [self schemaForServiceAtURL:url options:options completionHandler:function(schema, error)
    {
        handler(schema ? [self metadataForSchema:schema] : nil, error);
    }];
}

/* Port only.  ODataKit reads $metadata in -loadMetadata:, and fails to
   open without it; here the coordinator asks the class first, for a store
   added with a description (-addPersistentStoreWithDescription:
   completionHandler:), and the store is made when the service has
   answered.  Added at once (-addPersistentStoreWithType:...) the store
   opens without having asked. */
+ (void)_prepareStoreAtURL:(CPURL)url options:(CPDictionary)options completionHandler:(Function)handler
{
    if (url == nil)
        return handler(OISError(ODataIncrementalStoreErrorMissingServiceURL, @"The store URL must be the OData service root."));

    var configuration = [[ODataConfiguration alloc] initWithURL:url options:options],
        client = [[ODataClient alloc] initWithConfiguration:configuration],
        transport = [options objectForKey:ODataIncrementalStoreTransportOption];

    if ([transport respondsToSelector:@selector(startExchange:)])
        [client setTransport:transport];

    var request = [CPURLRequest requestWithURL:[CPURL URLWithString:[[configuration serviceRoot] absoluteString] + @"$metadata"]];

    [request setHTTPMethod:@"GET"];
    [request setValue:@"application/xml" forHTTPHeaderField:@"Accept"];

    [client sendRequest:request target:[OISCallback callbackWithFunction:function(exchange)
    {
        if ([exchange error] != nil)
            return handler([exchange error]);

        OISMetadataRead[[[configuration serviceRoot] absoluteString]] = [[exchange response] data];
        handler(nil);
    }] action:@selector(exchangeDidFinish:)];
}

- (id)initWithPersistentStoreCoordinator:(CPPersistentStoreCoordinator)root configurationName:(CPString)name URL:(CPURL)url options:(CPDictionary)options
{
    if (!(self = [super initWithPersistentStoreCoordinator:root configurationName:name URL:url options:options]))
        return nil;

    _nodeCache = [CDValueMap map];
    _members = [CDValueMap map];
    _etags = [CDValueMap map];
    _versions = [CDValueMap map];
    _deferred = [CDValueMap map];
    _editLinks = [CDValueMap map];
    _streams = [CDValueMap map];
    _streamFiles = [CDValueMap map];
    _tracking = {};
    _kept = [CDValueMap map];
    _metadataProblems = [];
    _related = [CDValueMap map];
    _answers = [];
    _assigned = [CDValueMap map];
    _savePrepared = NO;
    _batchResults = [];

    return self;
}

- (BOOL)loadMetadata:(@ref)error
{
    var url = [self URL];

    if (url == nil)
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorMissingServiceURL, @"The store URL must be the OData service root.");

        return NO;
    }

    var configuration = [[ODataConfiguration alloc] initWithURL:url options:[self options]],
        transport = [[self options] objectForKey:ODataIncrementalStoreTransportOption];

    _client = [[ODataClient alloc] initWithConfiguration:configuration];

    if ([transport respondsToSelector:@selector(startExchange:)])
        [_client setTransport:transport];

    _mapper = [[ODataPropertyMapper alloc] init];
    [_mapper setNaming:[configuration naming]];
    [[_mapper values] setIEEE754Compatible:[configuration IEEE754Compatible]];
    _builder = [[ODataQueryBuilder alloc] initWithMapper:_mapper serviceRoot:[configuration serviceRoot]];

    /* `category == %@` compares keys, which only this store can read out of
       one of its object IDs. */
    [_builder setKeysForObjectID:function(objectID)
    {
        if ([objectID persistentStore] !== self)
            return nil;

        return [[ODataResourceIdentifier identifierFromReference:[self referenceObjectForObjectID:objectID]] keys];
    }];

    /* $metadata, when the class was asked first: kept for the schema. */
    var root = [[configuration serviceRoot] absoluteString],
        metadata = OISMetadataRead[root];

    delete OISMetadataRead[root];

    /* The schema, where it can be read, fills in what the model leaves
       unsaid; what does not match is reported, and fails the open only when
       asked to. A schema that cannot be read is a problem, not a failure.
       Port only: without $metadata (a store added at once) there is no
       schema: the mapper goes by the model alone, and requests are written
       as OData 4.0. */
    var schemaError = nil;

    _schema = (metadata != nil) ? [ODataSchema schemaWithData:metadata error:@ref(schemaError)] : nil;
    [_mapper setSchema:_schema];
    [configuration setAuthorizations:[_schema authorizations]];

    var keyAsSegment = [[self options] objectForKey:ODataIncrementalStoreKeyAsSegmentOption];

    [_builder setKeyAsSegment:(keyAsSegment != nil) ? !![keyAsSegment boolValue] : !![_schema keyAsSegmentSupported]];

    /* A 4.0 service rejects 4.01 syntax (Northwind and TripPin answer `in`
       with 400 and 500), so requests are written in the version it speaks. */
    [configuration setVersion:[configuration versionForService:[_schema version]]];
    [configuration setJSONBatch:[configuration JSONBatchAllowed] && [[configuration version] isEqualToString:@"4.01"]];
    var repeatable = [_schema containerName] ? [_schema annotation:@"Repeatability.Supported" forTarget:[_schema containerName]] : nil;

    [configuration setRepeatable:repeatable === YES];
    [_builder setVersion:[configuration version]];

    var model = [[self persistentStoreCoordinator] managedObjectModel];

    if (_schema != nil)
        _metadataProblems = [_mapper problemsWithModel:model configuration:[self configurationName]];
    else if (metadata != nil)
        _metadataProblems = [[schemaError localizedDescription] || @"$metadata could not be read"];
    else
        _metadataProblems = [@"$metadata was not read"];

    if ([_metadataProblems count] && [[[self options] objectForKey:ODataIncrementalStoreRequireMatchingModelOption] boolValue])
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorModelMismatch,
                [@"The model does not match the service's $metadata: " stringByAppendingString:[_metadataProblems componentsJoinedByString:@"; "]]);

        return NO;
    }

    var uuid = [CPIncrementalStore identifierForNewStoreAtURL:url],
        storeMetadata = @{};

    // A model generated from a schema is a version of the service's model,
    // and is checked as Core Data checks a model against any store: by the
    // version hashes of the model the service's schema describes now.
    var modelVersion = [ODataModelBuilder versionIdentifierOfModel:model];

    if (modelVersion && _schema)
    {
        [storeMetadata addEntriesFromDictionary:[[self class] metadataForSchema:_schema]];

        if (![model isConfiguration:[self configurationName] compatibleWithStoreMetadata:storeMetadata])
        {
            var serviceVersion = [ODataModelBuilder versionIdentifierForSchema:_schema],
                message = [CPString stringWithFormat:@"The service's schema has changed since the model was generated: the model is %@, the service %@. " +
                                                     @"Generate a new model version from its $metadata.", modelVersion, serviceVersion];

            if (error)
                @deref(error) = [CPError errorWithDomain:CPCocoaErrorDomain code:CPPersistentStoreIncompatibleVersionHashError
                                                userInfo:@{ CPLocalizedDescriptionKey: message, CPURLErrorKey: url }];

            return NO;
        }
    }

    [storeMetadata setObject:uuid forKey:CPStoreUUIDKey];
    [storeMetadata setObject:[[self class] storeType] forKey:CPStoreTypeKey];
    [self setMetadata:storeMetadata];

    if ([[[self options] objectForKey:CPPersistentHistoryTrackingKey] boolValue])
        _history = [[ODataHistoryLog alloc] initWithStoreID:uuid];

    return YES;
}

- (id)schema
{
    return _schema;
}

- (CPArray)metadataProblems
{
    return _metadataProblems;
}

/* --- port only: what the store is asked before it is asked ------------ */

/* A GET, and its JSON: handler(json, error).  CPNull for 204 No Content. */
- (void)_JSONAtURL:(CPURL)url headers:(JSObject)headers then:(Function)handler
{
    var request = [CPURLRequest requestWithURL:url];

    [request setHTTPMethod:@"GET"];

    for (var name in headers || {})
        if (headers.hasOwnProperty(name))
            [request setValue:headers[name] forHTTPHeaderField:name];

    [self _send:request then:function(response, error)
    {
        if (response == nil)
            return handler(nil, error);

        if ([response status] === 204)
            return handler([CPNull null], nil);

        var jsonError = nil,
            json = [response JSONWithError:@ref(jsonError)];

        handler(json, (json == nil) ? jsonError : nil);
    }];
}

/* A request, and its response: handler(response, error). */
- (void)_send:(CPURLRequest)request then:(Function)handler
{
    // With the client's retries: without $expand's casts, of a repeatable
    // request, with refreshed credentials.
    [_client sendRequest:request completionHandler:function(response, error)
    {
        if (response == nil)
            return handler(nil, error || OISError(ODataIncrementalStoreErrorDecoding, @"The service did not answer"));

        handler(response, nil);
    }];
}

- (void)prepareRequest:(CPPersistentStoreRequest)request withContext:(CPManagedObjectContext)context completionHandler:(Function)handler
{
    if ([request requestType] === CPFetchRequestType)
        return [self _prepareFetch:request context:context then:handler];

    if ([request requestType] === CPSaveRequestType)
        return [self _prepareSave:request context:context then:handler];

    if ([request requestType] === CPBatchUpdateRequestType && [request isKindOfClass:[CPBatchUpdateRequest class]])
        return [self _prepareBatch:request work:function(then)
        {
            [self executeBatchUpdate:request context:context then:then];
        }
        then:handler];

    if ([request requestType] === CPBatchDeleteRequestType && [request isKindOfClass:[CPBatchDeleteRequest class]])
        return [self _prepareBatch:request work:function(then)
        {
            [self executeBatchDelete:request context:context then:then];
        }
        then:handler];

    /* The history is here: nothing to ask the service. */
    if ([request isKindOfClass:[CPPersistentHistoryChangeRequest class]])
        return setTimeout(function()
        {
            handler(nil);
        }, 0);

    handler(OISError(ODataIncrementalStoreErrorUnsupportedRequest, @"Unsupported CPPersistentStoreRequest"));
}

/* A row's fault: ODataKit's -newValuesForObjectWithID:..., the GET by key
   it makes for a row it does not have. */
- (void)prepareValuesForObjectWithID:(CPManagedObjectID)objectID withContext:(CPManagedObjectContext)context completionHandler:(Function)handler
{
    var error = nil,
        identifier = [self identifierFromObjectID:objectID error:@ref(error)],
        url = (identifier != nil) ? [_builder URLForReadingIdentifier:identifier entity:[objectID entity] error:@ref(error)] : nil;

    if (url == nil)
        return handler(error);

    [self _JSONAtURL:url headers:nil then:function(json, jsonError)
    {
        if (json == nil)
            return handler(jsonError);

        if (!OISIsObject(json))
            return handler(OISError(ODataIncrementalStoreErrorDecoding, [CPString stringWithFormat:@"Expected entity for %@", [identifier path]]));

        [self cacheNodeForObjectID:objectID entity:[objectID entity] payload:json error:nil];
        handler(nil);
    }];
}

/* A relationship's fault: the GET ODataKit's -newValueForRelationship:...
   makes, its rows kept, and its answer kept for when it is asked again. */
- (void)prepareValueForRelationship:(CPRelationshipDescription)relationship forObjectWithID:(CPManagedObjectID)objectID withContext:(CPManagedObjectContext)context completionHandler:(Function)handler
{
    var error = nil,
        identifier = [self identifierFromObjectID:objectID error:@ref(error)],
        url = (identifier != nil) ? [_builder URLForIdentifier:identifier relationship:relationship error:@ref(error)] : nil,
        destination = [relationship destinationEntity];

    if (url == nil)
        return handler(error);

    if (destination == nil)
        return handler(OISError(ODataIncrementalStoreErrorMissingEntitySet, [relationship name]));

    if ([relationship isToMany])
    {
        [self _rowsAtURL:url limit:0 pageSize:0 then:function(rows, rowsError)
        {
            if (rows == nil)
                return handler(rowsError);

            var ids = [],
                idError = nil;

            for (var index = 0; index < rows.length; index++)
            {
                var oid = [self objectIDFromPayload:rows[index] entity:destination error:@ref(idError)];

                if (oid == nil)
                    return handler(idError);

                [self cacheNodeForObjectID:oid entity:[oid entity] payload:rows[index] error:nil];
                ids.push(oid);
            }

            [self _setMembers:ids ofRelationshipNamed:[relationship name] forObjectID:objectID];
            handler(nil);
        }];

        return;
    }

    [self _JSONAtURL:url headers:nil then:function(json, jsonError)
    {
        if (json == nil)
            return handler(jsonError);

        var related = [CPNull null];

        /* 204 No Content: nothing is related (Part 1 section 11.2.7). */
        if (OISIsObject(json))
        {
            var oid = [self objectIDFromPayload:json entity:destination error:nil];

            if (oid != nil)
            {
                [self cacheNodeForObjectID:oid entity:[oid entity] payload:json error:nil];
                related = oid;
            }
        }

        var byName = [_related objectForKey:objectID];

        if (byName == nil)
        {
            byName = {};
            [_related setObject:byName forKey:objectID];
        }

        byName[[relationship name]] = related;
        handler(nil);
    }];
}

- (void)_setMembers:(CPArray)members ofRelationshipNamed:(CPString)name forObjectID:(CPManagedObjectID)objectID
{
    var byName = [_members objectForKey:objectID];

    if (byName == nil)
    {
        byName = {};
        [_members setObject:byName forKey:objectID];
    }

    if (members != nil)
        byName[name] = members;
    else
        delete byName[name];
}

/* --- answered at once ------------------------------------------------- */

- (id)executeRequest:(CPPersistentStoreRequest)request withContext:(CPManagedObjectContext)context error:(@ref)error
{
    // LATER: tracing (OTSpan) is not translated.
    return [self performRequest:request withContext:context error:error];
}

- (id)performRequest:(CPPersistentStoreRequest)request withContext:(CPManagedObjectContext)context error:(@ref)error
{
    if ([request requestType] === CPFetchRequestType)
    {
        if (![request isKindOfClass:[CPFetchRequest class]])
        {
            if (error)
                @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedRequest, @"Expected CPFetchRequest");

            return nil;
        }

        return [self executeFetch:request context:context error:error];
    }

    if ([request requestType] === CPSaveRequestType)
    {
        if (![request isKindOfClass:[CPSaveChangesRequest class]])
        {
            if (error)
                @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedRequest, @"Expected CPSaveChangesRequest");

            return nil;
        }

        /* Port only: what the save gives properties the service does not
           serve is kept when the save is prepared (-_prepareSave:...). */
        return [self executeSave:request error:error];
    }

    if (([request requestType] === CPBatchUpdateRequestType && [request isKindOfClass:[CPBatchUpdateRequest class]]) ||
        ([request requestType] === CPBatchDeleteRequestType && [request isKindOfClass:[CPBatchDeleteRequest class]]))
        return [self _batchResultFor:request error:error];

    if ([request isKindOfClass:[CPPersistentHistoryChangeRequest class]])
    {
        if (_history == nil)
        {
            if (error)
                @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedRequest,
                    @"Persistent history tracking is not enabled on this store (CPPersistentHistoryTrackingKey).");

            return nil;
        }

        return [_history resultForRequest:request error:error];
    }

    if (error)
        @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedRequest, @"Unsupported CPPersistentStoreRequest");

    return nil;
}

/* The row the store has; nil for one it has not read, which the context
   then asks it to prepare. */
- (CPIncrementalStoreNode)newValuesForObjectWithID:(CPManagedObjectID)objectID withContext:(CPManagedObjectContext)context error:(@ref)error
{
    return [_nodeCache objectForKey:objectID];
}

/* Port only: what a save gives properties the service does not serve
   (OData.served NO), as the objects are when the save is asked for:
   [object, property, value], a relationship's value as its objects. */
- (CPArray)_whatIsNotServedOf:(CPSaveChangesRequest)save
{
    var changed = ([[save insertedObjects] allObjects] || []).concat([[save updatedObjects] allObjects] || []),
        found = [];

    for (var index = 0; index < changed.length; index++)
    {
        var object = changed[index],
            properties = [[object entity] properties];

        for (var each = 0; each < properties.length; each++)
        {
            var property = properties[each];

            if ([property isTransient] || [_mapper servesProperty:property])
                continue;

            var value = [object valueForKey:[property name]];

            if ([property isKindOfClass:[CPRelationshipDescription class]] && [property isToMany])
                value = [value allObjects] || [];

            found.push([object, property, value]);
        }
    }

    return found;
}

/* What a save gives properties the service does not serve (OData.served
   NO): kept here, as saved, for as long as the store is open -- an
   attribute's value, a relationship's object IDs.  (Port only: `found` is
   -_whatIsNotServedOf:'s, taken when the save was asked for; kept once
   the save is made, its new objects having their keys by then.) */
- (void)keepWhatIsNotServedOf:(CPSaveChangesRequest)save found:(CPArray)found
{
    var changed = [],
        index;

    for (index = 0; index < found.length; index++)
    {
        var object = found[index][0],
            property = found[index][1],
            value = found[index][2],
            objectID = [self _identityOf:object];

        if ([property isKindOfClass:[CPRelationshipDescription class]])
        {
            if ([property isToMany])
            {
                var ids = [];

                for (var each = 0; each < value.length; each++)
                    ids.push([self _identityOf:value[each]]);

                value = ids;
            }
            else
                value = (value != nil) ? [self _identityOf:value] : nil;
        }

        var kept = [_kept objectForKey:objectID];

        if (kept == nil)
        {
            kept = {};
            [_kept setObject:kept forKey:objectID];
        }

        kept[[property name]] = (value != nil) ? value : [CPNull null];

        if (changed.indexOf(objectID) === -1)
            changed.push(objectID);
    }

    for (index = 0; index < changed.length; index++)
        [self keepInCachedNodeOf:changed[index]];

    var deleted = [[save deletedObjects] allObjects] || [];

    for (index = 0; index < deleted.length; index++)
        [_kept removeObjectForKey:[deleted[index] objectID]];
}

/* The row kept for an object, with what it keeps of its own: a save that
   changes only that sends nothing, and the row would say otherwise. */
- (void)keepInCachedNodeOf:(CPManagedObjectID)objectID
{
    var node = [_nodeCache objectForKey:objectID],
        kept = [_kept objectForKey:objectID];

    if (node == nil || kept == nil || !Object.keys(kept).length)
        return;

    var values = @{},
        properties = [[objectID entity] properties];

    for (var index = 0; index < properties.length; index++)
    {
        var property = properties[index];

        if ([property isKindOfClass:[CPRelationshipDescription class]] && [property isToMany])
            continue;

        var value = kept.hasOwnProperty([property name]) ? kept[[property name]] : [node valueForPropertyDescription:property];

        if (value == nil || (value === [CPNull null] && [property isKindOfClass:[CPAttributeDescription class]]))
            continue;

        [values setObject:value forKey:[property name]];
    }

    [node updateWithValues:values version:[node version]];
}

- (id)newValueForRelationship:(CPRelationshipDescription)relationship forObjectWithID:(CPManagedObjectID)objectID withContext:(CPManagedObjectContext)context error:(@ref)error
{
    if (![_mapper servesProperty:relationship])
    {
        /* Not the service's: what was saved here, if anything. */
        var kept = ([_kept objectForKey:objectID] || {})[[relationship name]];

        if ([relationship isToMany])
            return Array.isArray(kept) ? kept.slice() : [];

        return (kept != nil) ? kept : [CPNull null];
    }

    if ([relationship isToMany])
    {
        /* Its members, when an $expand brought them all, or they were
           asked for. */
        var members = ([_members objectForKey:objectID] || {})[[relationship name]];

        return (members != nil) ? members.slice() : nil;
    }

    var related = ([_related objectForKey:objectID] || {})[[relationship name]];

    return (related !== undefined) ? related : nil;
}

/* The permanent IDs the save's POSTs gave (port only: ODataKit posts
   here; the posting is -_prepareSave:context:then:'s). */
- (CPArray)obtainPermanentIDsForObjects:(CPArray)array error:(@ref)error
{
    var ids = [];

    for (var index = 0; index < array.length; index++)
    {
        var objectID = [array[index] objectID],
            assigned = [objectID isTemporaryID] ? [_assigned objectForKey:objectID] : objectID;

        if (assigned == nil)
        {
            if (error)
                @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedRequest, @"A new object's key is the service's to give: save with -saveWithCompletionHandler:.");

            return nil;
        }

        ids.push(assigned);
    }

    return ids;
}

/* Inserted objects, each after the inserted objects it refers to. A cycle
   is broken arbitrarily; the reference that closes it is deferred. */
- (CPArray)insertOrder:(CPArray)objects
{
    var batch = [CPMutableSet set],
        order = [],
        done = [CPMutableSet set],
        visiting = [CPMutableSet set],
        index;

    for (index = 0; index < objects.length; index++)
        [batch addObject:[objects[index] objectID]];

    var visit = function(object)
    {
        var oid = [object objectID];

        if ([done containsObject:oid] || [visiting containsObject:oid])
            return;

        [visiting addObject:oid];

        var relationships = [[[object entity] relationshipsByName] allValues];

        for (var each = 0; each < relationships.length; each++)
        {
            var rel = relationships[each];

            if (![self writesRelationship:rel])
                continue;

            var value = [object valueForKey:[rel name]],
                targets = [rel isToMany] ? [value allObjects] || [] : ((value != nil) ? [value] : []);

            for (var target = 0; target < targets.length; target++)
                if ([targets[target] isKindOfClass:[CPManagedObject class]] && [batch containsObject:[targets[target] objectID]])
                    visit(targets[target]);
        }

        [visiting removeObject:oid];
        [done addObject:oid];
        order.push(object);
    };

    for (index = 0; index < objects.length; index++)
        visit(objects[index]);

    return order;
}

/* Deletions in the order a service takes them: what an object cascades to
   (its delete rule) before the object, for the service cascades too, and a
   dependent deleted after its owner is no longer there (404).  By the
   model first, owned entities before their owners, which needs no related
   object; then, among those, by the objects' own cascading relationships.
   Objects that cascade to each other have no such order: nil then, and
   the error names them; nothing is sent. */
- (CPArray)deleteOrder:(CPArray)objects error:(@ref)error
{
    var depths = {},
        entities = [[[self persistentStoreCoordinator] managedObjectModel] entities],
        index;

    var depth = function(entity, path)
    {
        var name = [entity name];

        if (depths[name] !== undefined)
            return depths[name];

        if (path.indexOf(name) !== -1)
            return 0;

        path.push(name);

        var deepest = 0;

        /* Owned by each entity with a cascading relationship to it (or to a
           type it is of), one deeper than that owner. */
        for (var each = 0; each < entities.length; each++)
        {
            var owner = entities[each],
                relationships = [[owner relationshipsByName] allValues];

            for (var r = 0; r < relationships.length; r++)
            {
                var rel = relationships[r];

                if ([rel deleteRule] !== CPCascadeDeleteRule || [rel destinationEntity] == nil || owner === entity)
                    continue;

                if (![entity isKindOfEntity:[rel destinationEntity]])
                    continue;

                deepest = Math.max(deepest, depth(owner, path) + 1);
            }
        }

        path.pop();
        depths[name] = deepest;

        return deepest;
    };

    var byModel = objects.map(function(object, position)
    {
        return { object: object, depth: depth([object entity], []), position: position };
    });

    byModel.sort(function(a, b)
    {
        return (a.depth === b.depth) ? a.position - b.position : b.depth - a.depth;
    });

    /* Who cascades to whom among these: by what the store last read of them:
       a dependent's to-one to its owner, an owner's members, else what the
       context still holds. */
    var byID = [CDValueMap map],
        dependents = [CDValueMap map];

    for (index = 0; index < objects.length; index++)
        [byID setObject:objects[index] forKey:[objects[index] objectID]];

    var owns = function(owner, dependent)
    {
        if (owner == nil || dependent == nil || [owner isEqual:dependent] || [byID objectForKey:owner] == nil || [byID objectForKey:dependent] == nil)
            return;

        var list = [dependents objectForKey:owner];

        if (list == nil)
        {
            list = [];
            [dependents setObject:list forKey:owner];
        }

        for (var each = 0; each < list.length; each++)
            if ([list[each] isEqual:dependent])
                return;

        list.push(dependent);
    };

    for (index = 0; index < objects.length; index++)
    {
        var object = objects[index],
            node = [_nodeCache objectForKey:[object objectID]],
            relationships = [[[object entity] relationshipsByName] allValues];

        for (var r = 0; r < relationships.length; r++)
        {
            var rel = relationships[r];

            if (![rel isToMany] && [[rel inverseRelationship] deleteRule] === CPCascadeDeleteRule)
            {
                var owner = (node != nil) ? [node valueForPropertyDescription:rel] : nil;

                if (![owner isKindOfClass:[CPManagedObjectID class]])
                {
                    var held = [object hasFaultForRelationshipNamed:[rel name]] ? nil : [object primitiveValueForKey:[rel name]];

                    owner = [held isKindOfClass:[CPManagedObject class]] ? [held objectID] : ([held isKindOfClass:[CPManagedObjectID class]] ? held : nil);
                }

                owns(owner, [object objectID]);
            }

            if ([rel deleteRule] !== CPCascadeDeleteRule)
                continue;

            var members = (([_members objectForKey:[object objectID]] || {})[[rel name]] || []).slice();

            if (![rel isToMany])
            {
                var one = (node != nil) ? [node valueForPropertyDescription:rel] : nil;

                if ([one isKindOfClass:[CPManagedObjectID class]])
                    members.push(one);
            }

            var held = [object hasFaultForRelationshipNamed:[rel name]] ? nil : [object primitiveValueForKey:[rel name]],
                heldMembers = [rel isToMany] ? ([held respondsToSelector:@selector(allObjects)] ? [held allObjects] : (Array.isArray(held) ? held : [])) : ((held != nil) ? [held] : []);

            for (var each = 0; each < heldMembers.length; each++)
                members.push([self objectIDOf:heldMembers[each]]);

            for (var each = 0; each < members.length; each++)
                owns([object objectID], members[each]);
        }
    }

    var order = [],
        done = [CPMutableSet set],
        path = [],
        cycle = nil;

    var visit = function(object)
    {
        var oid = [object objectID];

        if (cycle != nil || [done containsObject:oid])
            return;

        for (var at = 0; at < path.length; at++)
            if ([path[at] isEqual:oid])
            {
                cycle = path.slice(at).concat([oid]);
                return;
            }

        path.push(oid);

        var list = [dependents objectForKey:oid] || [];

        for (var each = 0; each < list.length; each++)
            visit([byID objectForKey:list[each]]);

        path.pop();
        [done addObject:oid];
        order.push(object);
    };

    for (index = 0; index < byModel.length; index++)
        visit(byModel[index].object);

    if (cycle != nil)
    {
        var names = [];

        for (index = 0; index < cycle.length; index++)
            names.push([[self identifierFromObjectID:cycle[index] error:nil] path] || [[cycle[index] entity] name]);

        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedRequest,
                [CPString stringWithFormat:@"These objects cascade to each other, and cannot be deleted in one save: %@. Deleting either deletes the other at the service; give one side of the relationship a delete rule other than Cascade.", names.join(@" -> ")]);

        return nil;
    }

    return order;
}

/* --- messages --------------------------------------------------------- */

/* Core.Messages in a JSON body, as a notification. */
- (void)noteMessagesIn:(id)json URL:(CPURL)url objectID:(CPManagedObjectID)objectID
{
    var messages = [ODataMessage messagesInJSON:json];

    if (messages == nil)
        return;

    var info = @{};

    [info setObject:messages forKey:ODataMessagesKey];

    if (url != nil)
        [info setObject:url forKey:ODataMessagesURLKey];

    if (objectID != nil)
        [info setObject:objectID forKey:ODataMessagesObjectIDKey];

    [[CPNotificationCenter defaultCenter] postNotificationName:ODataIncrementalStoreDidReceiveMessagesNotification object:self userInfo:info];
}

- (void)noteMessagesOf:(ODataHTTPResponse)response operation:(JSObject)operation
{
    if (response == nil || ![[response data] length])
        return;

    [self noteMessagesIn:[response JSONWithError:nil] URL:(operation.request != nil) ? [operation.request URL] : nil objectID:operation.objectID];
}

/* --- capabilities ----------------------------------------------------- */

/* What the service's Capabilities say of an entity's set: a term's value
   there, or the container's. */
- (id)capability:(CPString)term forEntity:(CPEntityDescription)entity
{
    var root = entity;

    while ([root superentity] != nil)
        root = [root superentity];

    return [_schema capability:term forEntitySet:[_mapper entitySetForEntity:root]];
}

- (CPError)notAllowed:(CPString)what entity:(CPEntityDescription)entity term:(CPString)term
{
    return OISError(ODataIncrementalStoreErrorNotAllowedByService,
        [CPString stringWithFormat:@"%@: the service does not %@ (Capabilities.%@)", [entity name], what, term]);
}

/* The fetch to send, as the service's Capabilities let it be sent; what it
   does not do is done here after: sorting, then skipping, then the limit
   (sortLocally, and a nonzero skip or limit). A filter it cannot take is
   an error: evaluating it here would read every row. */
- (CPFetchRequest)sendableFetch:(CPFetchRequest)fetch entity:(CPEntityDescription)entity sortLocally:(@ref)sortLocally skip:(@ref)skip limit:(@ref)limit count:(@ref)countLocally error:(@ref)error
{
    @deref(sortLocally) = NO;
    @deref(skip) = 0;
    @deref(limit) = 0;
    @deref(countLocally) = NO;

    if (_schema == nil)
        return fetch;

    var sent = [fetch copy],
        filtering = [self capability:@"Capabilities.FilterRestrictions" forEntity:entity],
        index;

    if (OISIsRecord(filtering))
    {
        if ([fetch predicate] != nil && OISRefused([filtering objectForKey:@"Filterable"]))
        {
            if (error)
                @deref(error) = [self notAllowed:@"filter" entity:entity term:@"FilterRestrictions"];

            return nil;
        }

        if ([fetch predicate] == nil && [filtering objectForKey:@"RequiresFilter"] === YES)
        {
            if (error)
                @deref(error) = [self notAllowed:@"list every row: give a predicate" entity:entity term:@"FilterRestrictions"];

            return nil;
        }

        var forbidden = OISPropertyPaths(filtering, @"NonFilterableProperties"),
            used = [],
            usedWire = [];

        if ([fetch predicate] != nil)
            OISCollectKeyPaths([fetch predicate], used);

        for (index = 0; index < used.length; index++)
        {
            var wire = [_mapper propertyPathForKeyPath:used[index] entity:entity],
                first = wire.split("/")[0];

            if (forbidden.indexOf(wire) !== -1 || forbidden.indexOf(first) !== -1)
            {
                if (error)
                    @deref(error) = [self notAllowed:[CPString stringWithFormat:@"filter by %@", wire] entity:entity term:@"FilterRestrictions"];

                return nil;
            }

            usedWire.push(wire);
        }

        var required = OISPropertyPaths(filtering, @"RequiredProperties");

        for (index = 0; index < required.length; index++)
            if (usedWire.indexOf(required[index]) === -1)
            {
                if (error)
                    @deref(error) = [self notAllowed:[CPString stringWithFormat:@"list rows without a filter on %@", required[index]] entity:entity term:@"FilterRestrictions"];

                return nil;
            }
    }

    if ([fetch resultType] === CPCountResultType)
    {
        var counting = [self capability:@"Capabilities.CountRestrictions" forEntity:entity];

        if (OISIsRecord(counting) && OISRefused([counting objectForKey:@"Countable"]))
        {
            /* Counted here: the keys of the rows. */
            @deref(countLocally) = YES;
            [sent setResultType:CPManagedObjectIDResultType];
        }
    }

    var sorting = [self capability:@"Capabilities.SortRestrictions" forEntity:entity],
        descriptors = [fetch sortDescriptors] || [],
        local = NO;

    if (descriptors.length && OISIsRecord(sorting))
    {
        var unsortable = OISPropertyPaths(sorting, @"NonSortableProperties");

        local = OISRefused([sorting objectForKey:@"Sortable"]);

        for (index = 0; index < descriptors.length; index++)
            if ([descriptors[index] key] != nil && unsortable.indexOf([_mapper propertyPathForKeyPath:[descriptors[index] key] entity:entity]) !== -1)
                local = YES;

        if (local)
        {
            @deref(sortLocally) = YES;
            [sent setSortDescriptors:nil];
        }
    }

    var top = !OISRefused([self capability:@"Capabilities.TopSupported" forEntity:entity]),
        skipping = !OISRefused([self capability:@"Capabilities.SkipSupported" forEntity:entity]),
        offset = [fetch fetchOffset] || 0,
        most = [fetch fetchLimit] || 0;

    /* Sorted here, every row is needed before the skip and the limit. */
    if (local || !skipping || (!top && offset))
    {
        @deref(skip) = offset;
        @deref(limit) = most;
        [sent setFetchOffset:0];
        [sent setFetchLimit:0];

        if (!local && top && most)
            [sent setFetchLimit:offset + most];
    }
    else if (!top)
    {
        @deref(limit) = most;
        [sent setFetchLimit:0];
    }

    var select = [self capability:@"Capabilities.SelectSupport" forEntity:entity];

    if (OISIsRecord(select) && OISRefused([select objectForKey:@"Supported"]))
        [sent setPropertiesToFetch:nil];

    return sent;
}

/* Sorted, skipped and limited here, as the service would have. */
- (CPArray)finishLocally:(CPArray)results sort:(CPArray)sort skip:(CPUInteger)skip limit:(CPUInteger)limit context:(CPManagedObjectContext)context
{
    if ([sort count])
    {
        var identifiers = [results[0] isKindOfClass:[CPManagedObjectID class]];

        if (identifiers && context != nil)
        {
            var objects = [];

            for (var index = 0; index < results.length; index++)
                objects.push([context objectWithID:results[index]]);

            results = [[objects sortedArrayUsingDescriptors:sort] valueForKey:@"objectID"];
        }
        else if (!identifiers)
            results = [results sortedArrayUsingDescriptors:sort];
    }

    if (skip)
        results = (skip < results.length) ? results.slice(skip) : [];

    if (limit && results.length > limit)
        results = results.slice(0, limit);

    return results;
}

/* A change the service's Capabilities refuse, before anything is sent. */
- (BOOL)checkCapabilitiesOf:(CPManagedObject)object change:(CPString)change error:(@ref)error
{
    if (_schema == nil)
        return YES;

    var term = [CPString stringWithFormat:@"Capabilities.%@Restrictions", change],
        restrictions = [self capability:term forEntity:[object entity]],
        member = (change === @"Insert") ? @"Insertable" : ((change === @"Update") ? @"Updatable" : @"Deletable");

    if (OISIsRecord(restrictions) && OISRefused([restrictions objectForKey:member]))
    {
        if (error)
            @deref(error) = [self notAllowed:[change lowercaseString] entity:[object entity] term:change + @"Restrictions"];

        return NO;
    }

    return YES;
}

/* Properties a POST (or a PATCH) is not to carry: Non*Properties. */
- (CPArray)unwritablePropertiesOf:(CPEntityDescription)entity insert:(BOOL)insert
{
    if (_schema == nil)
        return [];

    var restrictions = [self capability:insert ? @"Capabilities.InsertRestrictions" : @"Capabilities.UpdateRestrictions" forEntity:entity];

    return OISPropertyPaths(restrictions, insert ? @"NonInsertableProperties" : @"NonUpdatableProperties");
}

/* --- fetch / save ----------------------------------------------------- */

- (ODataQueryBuilder)builder
{
    return _builder;
}

/* Port only: -rowsForPath:options:limit:pageSize:URL:error:, answered
   later: handler(rows, url, error). */
- (void)_rowsForPath:(CPString)path options:(ODataQueryOptions)options limit:(CPUInteger)limit pageSize:(CPUInteger)pageSize then:(Function)handler
{
    var error = nil,
        url = [_builder URLForPath:path options:options error:@ref(error)];

    if (url == nil)
        return handler(nil, nil, error);

    [self _rowsAtURL:url limit:limit pageSize:pageSize then:function(rows, rowsError)
    {
        handler(rows, url, rowsError);
    }];
}

- (CPArray)objectIDsForRows:(CPArray)rows entity:(CPEntityDescription)entity URL:(CPURL)url error:(@ref)error
{
    var objectIDs = [];

    for (var index = 0; index < rows.length; index++)
    {
        var oid = OISIsObject(rows[index]) ? [self objectIDFromPayload:rows[index] entity:entity error:error] : nil;

        if (oid == nil)
            return nil;

        [self cacheNodeForObjectID:oid entity:[oid entity] payload:rows[index] error:nil];

        if (url != nil)
            [self noteMessagesIn:rows[index] URL:url objectID:oid];

        objectIDs.push(oid);
    }

    return objectIDs;
}

/* Port only.  What marks a fetch as one prepared before: its entity, its
   predicate and whether it takes in sub-entities.  The context asks with a
   copy of the request it was given, without its window or its order when
   it lays pending changes over the answer. */
- (CPString)_signatureOfFetch:(CPFetchRequest)fetch entity:(CPEntityDescription)entity
{
    var predicate = [fetch predicate],
        signature = [entity name] + "\n" + ((predicate != nil) ? [predicate predicateFormat] : "") + "\n" + ([fetch includesSubentities] ? "1" : "0");

    /* Rows are of what was asked of them. */
    if ([fetch resultType] === CPDictionaryResultType)
    {
        var names = function(properties)
        {
            var out = [];

            for (var index = 0; index < [properties count]; index++)
                out.push(OISKeyPathOf(properties[index]) || [properties[index] name] + @"=" + [[properties[index] expression] description]);

            return out.join(@",");
        };

        signature += "\n" + names([fetch propertiesToFetch]) + "\n" + names([fetch propertiesToGroupBy]) + "\n" +
                     (([fetch havingPredicate] != nil) ? [[fetch havingPredicate] predicateFormat] : "");
    }

    return signature;
}

/* Port only: ODataKit's -executeFetch:context:error: as far as it asks the
   service; what it read is kept as the fetch's answer. */
- (void)_prepareFetch:(CPFetchRequest)fetch context:(CPManagedObjectContext)context then:(Function)handler
{
    var entity = [self resolvedEntity:fetch];

    if (entity == nil)
        return handler(OISError(ODataIncrementalStoreErrorMissingEntitySet, [fetch entityName] || @"Unknown"));

    /* Pending changes are laid over every saved row the fetch finds, and
       its window taken of that: with changes pending, the rows up to the
       window's end are read; without, the window alone. */
    var asked = [fetch copy],
        offset = [fetch fetchOffset] || 0,
        limit = [fetch fetchLimit] || 0,
        whole = offset > 0 && [fetch includesPendingChanges] && [fetch resultType] !== CPDictionaryResultType &&
                [fetch resultType] !== CPCountResultType && [context hasChanges];

    [asked setEntity:entity];

    if (whole)
    {
        [asked setFetchOffset:0];
        [asked setFetchLimit:limit ? offset + limit : 0];
    }

    var answer = { request: fetch, signature: [self _signatureOfFetch:fetch entity:entity], offset: whole ? 0 : offset };

    [self _read:asked entity:entity context:context then:function(found, error)
    {
        if (found == nil)
            return handler(error);

        answer.count = found.count;
        answer.rows = found.rows;
        answer.objectIDs = found.objectIDs;
        [self _keepAnswer:answer];
        handler(nil);
    }];
}

/* Port only: -executeFetch:context:error: itself, answered later:
   handler(found, error), found being {count}, {rows} (dictionaries) or
   {objectIDs}. */
- (void)_read:(CPFetchRequest)original entity:(CPEntityDescription)entity context:(CPManagedObjectContext)context then:(Function)handler
{
    if ([original resultType] === CPDictionaryResultType && [self aggregates:original])
        return [self executeAggregateFetch:original entity:entity context:context then:handler];

    if ([original resultType] === CPDictionaryResultType && [self computes:original] && ![self sendsComputeForEntity:entity])
        return [self executeComputedFetchHere:original entity:entity context:context then:handler];

    var sortLocally = NO,
        countLocally = NO,
        skip = 0,
        limit = 0,
        error = nil,
        fetch = [self sendableFetch:original entity:entity sortLocally:@ref(sortLocally) skip:@ref(skip) limit:@ref(limit) count:@ref(countLocally) error:@ref(error)];

    if (fetch == nil)
        return handler(nil, error);

    /* The fetch, typed: what the service is asked. */
    var options = [_builder optionsForFetch:fetch entity:entity error:@ref(error)];

    if (options == nil)
        return handler(nil, error);

    var set = [_mapper collectionPathForEntity:entity];

    if ([fetch resultType] === CPCountResultType)
    {
        var url = [_builder URLForPath:set + @"/$count" options:options error:@ref(error)];

        if (url == nil)
            return handler(nil, error);

        var request = [CPURLRequest requestWithURL:url];

        [request setHTTPMethod:@"GET"];
        [request setValue:@"text/plain" forHTTPHeaderField:@"Accept"];

        [self _send:request then:function(response, sendError)
        {
            if (response == nil)
                return handler(nil, sendError);

            handler({ count: parseInt([response data], 10) || 0 }, nil);
        }];

        return;
    }

    [self _rowsForPath:set options:options limit:[fetch fetchLimit] pageSize:[fetch fetchBatchSize] then:function(rows, url, rowsError)
    {
        if (rows == nil)
            return handler(nil, rowsError);

        var sort = sortLocally ? [original sortDescriptors] : nil;

        if ([fetch resultType] === CPDictionaryResultType)
        {
            var dicts = [];

            for (var index = 0; index < rows.length; index++)
                dicts.push([self dictionaryFromPayload:rows[index] entity:entity properties:[original propertiesToFetch]]);

            return handler({ rows: [self finishLocally:dicts sort:sort skip:skip limit:limit context:context] }, nil);
        }

        /* Every row is a whole entity, so it is cached whether or not the
           fetch returns faults: firing the fault then costs nothing. */
        var idError = nil,
            kept = [self objectIDsForRows:rows entity:entity URL:url error:@ref(idError)];

        if (kept == nil)
            return handler(nil, idError);

        var objectIDs = [];

        for (var index = 0; index < kept.length; index++)
        {
            /* A set of a base type holds its derived types too; a fetch that
               does not include sub-entities leaves them out. */
            if (![fetch includesSubentities] && [kept[index] entity] !== entity && ![[[kept[index] entity] name] isEqualToString:[entity name]])
                continue;

            objectIDs.push(kept[index]);
        }

        var identifiers = [self finishLocally:objectIDs sort:sort skip:skip limit:limit context:context];

        handler(countLocally ? { count: identifiers.length } : { objectIDs: identifiers }, nil);
    }];
}

- (void)_keepAnswer:(JSObject)answer
{
    for (var index = _answers.length - 1; index >= 0; index--)
        if (_answers[index].signature === answer.signature && (_answers[index].count === undefined) === (answer.count === undefined) &&
            (_answers[index].rows === undefined) === (answer.rows === undefined))
            _answers.splice(index, 1);

    _answers.push(answer);

    if (_answers.length > OISAnswersKept)
        _answers.shift();
}

- (JSObject)_answerForFetch:(CPFetchRequest)fetch entity:(CPEntityDescription)entity
{
    var index;

    for (index = _answers.length - 1; index >= 0; index--)
        if (_answers[index].request === fetch)
            return _answers[index];

    var signature = [self _signatureOfFetch:fetch entity:entity],
        wantsCount = [fetch resultType] === CPCountResultType,
        wantsRows = [fetch resultType] === CPDictionaryResultType,
        counted = nil;

    for (index = _answers.length - 1; index >= 0; index--)
    {
        var answer = _answers[index];

        if (answer.signature !== signature)
            continue;

        if (wantsRows ? answer.rows !== undefined : answer.objectIDs !== undefined)
            return answer;

        if (wantsCount && answer.count !== undefined && counted == nil)
            counted = answer;
    }

    return counted;
}

/* What a fetch prepared before found; else, of the rows the store has
   read, those the fetch's predicate takes: a fetch not made with a
   CPAsynchronousFetchRequest is not sent to the service. */
- (id)executeFetch:(CPFetchRequest)fetch context:(CPManagedObjectContext)context error:(@ref)error
{
    var entity = [self resolvedEntity:fetch];

    if (entity == nil)
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorMissingEntitySet, [fetch entityName] || @"Unknown");

        return nil;
    }

    var answer = [self _answerForFetch:fetch entity:entity],
        offset = [fetch fetchOffset] || 0,
        limit = [fetch fetchLimit] || 0,
        resultType = [fetch resultType];

    if (answer == nil)
        return [self _executeFetchHere:fetch entity:entity context:context error:error];

    if (resultType === CPCountResultType)
        return [(answer.count !== undefined) ? answer.count : answer.objectIDs.length];

    var found = (resultType === CPDictionaryResultType) ? answer.rows : answer.objectIDs;

    /* The window asked for, of the window read. */
    if (offset > answer.offset)
        found = found.slice(offset - answer.offset);

    if (limit && found.length > limit)
        found = found.slice(0, limit);

    if (resultType === CPDictionaryResultType || resultType === CPManagedObjectIDResultType || context == nil)
        return found.slice();

    var objects = [];

    for (var index = 0; index < found.length; index++)
        objects.push([context objectWithID:found[index]]);

    return objects;
}

/* Port only: a fetch answered from the rows the store has. */
- (id)_executeFetchHere:(CPFetchRequest)fetch entity:(CPEntityDescription)entity context:(CPManagedObjectContext)context error:(@ref)error
{
    if ([fetch resultType] === CPDictionaryResultType || context == nil)
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedRequest, @"The service has not been asked: fetch with a CPAsynchronousFetchRequest.");

        return nil;
    }

    var objectIDs = [_nodeCache allKeys],
        predicate = [fetch predicate],
        objects = [],
        index;

    try
    {
        for (index = 0; index < objectIDs.length; index++)
        {
            var itsEntity = [objectIDs[index] entity];

            if ([fetch includesSubentities] ? ![itsEntity isKindOfEntity:entity] : ![[itsEntity name] isEqualToString:[entity name]])
                continue;

            var object = [context objectWithID:objectIDs[index]];

            if (predicate == nil || [predicate evaluateWithObject:object])
                objects.push(object);
        }
    }
    catch (exception)
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedRequest, @"The fetch's predicate is the service's to evaluate: fetch with a CPAsynchronousFetchRequest.");

        return nil;
    }

    if ([[fetch sortDescriptors] count])
        objects = [objects sortedArrayUsingDescriptors:[fetch sortDescriptors]];

    objects = [self finishLocally:objects sort:nil skip:[fetch fetchOffset] || 0 limit:[fetch fetchLimit] || 0 context:context];

    if ([fetch resultType] === CPCountResultType)
        return [objects.length];

    if ([fetch resultType] === CPManagedObjectIDResultType)
        return [objects valueForKey:@"objectID"];

    return objects;
}

/* --- grouping and aggregating ------------------------------------------ */

/* A dictionary fetch that groups (propertiesToGroupBy) or aggregates (a
   CPExpressionDescription of sum:, min:, max:, average:, count:). */
- (BOOL)aggregates:(CPFetchRequest)fetch
{
    if ([[fetch propertiesToGroupBy] count])
        return YES;

    var properties = [fetch propertiesToFetch] || [];

    for (var index = 0; index < properties.length; index++)
        if ([properties[index] isKindOfClass:[CPExpressionDescription class]] && !OISKeyPathOf(properties[index]) && OISIsAggregate(properties[index]))
            return YES;

    return NO;
}

/* Values computed from each row (unitPrice * 2), not grouped. */
- (BOOL)computes:(CPFetchRequest)fetch
{
    var properties = [fetch propertiesToFetch] || [];

    for (var index = 0; index < properties.length; index++)
        if ([properties[index] isKindOfClass:[CPExpressionDescription class]] && !OISKeyPathOf(properties[index]) && !OISIsAggregate(properties[index]))
            return YES;

    return NO;
}

/* $compute: 4.01, where the service does not say it has none
   (Capabilities.SelectSupport/ComputeSupported). */
- (BOOL)sendsComputeForEntity:(CPEntityDescription)entity
{
    if ([[_client configuration] version] !== @"4.01")
        return NO;

    var support = [self capability:@"Capabilities.SelectSupport" forEntity:entity];

    return !(OISIsRecord(support) && OISRefused([support objectForKey:@"ComputeSupported"]));
}

/* Whether a dictionary fetch names a dynamic property (dynamicProperties.Size),
   which $select can ask for by its name. */
- (BOOL)selectsDynamicProperties:(CPFetchRequest)fetch
{
    var entity = [self resolvedEntity:fetch],
        properties = [fetch propertiesToFetch] || [];

    for (var index = 0; index < properties.length; index++)
    {
        var property = properties[index],
            path = (typeof property === "string") ? property : ([property isKindOfClass:[CPExpressionDescription class]] ? OISKeyPathOf(property) : nil),
            parts = (path != nil) ? path.split(".") : [];

        if (parts.length > 1 && [_mapper attributeHoldsDynamicProperties:[[entity attributesByName] objectForKey:parts[0]]])
            return YES;
    }

    return NO;
}

/* FreeCoreData shapes grouped, aggregated and computed dictionary fetches
   itself unless the store says it does; this one does, and those that
   name a dynamic property, which $select asks the service for. */
- (BOOL)_canShapeDictionaryRequest:(CPFetchRequest)request
{
    return [self aggregates:request] || [self computes:request] || [self selectsDynamicProperties:request];
}

/* Where the service computes nothing: the rows, and each value computed
   here from its object.  (Port only: handler({rows}, error).) */
- (void)executeComputedFetchHere:(CPFetchRequest)fetch entity:(CPEntityDescription)entity context:(CPManagedObjectContext)context then:(Function)handler
{
    var rows = [fetch copy];

    [rows setEntity:entity];
    [rows setResultType:CPManagedObjectIDResultType];
    [rows setPropertiesToFetch:nil];

    if (context == nil)
        return handler(nil, OISError(ODataIncrementalStoreErrorUnsupportedRequest, @"A value computed here is computed of a context's object"));

    [self _read:rows entity:entity context:context then:function(found, error)
    {
        if (found == nil)
            return handler(nil, error);

        var properties = [fetch propertiesToFetch] || [],
            through = [];

        /* PORT: what a key path goes through (category.name) is read
           first: ODataKit's objects read it as they are asked, which here
           cannot wait. */
        for (var each = 0; each < properties.length; each++)
        {
            var keyPath = OISKeyPathOf(properties[each]);

            if (keyPath != nil && keyPath.indexOf(".") !== -1 && through.indexOf(keyPath) === -1 &&
                ![_mapper attributeHoldsDynamicProperties:[[entity attributesByName] objectForKey:keyPath.split(".")[0]]])
                through.push(keyPath);
        }

        [self _valuesAtKeyPaths:through ofObjectIDs:found.objectIDs context:context then:function(read, readError)
        {
            if (read == nil)
                return handler(nil, readError);

            var out = [];

            for (var index = 0; index < found.objectIDs.length; index++)
            {
                var object = [context objectWithID:found.objectIDs[index]],
                    row = @{};

                for (var each = 0; each < properties.length; each++)
                {
                    /* An attribute, a key path, or an expression to evaluate. */
                    var property = properties[each],
                        keyPath = OISKeyPathOf(property),
                        value = nil;

                    try
                    {
                        value = (keyPath != nil) ? [object valueForKeyPath:keyPath] : [[property expression] expressionValueWithObject:object context:nil];
                    }
                    catch (exception)
                    {
                        value = nil;   /* a null operand */
                    }

                    /* PORT: arithmetic on nil is NaN here, where Cocoa's raises. */
                    if (typeof value === "number" && isNaN(value))
                        value = nil;

                    var name = (typeof property === "string") ? property : [property name];

                    if (value != nil && value !== [CPNull null])
                        [row setObject:value forKey:name];
                }

                out.push(row);
            }

            handler({ rows: out }, nil);
        }];
    }];
}

/* Rows grouped and aggregated (Data Aggregation): by $apply where the
   service says it has it (Aggregation.ApplySupported), else here over the
   rows it sends. havingPredicate, the sort, the offset and the limit
   follow the grouping in $apply as far as the service can take them
   (stepsAfterGrouping:), and are applied here otherwise. Keys are as Core
   Data's: the grouped key paths (category.name) and the expressions' names. */
/* What a grouping fetch asks, by key path: the grouped key paths, the
   aggregates as Core Data's key paths name them (local) and as the wire
   does, what each row gives, and the aggregates' result types and
   attributes. NO, with the reason, for one that cannot be done. */
- (BOOL)planAggregateFetch:(CPFetchRequest)fetch entity:(CPEntityDescription)entity keyPaths:(CPArray)keyPaths local:(CPArray)local wire:(CPArray)wire outputs:(CPArray)outputs resultTypes:(JSObject)resultTypes aggregateAttributes:(JSObject)aggregateAttributes error:(@ref)error
{
    var grouped = [fetch propertiesToGroupBy] || [],
        properties = [fetch propertiesToFetch] || [],
        methods = { "sum:": @"sum", "min:": @"min", "max:": @"max", "average:": @"average", "count:": @"$count" },
        index;

    for (index = 0; index < grouped.length; index++)
    {
        var keyPath = OISKeyPathOf(grouped[index]);

        if (keyPath == nil || OISAttributeAtKeyPath(entity, keyPath) == nil)
        {
            if (error)
                @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedRequest, [CPString stringWithFormat:@"Grouping by %@", grouped[index]]);

            return NO;
        }

        keyPaths.push(keyPath);
    }

    for (index = 0; index < properties.length; index++)
    {
        var property = properties[index];

        if (![property isKindOfClass:[CPExpressionDescription class]] || OISKeyPathOf(property))
        {
            var keyPath = OISKeyPathOf(property);

            if (keyPath == nil || keyPaths.indexOf(keyPath) === -1)
            {
                if (error)
                    @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedRequest, [CPString stringWithFormat:@"%@ is fetched but not grouped by", property]);

                return NO;
            }

            outputs.push(keyPath);
            continue;
        }

        var e = [property expression],
            isFunction = [e expressionType] === CPFunctionExpressionType,
            method = isFunction ? methods[[e function]] : nil,
            argument = isFunction ? [[e arguments] firstObject] : nil,
            keyPath = (argument != nil && [argument expressionType] === CPKeyPathExpressionType) ? [argument keyPath] : nil,
            attribute = (keyPath != nil) ? OISAttributeAtKeyPath(entity, keyPath) : nil;

        if (method == nil || (attribute == nil && method !== @"$count"))
        {
            if (error)
                @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedExpression, [CPString stringWithFormat:@"%@: %@", [property name], e]);

            return NO;
        }

        var count = method === @"$count",
            /* The expression description's name is the alias: an OData
               identifier, as the model's names are (the mapper's). */
            here = [ODataAggregate aggregateOfPath:count ? nil : keyPath.split(".") method:count ? nil : method alias:[property name] error:error],
            there = (here != nil) ? [ODataAggregate aggregateOfPath:count ? nil : [_mapper propertyPathForKeyPath:keyPath entity:entity].split("/")
                                                              method:count ? nil : method alias:[property name] error:error] : nil;

        if (there == nil)
            return NO;

        local.push(here);
        wire.push(there);
        resultTypes[[property name]] = [property expressionResultType];

        if (attribute != nil)
            aggregateAttributes[[property name]] = attribute;

        outputs.push([property name]);
    }

    return YES;
}

/* What of a grouping fetch the service does after the grouping, as $apply
   steps: its havingPredicate as filter(), its sort as orderby(), then its
   offset and limit as skip() and top() when everything before them went
   too; each only where the service lists the transformation
   (Aggregation.ApplySupported/Transformations). The rest is done here, in
   that order: what went is set in the flags. */
- (CPArray)stepsAfterGrouping:(CPFetchRequest)fetch entity:(CPEntityDescription)entity keyPaths:(CPArray)keyPaths paths:(CPArray)paths aggregates:(CPArray)aggregates having:(@ref)having sort:(@ref)sort paging:(@ref)paging
{
    @deref(having) = NO;
    @deref(sort) = NO;
    @deref(paging) = NO;

    var apply = [self applySupportFor:entity],
        listed = [apply objectForKey:@"Transformations"],
        /* No list: every transformation (Data Aggregation section 5.1). */
        supported = Array.isArray(listed) ? listed : [@"filter", @"orderby", @"skip", @"top"],
        names = @{},
        steps = [],
        index;

    for (index = 0; index < keyPaths.length; index++)
        [names setObject:paths[index].join(@"/") forKey:keyPaths[index]];

    for (index = 0; index < aggregates.length; index++)
        [names setObject:[aggregates[index] alias] forKey:[aggregates[index] alias]];

    var filter = ([fetch havingPredicate] != nil && supported.indexOf(@"filter") !== -1) ? [_builder groupedFilterExpressionForPredicate:[fetch havingPredicate] names:names] : nil;

    if (filter != nil)
        steps.push([ODataApplyTransformation filterWithExpression:filter]);

    var havingThere = [fetch havingPredicate] == nil || filter != nil,
        order = ([[fetch sortDescriptors] count] && supported.indexOf(@"orderby") !== -1) ? [_builder groupedOrderItemsForSortDescriptors:[fetch sortDescriptors] names:names] : nil;

    if (order != nil)
        steps.push([ODataApplyTransformation orderByItems:order]);

    var sortThere = ![[fetch sortDescriptors] count] || order != nil,
        skip = ![fetch fetchOffset] || supported.indexOf(@"skip") !== -1,
        top = ![fetch fetchLimit] || supported.indexOf(@"top") !== -1;

    @deref(having) = havingThere;
    @deref(sort) = sortThere;

    if (havingThere && sortThere && skip && top)
    {
        if ([fetch fetchOffset])
            steps.push([ODataApplyTransformation skip:[fetch fetchOffset]]);

        if ([fetch fetchLimit])
            steps.push([ODataApplyTransformation top:[fetch fetchLimit]]);

        @deref(paging) = YES;
    }

    return steps;
}

/* What $apply the service has for an entity's set: its ApplySupported
   over the container's ApplySupportedDefaults (Data Aggregation section
   5.1), the one replacing the other's properties; nil for none. Either
   said null is none. */
- (CPDictionary)applySupportFor:(CPEntityDescription)entity
{
    var apply = [self capability:@"Aggregation.ApplySupported" forEntity:entity],
        defaults = ([_schema containerName] != nil) ? [_schema annotation:@"Aggregation.ApplySupportedDefaults" forTarget:[_schema containerName]] : nil;

    if (apply === [CPNull null] || defaults === [CPNull null] || (apply == nil && defaults == nil))
        return nil;

    var merged = @{};

    if (OISIsRecord(defaults))
        [merged addEntriesFromDictionary:defaults];

    if (OISIsRecord(apply))
        [merged addEntriesFromDictionary:apply];

    return merged;
}

/* $apply where the service says it has it (Aggregation.ApplySupported);
   nil where the rows are grouped here. */
- (CPArray)applyPathsFor:(CPArray)keyPaths entity:(CPEntityDescription)entity
{
    if ([self applySupportFor:entity] == nil)
        return nil;

    var paths = [];

    for (var index = 0; index < keyPaths.length; index++)
        paths.push([_mapper propertyPathForKeyPath:keyPaths[index] entity:entity].split("/"));

    return paths;
}

/* Grouped here: every row the predicate matches, with what the key paths
   go through, as object IDs. */
- (CPFetchRequest)rowsToGroupFor:(CPFetchRequest)fetch entity:(CPEntityDescription)entity keyPaths:(CPArray)keyPaths local:(CPArray)local
{
    var all = [CPFetchRequest fetchRequestWithEntityName:[entity name]],
        through = [],
        every = keyPaths.slice(),
        index;

    [all setEntity:entity];
    [all setPredicate:[fetch predicate]];

    for (index = 0; index < local.length; index++)
        every.push([local[index] path]);

    for (index = 0; index < every.length; index++)
    {
        if (every[index] == nil)
            continue;   /* $count */

        var parts = Array.isArray(every[index]) ? every[index] : every[index].split("."),
            path = parts.slice(0, parts.length - 1).join(@".");

        if (parts.length > 1 && through.indexOf(path) === -1)
            through.push(path);
    }

    [all setRelationshipKeyPathsForPrefetching:through];
    [all setResultType:CPManagedObjectIDResultType];

    return all;
}

- (CPURL)URLForFetchRequest:(CPFetchRequest)request error:(@ref)error
{
    /* Named by its entity, a request not yet used by a context has no
       entity, and raises when asked: given its entity here. */
    var fetch = [request copy],
        named = ([request entityName] != nil) ? [[[[self persistentStoreCoordinator] managedObjectModel] entitiesByName] objectForKey:[request entityName]] : nil;

    if (named != nil)
        [fetch setEntity:named];

    var entity = named || [self resolvedEntity:fetch];

    if (entity == nil)
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorMissingEntitySet, [fetch entityName] || @"Unknown");

        return nil;
    }

    if ([fetch resultType] !== CPDictionaryResultType || ![self aggregates:fetch])
    {
        var sortLocally = NO,
            countLocally = NO,
            skip = 0,
            limit = 0,
            sendable = [self sendableFetch:fetch entity:entity sortLocally:@ref(sortLocally) skip:@ref(skip) limit:@ref(limit) count:@ref(countLocally) error:error];

        return (sendable != nil) ? [_builder URLForFetch:sendable entity:entity error:error] : nil;
    }

    var keyPaths = [],
        local = [],
        wire = [];

    if (![self planAggregateFetch:fetch entity:entity keyPaths:keyPaths local:local wire:wire outputs:[] resultTypes:{} aggregateAttributes:{} error:error])
        return nil;

    var paths = [self applyPathsFor:keyPaths entity:entity];

    if (paths != nil)
    {
        var having = NO,
            sort = NO,
            paging = NO,
            after = [self stepsAfterGrouping:fetch entity:entity keyPaths:keyPaths paths:paths aggregates:wire having:@ref(having) sort:@ref(sort) paging:@ref(paging)];

        return [_builder URLForAggregateFetch:fetch entity:entity groupPaths:paths aggregates:wire after:after error:error];
    }

    return [_builder URLForFetch:[self rowsToGroupFor:fetch entity:entity keyPaths:keyPaths local:local] entity:entity error:error];
}

/* (Port only: answered later, handler({rows}, error).) */
- (void)executeAggregateFetch:(CPFetchRequest)fetch entity:(CPEntityDescription)entity context:(CPManagedObjectContext)context then:(Function)handler
{
    var keyPaths = [],
        local = [],
        wire = [],
        outputs = [],
        resultTypes = {},
        aggregateAttributes = {},
        error = nil;

    if (![self planAggregateFetch:fetch entity:entity keyPaths:keyPaths local:local wire:wire outputs:outputs resultTypes:resultTypes aggregateAttributes:aggregateAttributes error:@ref(error)])
        return handler(nil, error);

    /* Each row as nested dictionaries, as the key paths read them. */
    var rows = [],
        paths = [self applyPathsFor:keyPaths entity:entity],
        havingThere = NO,
        sortThere = NO,
        pagingThere = NO;

    var finish = function()
    {
        /* What the service did not do after the grouping, here. */
        var result = rows;

        if ([fetch havingPredicate] != nil && !havingThere)
            result = [result filteredArrayUsingPredicate:[fetch havingPredicate]];

        if ([[fetch sortDescriptors] count] && !sortThere)
            result = [result sortedArrayUsingDescriptors:[fetch sortDescriptors]];

        if (!pagingThere)
        {
            result = result.slice(Math.min([fetch fetchOffset] || 0, result.length));

            if ([fetch fetchLimit] && [fetch fetchLimit] < result.length)
                result = result.slice(0, [fetch fetchLimit]);
        }

        /* Flat, keyed as Core Data keys them; a value there is none of is
           left out. */
        var flat = [];

        for (var index = 0; index < result.length; index++)
        {
            var out = @{};

            for (var each = 0; each < outputs.length; each++)
            {
                var value = [result[index] valueForKeyPath:outputs[each]];

                if (value != nil && value !== [CPNull null])
                    [out setObject:value forKey:outputs[each]];
            }

            flat.push(out);
        }

        handler({ rows: flat }, nil);
    };

    if (paths != nil)
    {
        var after = [self stepsAfterGrouping:fetch entity:entity keyPaths:keyPaths paths:paths aggregates:wire having:@ref(havingThere) sort:@ref(sortThere) paging:@ref(pagingThere)],
            options = [_builder optionsForAggregateFetch:fetch entity:entity groupPaths:paths aggregates:wire after:after error:@ref(error)];

        if (options == nil)
            return handler(nil, error);

        [self _rowsForPath:[_mapper collectionPathForEntity:entity] options:options limit:0 pageSize:0 then:function(answers, url, rowsError)
        {
            if (answers == nil)
                return handler(nil, rowsError);

            for (var index = 0; index < answers.length; index++)
            {
                var answer = answers[index],
                    row = @{};

                for (var each = 0; each < keyPaths.length; each++)
                {
                    var json = answer;

                    for (var segment = 0; segment < paths[each].length; segment++)
                        json = OISIsObject(json) ? json[paths[each][segment]] : nil;

                    OISSetKeyPath(row, keyPaths[each], (json !== undefined && json !== null) ? [[_mapper values] coreDataValueForJSON:OISJSONObjects(json) attribute:OISAttributeAtKeyPath(entity, keyPaths[each])] : nil);
                }

                for (var each = 0; each < wire.length; each++)
                {
                    var alias = [wire[each] alias];

                    OISSetKeyPath(row, alias, [self aggregateValue:answer[alias] method:[wire[each] method] attribute:aggregateAttributes[alias] type:resultTypes[alias]]);
                }

                rows.push(row);
            }

            finish();
        }];

        return;
    }

    /* Here: every row, with what the key paths go through. */
    var all = [self rowsToGroupFor:fetch entity:entity keyPaths:keyPaths local:local];

    [self _read:all entity:entity context:context then:function(found, readError)
    {
        if (found == nil)
            return handler(nil, readError);

        /* Each row as what its key paths read, from the rows kept. */
        var needed = keyPaths.slice();

        for (var index = 0; index < local.length; index++)
            if ([local[index] path] != nil && needed.indexOf([local[index] path].join(@".")) === -1)
                needed.push([local[index] path].join(@"."));

        [self _valuesAtKeyPaths:needed ofObjectIDs:found.objectIDs context:context then:function(objects, valueError)
        {
            if (objects == nil)
                return handler(nil, valueError);

            var groups = [ODataAggregation groupObjects:objects byKeyPaths:keyPaths aggregates:local];

            for (var index = 0; index < groups.length; index++)
            {
                var group = groups[index],
                    keys = [group allKeys],
                    row = @{};

                for (var each = 0; each < keys.length; each++)
                    OISSetKeyPath(row, keys[each], ([group objectForKey:keys[each]] === [CPNull null]) ? nil : [group objectForKey:keys[each]]);

                /* Sums and averages of the type asked for, as the service's
                   would be. */
                for (var each = 0; each < local.length; each++)
                {
                    if ([local[each] method] === @"min" || [local[each] method] === @"max")
                        continue;

                    var alias = [local[each] alias];

                    OISSetKeyPath(row, alias, [self aggregateValue:[group objectForKey:alias] method:[local[each] method] attribute:nil type:resultTypes[alias]]);
                }

                rows.push(row);
            }

            finish();
        }];
    }];
}

/* What a key path reads of an object, through its to-one relationships,
   from the rows the store keeps.  (Port only: nil when it is read, the
   value set; else what has to be read first, {objectID} for a row or
   {objectID, relationship} for a to-one, which ODataKit reads there and
   then.) */
- (JSObject)_missingForValue:(@ref)value atKeyPath:(CPString)keyPath objectID:(CPManagedObjectID)objectID
{
    var parts = keyPath.split("."),
        at = objectID;

    @deref(value) = nil;

    for (var index = 0; index < parts.length; index++)
    {
        var node = [_nodeCache objectForKey:at];

        if (node == nil)
            return { objectID: at };

        var property = [[[at entity] propertiesByName] objectForKey:parts[index]];

        if (index + 1 === parts.length)
        {
            var found = (property != nil) ? [node valueForPropertyDescription:property] : nil;

            @deref(value) = (found === [CPNull null]) ? nil : found;

            return nil;
        }

        if (![property isKindOfClass:[CPRelationshipDescription class]] || [property isToMany])
            return nil;

        var related = [node valueForPropertyDescription:property];

        if (related == nil)
            related = [self newValueForRelationship:property forObjectWithID:at withContext:nil error:nil];

        if (related == nil)
            return { objectID: at, relationship: property };

        if (![related isKindOfClass:[CPManagedObjectID class]])
            return nil;

        at = related;
    }

    return nil;
}

/* Port only: what the key paths read of each object, as nested
   dictionaries; what the store has not read is read on the way:
   handler(objects, error). */
- (void)_valuesAtKeyPaths:(CPArray)keyPaths ofObjectIDs:(CPArray)objectIDs context:(CPManagedObjectContext)context then:(Function)handler
{
    var objects = [],
        at = 0;

    var go = function()
    {
        for (; at < objectIDs.length; at++)
        {
            var object = @{};

            for (var each = 0; each < keyPaths.length; each++)
            {
                var value = nil,
                    missing = [self _missingForValue:@ref(value) atKeyPath:keyPaths[each] objectID:objectIDs[at]];

                if (missing != nil)
                {
                    var read = function(error)
                    {
                        if (error != nil)
                            return handler(nil, error);

                        go();
                    };

                    if (missing.relationship != nil)
                        [self prepareValueForRelationship:missing.relationship forObjectWithID:missing.objectID withContext:context completionHandler:read];
                    else
                        [self prepareValuesForObjectWithID:missing.objectID withContext:context completionHandler:read];

                    return;
                }

                OISSetKeyPath(object, keyPaths[each], value);
            }

            objects.push(object);
        }

        handler(objects, nil);
    };

    go();
}

/* An aggregated value as the expression's type has it: min and max as
   the attribute's, the others as numbers of the result type. */
- (id)aggregateValue:(id)json method:(CPString)method attribute:(CPAttributeDescription)attribute type:(int)type
{
    if (json == nil || json === [CPNull null])
        return nil;

    if (attribute != nil && (method === @"min" || method === @"max"))
        return [[_mapper values] coreDataValueForJSON:OISJSONObjects(json) attribute:attribute];

    var number = (typeof json === "string") ? [CPDecimalNumber decimalNumberWithString:json]
               : ((json.isa !== undefined && [json isKindOfClass:[CPDecimalNumber class]]) ? json
               : ((typeof json === "number") ? [CPDecimalNumber decimalNumberWithString:String(json)] : nil));

    if (number == nil || isNaN([number doubleValue]))
        return nil;

    switch (type)
    {
        case CPInteger16AttributeType:
        case CPInteger32AttributeType:
        case CPInteger64AttributeType:
            return Math.trunc([number doubleValue]);

        case CPDoubleAttributeType:
        case CPFloatAttributeType:
            return [number doubleValue];

        default:
            return number;
    }
}

/* Port only: -rowsAtURL:limit:pageSize:error:, every row of a collection,
   following next links: handler(rows, error). */
- (void)_rowsAtURL:(CPURL)url limit:(CPUInteger)limit pageSize:(CPUInteger)pageSize then:(Function)handler
{
    [self _rowsAtURL:url limit:limit pageSize:pageSize trackChanges:NO then:function(rows, deltaLink, error)
    {
        handler(rows, error);
    }];
}

/* With trackChanges, asks for a delta link (Prefer: odata.track-changes,
   Part 1 section 8.2.8.6), which comes with the last page.
   (Port only: handler(rows, deltaLink, error).) */
- (void)_rowsAtURL:(CPURL)url limit:(CPUInteger)limit pageSize:(CPUInteger)pageSize trackChanges:(BOOL)trackChanges then:(Function)handler
{
    var preferences = [];

    if (pageSize)
        preferences.push([CPString stringWithFormat:@"odata.maxpagesize=%d", pageSize]);

    if (trackChanges)
        preferences.push(@"odata.track-changes");

    var headers = preferences.length ? { "Prefer": preferences.join(@",") } : nil,
        deltaLink = nil,
        rows = [],
        seen = {};

    var page = function(pageURL)
    {
        var absolute = [pageURL absoluteString] || @"";

        if (seen[absolute])
            return handler(nil, nil, OISError(ODataIncrementalStoreErrorDecoding, [CPString stringWithFormat:@"Next link loops back to %@", absolute]));

        seen[absolute] = true;

        [self _JSONAtURL:pageURL headers:headers then:function(json, error)
        {
            if (json == nil)
                return handler(nil, nil, error);

            if (json === [CPNull null])
                return handler(rows, deltaLink, nil);

            if (!OISIsObject(json))
                return handler(nil, nil, OISError(ODataIncrementalStoreErrorDecoding, [CPString stringWithFormat:@"Expected a JSON object from %@", absolute]));

            /* Of the collection; an entity's own, as its row is read. */
            if (json["value"] !== undefined)
                [self noteMessagesIn:json URL:pageURL objectID:nil];

            var value = json["value"],
                items = Array.isArray(value) ? value : [json];

            for (var index = 0; index < items.length; index++)
                if (OISIsObject(items[index]))
                    rows.push(items[index]);

            if (limit && rows.length >= limit)
                return handler(rows.slice(0, limit), nil, nil);

            var next = json["@odata.nextLink"],
                delta = json["@odata.deltaLink"];

            if (typeof delta === "string")
            {
                var resolved = [[CPURL URLWithString:delta relativeToURL:pageURL] absoluteURL];

                deltaLink = (resolved != nil) ? [self serviceURLForLink:resolved] : nil;
            }

            if (typeof next !== "string")
                return handler(rows, deltaLink, nil);

            page([[CPURL URLWithString:next relativeToURL:pageURL] absoluteURL]);
        }];
    };

    page(url);
}

/* Port only: the save is sent here, of the objects as they are now, one
   request after another; ODataKit sends it from
   -obtainPermanentIDsForObjects:error: (its POSTs) and -executeSave:error:.
   A request is made when its turn comes, so that one that names an object
   posted before it names it by the key the service gave. */
- (void)_prepareSave:(CPSaveChangesRequest)save context:(CPManagedObjectContext)context then:(Function)handler
{
    [self _sendSave:save context:context then:function(error)
    {
        /* The links the inserts set aside to follow this save's POSTs go
           with it: saved again, its objects' links are set aside anew.
           (ODataKit keeps those of objects POSTed as their IDs were
           obtained, which are on the service; here a save's POSTs are the
           save's, and one a failed save posted is written whole again.) */
        if (error != nil)
        {
            var inserted = [[save insertedObjects] allObjects] || [];

            for (var index = 0; index < inserted.length; index++)
                [_deferred removeObjectForKey:[inserted[index] objectID]];
        }

        handler(error);
    }];
}

/* Port only: ODataKit's -sendSave:error:. */
- (void)_sendSave:(CPSaveChangesRequest)save context:(CPManagedObjectContext)context then:(Function)handler
{
    var inserted = [[save insertedObjects] allObjects] || [],
        updated = [[save updatedObjects] allObjects] || [],
        deleted = [[save deletedObjects] allObjects] || [],
        operations = [],   /* {send: function(next), objectID} */
        referenced = [],   /* objects whose $ref requests may change their ETag */
        error = nil,
        index;

    for (index = 0; index < inserted.length; index++)
        if ([[inserted[index] objectID] isTemporaryID] && ![self checkCapabilitiesOf:inserted[index] change:@"Insert" error:@ref(error)])
            return handler(error);

    /* Validation.MultipleOf and Constraint: refused here, as the service
       would. */
    var changed = inserted.concat(updated);

    for (index = 0; index < changed.length; index++)
    {
        var violation = [_mapper vocabularyViolationOfObject:changed[index]];

        if (violation != nil)
            return handler(violation);
    }

    /* UpdateRestrictions are heeded below, for an object with something to
       send: one changed only as the inverse of a relationship written from
       its other side (a Language whose texts grew) sends nothing, and its
       set may well be read only. */
    var updatedByTheContext = updated.length;

    for (index = 0; index < deleted.length; index++)
        if (![self checkCapabilitiesOf:deleted[index] change:@"Delete" error:@ref(error)])
            return handler(error);

    /* What the service does not serve, as the objects are now. */
    var notServed = [self _whatIsNotServedOf:save];

    /* A save may move members from one collection to another. */
    _members = [CDValueMap map];
    _related = [CDValueMap map];
    _answers = [];
    _savePrepared = NO;

    /* The inserts, posted in dependency order, so that a new Product can
       bind to a new Category posted just before it; what a cycle leaves
       unbound is written after. */
    var posted = [],
        order = [self insertOrder:inserted];

    _unposted = [];

    for (index = 0; index < order.length; index++)
        _unposted.push([order[index] objectID]);

    for (index = 0; index < order.length; index++)
    {
        var object = order[index],
            temporaryID = [object objectID];

        _unposted.splice(0, 1);

        /* Posted by a save that then failed: its key stands, and what it
           is now is written over what was posted. */
        if (![temporaryID isTemporaryID] || [_assigned objectForKey:temporaryID] != nil)
        {
            updated.push(object);
            continue;
        }

        var write = [self writeForObject:object mode:OISWriteInsert posted:posted];

        posted.push(temporaryID);

        if ([[write deferred] count])
            [_deferred setObject:[[write deferred] copy] forKey:temporaryID];
        else
            [_deferred removeObjectForKey:temporaryID];

        operations.push([self _postOf:write object:object]);
    }

    _unposted = nil;

    /* What waited for an object to be posted: written as it is when its
       turn comes, its object having its key by then. */
    for (index = 0; index < order.length; index++)
        if ([_deferred objectForKey:[order[index] objectID]] != nil)
            operations.push([self _deferredWritesOf:order[index] referenced:referenced]);

    for (index = 0; index < updated.length; index++)
    {
        var write = [self writeForObject:updated[index] mode:OISWriteUpdate posted:posted];

        /* Not what a failed save posted: that is still its insert. */
        if (index < updatedByTheContext && ([write hasBody] || [[write references] count]) &&
            ![self checkCapabilitiesOf:updated[index] change:@"Update" error:@ref(error)])
            return handler(error);

        if ([[write references] count])
            referenced.push(updated[index]);

        if (![self _addPatchOf:write object:updated[index] to:operations error:@ref(error)])
            return handler(error);
    }

    var deletions = [self deleteOrder:deleted error:@ref(error)];

    if (deletions == nil)
        return handler(error);

    for (index = 0; index < deletions.length; index++)
    {
        var operation = [self _deleteOf:deletions[index] error:@ref(error)];

        if (operation == nil)
            return handler(error);

        operations.push(operation);
    }

    [self _sendOperations:operations then:function(failure, failed)
    {
        if (failure != nil)
        {
            [self _saveConflictFor:failure operation:failed save:save then:function(conflict)
            {
                handler(conflict || failure);
            }];

            return;
        }

        for (var each = 0; each < inserted.length; each++)
            [_deferred removeObjectForKey:[inserted[each] objectID]];

        [self keepWhatIsNotServedOf:save found:notServed];

        [self _readBack:referenced then:function()
        {
            _savePrepared = YES;
            handler(nil);
        }];
    }];
}

/* What the context asks once the save is prepared: it has been made. */
- (id)executeSave:(CPSaveChangesRequest)save error:(@ref)error
{
    if (!_savePrepared && ([[save insertedObjects] count] || [[save updatedObjects] count] || [[save deletedObjects] count]))
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedRequest, @"The service has not been asked: save with -saveWithCompletionHandler:.");

        return nil;
    }

    [self recordSave:save];
    _savePrepared = NO;
    _assigned = [CDValueMap map];

    return [];
}

/* --- history ---------------------------------------------------------- */

/* FreeCoreData's coordinator asks a store these for its history token. */
- (BOOL)_historyTrackingEnabled
{
    return _history != nil;
}

- (int)_lastHistoryTransactionNumber
{
    return [_history lastTransactionNumber] || 0;
}

/* A save, as a transaction; and what the store now knows of the rows the
   save touched, for -fetchRemoteChangesWithCompletionHandler:. */
- (void)recordSave:(CPSaveChangesRequest)save
{
    var inserted = [],
        updated = [CDValueMap map],
        deleted = [],
        context = nil,
        objects = [[save insertedObjects] allObjects] || [],
        index;

    for (index = 0; index < objects.length; index++)
    {
        inserted.push([self _identityOf:objects[index]]);
        context = context || [objects[index] managedObjectContext];
    }

    objects = [[save updatedObjects] allObjects] || [];

    for (index = 0; index < objects.length; index++)
    {
        [updated setObject:[[objects[index] changedValues] allKeys] forKey:[objects[index] objectID]];
        context = context || [objects[index] managedObjectContext];
    }

    objects = [[save deletedObjects] allObjects] || [];

    for (index = 0; index < objects.length; index++)
    {
        deleted.push([objects[index] objectID]);
        context = context || [objects[index] managedObjectContext];
    }

    [self recordInserted:inserted updated:updated deleted:deleted context:context];
}

/* Changes this store made at the service: what
   -fetchRemoteChangesWithCompletionHandler: compares against, and the
   persistent history. */
- (void)recordInserted:(CPArray)inserted updated:(CDValueMap)updated deleted:(CPArray)deleted context:(CPManagedObjectContext)context
{
    var changed = [updated allKeys],
        index;

    for (var name in _tracking)
    {
        if (!_tracking.hasOwnProperty(name))
            continue;

        var rows = [_tracking[name] rows];

        for (index = 0; index < inserted.length; index++)
            if ([[self trackedEntityFor:[inserted[index] entity]] name] === name)
                [rows setObject:[CPNull null] forKey:inserted[index]];

        for (index = 0; index < changed.length; index++)
            if ([rows objectForKey:changed[index]] != nil)
                [rows setObject:[CPNull null] forKey:changed[index]];

        for (index = 0; index < deleted.length; index++)
            [rows removeObjectForKey:deleted[index]];
    }

    [_history recordInserted:inserted updated:updated deleted:deleted author:[context transactionAuthor] contextName:[context name]];
}

/* --- batch updates and deletes ---------------------------------------- */

/* CPBatchUpdateRequest and CPBatchDeleteRequest (4.01's collection writes,
   Part 1 sections 11.4.13-14): PATCH or DELETE of Set/$filter(@f)/$each,
   where the set's Capabilities say it takes a filter segment (and a cast
   one, for a sub-entity); elsewhere, or for what a filter segment cannot
   say (a limit, $search, application time), the objects are fetched and
   each is written, in one change set. As with Core Data's own stores, no
   context is changed: merge the result's object IDs into those that need
   them (CPUpdatedObjectsKey, CPDeletedObjectsKey,
   +mergeChangesFromRemoteContextSave:intoContexts:).

   The work is done when the request is prepared, and its result kept
   for the request: an application executes one with the port's
   -[CPManagedObjectContext executeRequest:completionHandler:], which
   asks the store to prepare it first.  One executed with
   -executeRequest:error: alone, which is to answer at once, is refused. */

/* Port only: the request's work, and its result kept: handler(error). */
- (void)_prepareBatch:(CPPersistentStoreRequest)request work:(Function)work then:(Function)handler
{
    work(function(result, error)
    {
        if (result == nil)
            return handler(error);

        _batchResults.push({ request: request, result: result });
        handler(nil);
    });
}

/* Port only: what was prepared for the request, once. */
- (id)_batchResultFor:(CPPersistentStoreRequest)request error:(@ref)error
{
    for (var index = 0; index < _batchResults.length; index++)
        if (_batchResults[index].request === request)
            return _batchResults.splice(index, 1)[0].result;

    if (error)
        @deref(error) = OISError(ODataIncrementalStoreErrorUnsupportedRequest,
            @"The service has not been asked: prepare the batch request first (-prepareRequest:withContext:completionHandler:).");

    return nil;
}

/* (Port only: -executeBatchUpdate:context:error:, answered later:
   handler(result, error).) */
- (void)executeBatchUpdate:(CPBatchUpdateRequest)request context:(CPManagedObjectContext)context then:(Function)handler
{
    var entity = [request entity] || [[[[self persistentStoreCoordinator] managedObjectModel] entitiesByName] objectForKey:[request entityName]],
        restrictions = [self capability:@"Capabilities.UpdateRestrictions" forEntity:entity];

    if (OISIsRecord(restrictions) && OISRefused([restrictions objectForKey:@"Updatable"]))
        return handler(nil, [self notAllowed:@"update" entity:entity term:@"UpdateRestrictions"]);

    var body = @{},
        names = [],
        keys = [[request propertiesToUpdate] allKeys] || [];

    for (var index = 0; index < keys.length; index++)
    {
        /* PORT: a CPDictionary's key is a name, never a property description. */
        var key = keys[index],
            name = (key.isa !== undefined && [key isKindOfClass:[CPPropertyDescription class]]) ? [key name] : key,
            property = [[entity propertiesByName] objectForKey:name],
            value = [[request propertiesToUpdate] objectForKey:key];

        if (value != nil && value.isa !== undefined && [value isKindOfClass:[CPExpression class]])
        {
            if ([value expressionType] !== CPConstantValueExpressionType)
                return handler(nil, OISError(ODataIncrementalStoreErrorUnsupportedRequest,
                    [CPString stringWithFormat:@"%@.%@: a batch update sends a value to each; %@ is not one", [entity name], name, value]));

            value = [value constantValue];
        }

        if (value === [CPNull null])
            value = nil;

        /* Attributes, as Core Data's own batch updates take. */
        if (![property isKindOfClass:[CPAttributeDescription class]])
            return handler(nil, OISError(ODataIncrementalStoreErrorUnsupportedRequest,
                [CPString stringWithFormat:@"%@.%@: a batch update sets attributes", [entity name], name]));

        if ([_mapper attributeHoldsDynamicProperties:property])
        {
            /* Each entry set on every object; the rest left as they are,
               which one PATCH cannot know. */
            if (value == nil || value.isa === undefined || ![value isKindOfClass:[CPDictionary class]])
                return handler(nil, OISError(ODataIncrementalStoreErrorUnsupportedRequest,
                    [CPString stringWithFormat:@"%@.%@: a batch update sets dynamic properties from a dictionary of them (CPNull removes one)", [entity name], name]));

            [[_mapper values] addDynamicProperties:value toJSON:body];
            names.push(name);
            continue;
        }

        [body setObject:(value != nil) ? [[_mapper values] JSONForCoreDataValue:value attribute:property] : [CPNull null] forKey:[_mapper propertyForAttribute:property]];
        names.push(name);
    }

    var fetch = [CPFetchRequest fetchRequestWithEntityName:[entity name]];

    [fetch setEntity:entity];
    [fetch setPredicate:[request predicate]];
    [fetch setIncludesSubentities:[request includesSubentities]];

    [self writeEach:@"PATCH" fetch:fetch body:body restrictions:restrictions context:context then:function(objectIDs, error)
    {
        if (objectIDs == nil)
            return handler(nil, error);

        var updated = [CDValueMap map];

        for (var index = 0; index < objectIDs.length; index++)
            [updated setObject:names forKey:objectIDs[index]];

        [self recordInserted:[] updated:updated deleted:[] context:context];

        var result = [[OISBatchUpdateResult alloc] init];

        [result setStoreResultType:[request resultType]];
        [result setStoreResult:([request resultType] === CPUpdatedObjectIDsResultType) ? objectIDs
                             : (([request resultType] === CPUpdatedObjectsCountResultType) ? objectIDs.length : YES)];
        handler(result, nil);
    }];
}

/* (Port only: -executeBatchDelete:context:error:, answered later:
   handler(result, error).) */
- (void)executeBatchDelete:(CPBatchDeleteRequest)request context:(CPManagedObjectContext)context then:(Function)handler
{
    var fetch = [[request fetchRequest] copy],
        entity = [self resolvedEntity:fetch];

    if (entity == nil)
        return handler(nil, OISError(ODataIncrementalStoreErrorMissingEntitySet, [fetch entityName] || @"Unknown"));

    var restrictions = [self capability:@"Capabilities.DeleteRestrictions" forEntity:entity];

    if (OISIsRecord(restrictions) && OISRefused([restrictions objectForKey:@"Deletable"]))
        return handler(nil, [self notAllowed:@"delete" entity:entity term:@"DeleteRestrictions"]);

    [fetch setEntity:entity];
    [fetch setResultType:CPManagedObjectResultType];

    [self writeEach:@"DELETE" fetch:fetch body:nil restrictions:restrictions context:context then:function(objectIDs, error)
    {
        if (objectIDs == nil)
            return handler(nil, error);

        for (var index = 0; index < objectIDs.length; index++)
            [self forgetObjectID:objectIDs[index]];

        [self recordInserted:[] updated:[CDValueMap map] deleted:objectIDs context:context];

        var result = [[OISBatchDeleteResult alloc] init];

        [result setStoreResultType:[request resultType]];
        [result setStoreResult:([request resultType] === CPBatchDeleteResultTypeObjectIDs) ? objectIDs
                             : (([request resultType] === CPBatchDeleteResultTypeCount) ? objectIDs.length : YES)];
        handler(result, nil);
    }];
}

/* PATCH (with the body) or DELETE each object the fetch selects: the
   object IDs of those written; their rows, updated, kept.
   (Port only: answered later, handler(objectIDs, error).) */
- (void)writeEach:(CPString)method fetch:(CPFetchRequest)fetch body:(CPDictionary)body restrictions:(id)restrictions context:(CPManagedObjectContext)context then:(Function)handler
{
    var entity = [self resolvedEntity:fetch],
        error = nil,
        options = [_builder optionsForFetch:fetch entity:entity error:@ref(error)];

    if (options == nil)
        return handler(nil, error);

    var root = entity;

    while ([root superentity] != nil)
        root = [root superentity];

    var segments = [[_client configuration] version] === @"4.01" &&
                   OISIsRecord(restrictions) && [restrictions objectForKey:@"FilterSegmentSupported"] === YES &&
                   (entity === root || [restrictions objectForKey:@"TypecastSegmentSupported"] === YES),
        /* A filter segment says which, and nothing else: not how many, nor
           a search, nor a time ($select and $expand are only what a read
           reads). */
        filterOnly = ![options search] && ![[options apply] count] && ![[options compute] count] && ![[options temporalText] count] &&
                     ![fetch fetchLimit] && ![fetch fetchOffset] && ([fetch includesSubentities] || ![[entity subentities] count]);

    /* The members' changed relationships are read again. */
    _members = [CDValueMap map];
    _related = [CDValueMap map];
    _answers = [];

    if (segments && filterOnly)
        return [self sendEach:method entity:entity filter:[options filter] body:body then:handler];

    var ids = [fetch copy];

    [ids setEntity:entity];
    [ids setResultType:CPManagedObjectIDResultType];

    [self _read:ids entity:entity context:context then:function(found, readError)
    {
        if (found == nil)
            return handler(nil, readError);

        var objectIDs = found.objectIDs,
            operations = [];

        var operationFor = function(oid)
        {
            return [self _operation:function(makeError)
            {
                var url = [self editURLForObjectID:oid error:makeError];

                return (url != nil) ? [_client requestWithMethod:method URL:url body:body etag:nil error:makeError] : nil;
            }
            done:function(response, next)
            {
                var json = [[response data] length] ? [response JSONWithError:nil] : nil;

                if (OISIsObject(json))
                    [self cacheNodeForObjectID:oid entity:[oid entity] payload:json error:nil];
                else
                    [self discardCachedRowsForObjectIDs:[oid]];

                next(nil);
            }
            objectID:oid];
        };

        for (var index = 0; index < objectIDs.length; index++)
            operations.push(operationFor(objectIDs[index]));

        [self _sendOperations:operations then:function(failure, failed)
        {
            if (failure != nil)
                return handler(nil, failure);

            /* Port only: what was read to know which rows is the fetch's
               answer no longer. */
            _answers = [];
            handler(objectIDs, nil);
        }];
    }];
}

/* One request for them all: the rows it answers with are those written,
   entities for an update and removed entries, with their keys, for a
   delete.  (Port only: answered later, handler(objectIDs, error).) */
- (void)sendEach:(CPString)method entity:(CPEntityDescription)entity filter:(ODataExpression)filter body:(CPDictionary)body then:(Function)handler
{
    var path = [_mapper collectionPathForEntity:entity],
        each = [[ODataMutableQueryOptions alloc] init],
        error = nil;

    if (filter != nil)
    {
        var aliases = @{};

        [aliases setObject:filter forKey:@"f"];
        [each setAliases:aliases];
        path = path + @"/$filter(@f)";
    }

    var url = [_builder URLForPath:path + @"/$each" options:each error:@ref(error)],
        request = (url != nil) ? [_client requestWithMethod:method URL:url body:body etag:nil error:@ref(error)] : nil;

    if (request == nil)
        return handler(nil, error);

    [request setValue:@"return=representation" forHTTPHeaderField:@"Prefer"];

    [self _send:request then:function(response, failure)
    {
        if (response == nil)
            return handler(nil, failure);

        var jsonError = nil,
            json = [[response data] length] ? [response JSONWithError:@ref(jsonError)] : {};

        if (!OISIsObject(json))
            return handler(nil, jsonError);

        [self noteMessagesIn:json URL:url objectID:nil];

        var objectIDs = [],
            rows = Array.isArray(json["value"]) ? json["value"] : [];

        for (var index = 0; index < rows.length; index++)
        {
            var row = rows[index];

            if (!OISIsObject(row))
                continue;

            var idError = nil,
                oid = [self objectIDFromPayload:row entity:entity error:@ref(idError)];

            if (oid == nil)
                return handler(nil, idError);

            if (row["@odata.removed"] === undefined && row["@removed"] === undefined)
                [self cacheNodeForObjectID:oid entity:[oid entity] payload:row error:nil];

            objectIDs.push(oid);
        }

        handler(objectIDs, nil);
    }];
}

/* --- remote changes --------------------------------------------------- */

/* The entities whose sets are tracked: the option's, or every entity with
   a set of its own (a sub-entity in its base's set is read with it). */
- (CPArray)trackedEntities
{
    var model = [[self persistentStoreCoordinator] managedObjectModel],
        named = [[self options] objectForKey:ODataIncrementalStoreTrackedEntitiesOption],
        entities = [],
        index;

    if (Array.isArray(named))
    {
        for (index = 0; index < named.length; index++)
        {
            var entity = [[model entitiesByName] objectForKey:named[index]];

            if (entity != nil)
                entities.push(entity);
        }

        return entities;
    }

    /* The store's configuration's: the rest is another store's. */
    var all = ([self configurationName] != nil) ? [model entitiesForConfiguration:[self configurationName]] || [] : [model entities];

    all = all.slice().sort(function(a, b)
    {
        return [[a name] compare:[b name]];
    });

    for (index = 0; index < all.length; index++)
    {
        var entity = all[index];

        if ([self trackedEntityFor:entity] !== entity)
            continue;

        var type = [_mapper entityTypeForEntity:entity];

        if (_schema != nil && type != nil && [_schema entitySetForEntityType:type] == nil && [_schema entityTypeIsContained:type])
            continue;

        entities.push(entity);
    }

    return entities;
}

/* The entity whose set holds this one's rows. */
- (CPEntityDescription)trackedEntityFor:(CPEntityDescription)entity
{
    var e = entity;

    while ([e superentity] != nil && [[_mapper entitySetForEntity:e] isEqualToString:[_mapper entitySetForEntity:[e superentity]]])
        e = [e superentity];

    return e;
}

/* The names of the properties that differ between two rows of an object. */
- (CPArray)changedPropertiesFrom:(JSObject)old to:(JSObject)row entity:(CPEntityDescription)entity
{
    var names = [],
        attributes = [[entity attributesByName] allValues],
        relationships = [[entity relationshipsByName] allValues],
        index;

    for (index = 0; index < attributes.length; index++)
    {
        var attr = attributes[index];

        if ([_mapper attributeHoldsDynamicProperties:attr])
        {
            if (![[self dynamicPropertiesInPayload:old entity:entity] isEqual:[self dynamicPropertiesInPayload:row entity:entity]])
                names.push([attr name]);

            continue;
        }

        var wire = [_mapper propertyForAttribute:attr];

        if (row[wire] !== undefined && !OISSameJSON(old[wire], row[wire]))
            names.push([attr name]);
    }

    for (index = 0; index < relationships.length; index++)
    {
        var wire = [_mapper propertyForRelationship:relationships[index]];

        if (row[wire] !== undefined && !OISSameJSON(old[wire], row[wire]))
            names.push([relationships[index] name]);
    }

    return names;
}

/* A known object the service names by URL (a deleted entity's id). */
- (CPManagedObjectID)objectIDNamed:(CPString)url among:(CDValueMap)rows
{
    var decoded = OISWithoutPercentEncoding(url),
        objectIDs = [rows allKeys];

    for (var index = 0; index < objectIDs.length; index++)
    {
        var oid = objectIDs[index],
            path = [[ODataResourceIdentifier identifierFromReference:[self referenceObjectForObjectID:oid]] path],
            plain = OISWithoutPercentEncoding(path || @"");

        if (plain.length && (decoded.endsWith(@"/" + plain) || decoded === plain))
            return oid;

        var edit = [_editLinks objectForKey:oid];

        if (edit != nil && OISLastPathComponent(OISWithoutPercentEncoding([edit absoluteString] || @"")) === OISLastPathComponent(decoded))
            return oid;
    }

    return nil;
}

- (void)bumpVersionForObjectID:(CPManagedObjectID)objectID
{
    [_versions setObject:([_versions objectForKey:objectID] || 0) + 1 forKey:objectID];
}

/* One entry of a delta response (JSON Format section 15): an entity new
   or changed (perhaps only in part), a deleted one, a link added or taken
   away (a change to its source). */
- (void)applyDeltaEntry:(JSObject)entry tracking:(OISTracking)tracking entity:(CPEntityDescription)entity inserted:(CPArray)inserted updated:(CDValueMap)updated deleted:(CPArray)deleted
{
    var context = (typeof entry["@odata.context"] === "string") ? entry["@odata.context"] : @"",
        /* What the entry is, by the end of its context: 4.0 has
           #Customers/$link, 4.01 #$link as well (JSON Format section 15). */
        cut = Math.max(context.lastIndexOf("/"), context.lastIndexOf("#")),
        kind = (cut === -1) ? @"" : context.substring(cut + 1),
        rows = [tracking rows];

    var add = function(objectID, names)
    {
        var known = [updated objectForKey:objectID] || [];

        for (var index = 0; index < names.length; index++)
            if (known.indexOf(names[index]) === -1)
                known.push(names[index]);

        [updated setObject:known forKey:objectID];
    };

    if (kind === @"$link" || kind === @"$deletedLink")
    {
        var source = (typeof entry["source"] === "string") ? [self objectIDNamed:entry["source"] among:rows] : nil;

        if (source == nil)
            return;

        var relationships = [[[source entity] relationshipsByName] allValues],
            names = [];

        for (var index = 0; index < relationships.length; index++)
            if ([_mapper propertyForRelationship:relationships[index]] === entry["relationship"])
                names.push([relationships[index] name]);

        add(source, names);
        [self discardCachedRowsForObjectIDs:[source]];

        return;
    }

    if (entry["@odata.removed"] !== undefined || kind === @"$deletedEntity")
    {
        var name = (entry["@odata.id"] !== undefined) ? entry["@odata.id"] : entry["id"],
            oid = (typeof name === "string") ? [self objectIDNamed:name among:rows] : [self objectIDFromPayload:entry entity:entity error:nil];

        if (oid == nil)
            return;

        /* Its last row stays: merging the deletion into a context fires the
           object's fault, and the service no longer has it. */
        deleted.push(oid);
        [rows removeObjectForKey:oid];

        return;
    }

    var oid = [self objectIDFromPayload:entry entity:entity error:nil];

    if (oid == nil && typeof entry["@odata.id"] === "string")
        oid = [self objectIDNamed:entry["@odata.id"] among:rows];

    if (oid == nil)
        return;

    var old = [rows objectForKey:oid],
        row = Object.assign({}, OISIsObject(old) ? old : {}, entry);

    if (old != nil)
        add(oid, OISIsObject(old) ? [self changedPropertiesFrom:old to:entry entity:[oid entity]] : []);
    else
        inserted.push(oid);

    [rows setObject:row forKey:oid];
    [self cacheNodeForObjectID:oid entity:[oid entity] payload:row error:nil];
    [self bumpVersionForObjectID:oid];
}

/* (Port only: answered later, handler(error or nil).) */
- (void)changesOfEntity:(CPEntityDescription)entity inserted:(CPArray)inserted updated:(CDValueMap)updated deleted:(CPArray)deleted then:(Function)handler
{
    var tracking = _tracking[[entity name]];

    /* The whole set, compared with what was read last time. */
    var readAgain = function()
    {
        var error = nil,
            url = [_builder URLForFetch:[CPFetchRequest fetchRequestWithEntityName:[entity name]] entity:entity error:@ref(error)];

        if (url == nil)
            return handler(error);

        [self _rowsAtURL:url limit:0 pageSize:0 trackChanges:YES then:function(rows, deltaLink, rowsError)
        {
            if (rows == nil)
                return handler(rowsError);

            var now = [CDValueMap map],
                index;

            for (index = 0; index < rows.length; index++)
            {
                var row = rows[index],
                    idError = nil,
                    oid = [self objectIDFromPayload:row entity:entity error:@ref(idError)];

                if (oid == nil)
                    return handler(idError);

                [now setObject:row forKey:oid];

                var old = (tracking != nil) ? [[tracking rows] objectForKey:oid] : nil;

                if (tracking != nil && old == nil)
                    inserted.push(oid);
                else if (OISIsObject(old) && !OISSameRow(old, row))
                {
                    [updated setObject:[self changedPropertiesFrom:old to:row entity:[oid entity]] forKey:oid];
                    [self bumpVersionForObjectID:oid];
                }

                [self cacheNodeForObjectID:oid entity:[oid entity] payload:row error:nil];
            }

            var known = (tracking != nil) ? [[tracking rows] allKeys] : [];

            for (index = 0; index < known.length; index++)
                if ([now objectForKey:known[index]] == nil)
                    deleted.push(known[index]);   /* its last row stays, as for a delta's deletion */

            if (tracking == nil)
            {
                tracking = [[OISTracking alloc] init];
                _tracking[[entity name]] = tracking;
            }

            [tracking setRows:now];
            [tracking setDeltaLink:deltaLink];
            handler(nil);
        }];
    };

    if (tracking == nil || [tracking deltaLink] == nil)
        return readAgain();

    [self _rowsAtURL:[tracking deltaLink] limit:0 pageSize:0 trackChanges:NO then:function(entries, deltaLink, deltaError)
    {
        if (entries == nil)
        {
            /* 410 Gone: the service no longer follows the changes from there
               (its history was purged, say); the set is read again and
               compared. */
            if ([deltaError code] !== ODataIncrementalStoreErrorHTTP + 410)
                return handler(deltaError);

            return readAgain();
        }

        for (var index = 0; index < entries.length; index++)
            [self applyDeltaEntry:entries[index] tracking:tracking entity:entity inserted:inserted updated:updated deleted:deleted];

        /* Without a new delta link (TripPin sends none), the next call reads
           the whole set again and compares. */
        [tracking setDeltaLink:deltaLink];
        handler(nil);
    }];
}

/* What changed at the service since the store last looked (Part 1 section
   11.3, delta), for the entities in ODataIncrementalStoreTrackedEntitiesOption,
   or every entity with an entity set of its own (of the store's
   configuration, when it was added with one). The first call reads each
   set and starts tracking it: it reports no changes. Later calls follow
   the delta link the service gave, and where it gave none, read the set
   again and compare. The rows the store keeps are brought up to date, so
   the objects' next faults see the changes.

   The answer is a notification in the shape of
   CPManagedObjectContextDidSaveObjectIDsNotification (CPInsertedObjectIDsKey,
   CPUpdatedObjectIDsKey, CPDeletedObjectIDsKey), for
   -mergeChangesFromContextDidSaveNotification:. nil and the error when a
   request fails.

   (Port only: ODataKit's -fetchRemoteChanges: waits for the service; this
   answers later, handler(notification, error).) */
- (void)fetchRemoteChangesWithCompletionHandler:(Function)handler
{
    var inserted = [],
        updated = [CDValueMap map],
        deleted = [],
        entities = [self trackedEntities],
        at = 0;

    var next = function(error)
    {
        if (error != nil)
            return handler(nil, error);

        if (at < entities.length)
            return [self changesOfEntity:entities[at++] inserted:inserted updated:updated deleted:deleted then:next];

        var info = @{};

        if (inserted.length)
            [info setObject:[CPSet setWithArray:inserted] forKey:CPInsertedObjectIDsKey];

        if ([updated count])
            [info setObject:[CPSet setWithArray:[updated allKeys]] forKey:CPUpdatedObjectIDsKey];

        if (deleted.length)
            [info setObject:[CPSet setWithArray:deleted] forKey:CPDeletedObjectIDsKey];

        var transaction = [_history recordInserted:inserted updated:updated deleted:deleted author:ODataRemoteChangesAuthor contextName:nil];

        if (transaction != nil && [[[self options] objectForKey:CPPersistentStoreRemoteChangeNotificationPostOptionKey] boolValue])
        {
            var remote = @{};

            [remote setObject:[self identifier] || @"" forKey:CPStoreUUIDKey];
            [remote setObject:[transaction token] forKey:CPPersistentHistoryTokenKey];

            if ([self URL] != nil)
                [remote setObject:[self URL] forKey:@"storeURL"];

            [[CPNotificationCenter defaultCenter] postNotificationName:CPPersistentStoreRemoteChangeNotification
                                                                object:[self persistentStoreCoordinator] userInfo:remote];
        }

        handler([CPNotification notificationWithName:CPManagedObjectContextDidSaveObjectIDsNotification object:self userInfo:info], nil);
    };

    next(nil);
}

/* A write refused for its ETag (412): the object changed at the service
   since it was read; or not found (404): it was deleted there. Its row is
   read again and kept, so its version moves on, and the save fails as Core
   Data's own stores fail one (CPPersistentStoreSaveConflictsError, its
   conflicts under CPPersistentStoreSaveConflictsErrorKey), with the
   service's values as the cached and persisted snapshots, or none for an
   object it no longer has. A merge policy can then settle it, and the save
   be tried again.  (Port only: answered later, handler(error or nil).) */
- (void)_saveConflictFor:(CPError)failure operation:(JSObject)operation save:(CPSaveChangesRequest)save then:(Function)handler
{
    if ([failure code] !== ODataIncrementalStoreErrorOptimisticLocking && [failure code] !== ODataIncrementalStoreErrorHTTP + 404)
        return handler(nil);

    var objectID = (operation != nil) ? operation.objectID : nil,
        changed = ([[save updatedObjects] allObjects] || []).concat([[save deletedObjects] allObjects] || []),
        object = nil;

    for (var index = 0; index < changed.length; index++)
        if (objectID != nil && [[changed[index] objectID] isEqual:objectID])
            object = changed[index];

    if (object == nil)
        return handler(nil);

    var oldVersion = [self versionForObjectID:objectID];

    [self discardCachedRowsForObjectIDs:[objectID]];

    [self prepareValuesForObjectWithID:objectID withContext:[object managedObjectContext] completionHandler:function(readError)
    {
        var node = [_nodeCache objectForKey:objectID],
            snapshot = nil;

        if (node != nil)
        {
            var properties = [[object entity] properties];

            snapshot = @{};

            for (var index = 0; index < properties.length; index++)
            {
                var property = properties[index];

                if (![property isKindOfClass:[CPAttributeDescription class]] && ![property isKindOfClass:[CPRelationshipDescription class]])
                    continue;

                if ([property isKindOfClass:[CPRelationshipDescription class]] && [property isToMany])
                    continue;

                var value = [node valueForPropertyDescription:property];

                if (value != nil)
                    [snapshot setObject:value forKey:[property name]];
            }
        }
        else if ([[[readError userInfo] objectForKey:ODataErrorHTTPStatusKey] intValue] !== 404)
            return handler(nil);   /* it cannot be told what the service has */

        var conflict = [[CPMergeConflict alloc] initWithSource:object
                                                    newVersion:(node != nil) ? [node version] : oldVersion + 1
                                                    oldVersion:oldVersion
                                                cachedSnapshot:snapshot
                                             persistedSnapshot:snapshot],
            userInfo = @{};

        [userInfo setObject:@"The service has changed what this save changes" forKey:CPLocalizedDescriptionKey];
        [userInfo setObject:[conflict] forKey:CPPersistentStoreSaveConflictsErrorKey];
        [userInfo setObject:failure forKey:CPUnderlyingErrorKey];

        handler([CPError errorWithDomain:CPCocoaErrorDomain code:CPPersistentStoreSaveConflictsError userInfo:userInfo]);
    }];
}

/* Port only: a body with the paths of the objects posted since it was
   written put in. */
- (id)_resolved:(id)json
{
    if (OISIsPending(json))
    {
        var assigned = [_assigned objectForKey:[json temporaryID]];

        return (assigned != nil) ? [[ODataResourceIdentifier identifierFromReference:[self referenceObjectForObjectID:assigned]] path] : nil;
    }

    if (Array.isArray(json))
    {
        var items = [];

        for (var index = 0; index < json.length; index++)
            items.push([self _resolved:json[index]]);

        return items;
    }

    if (OISIsObject(json) && json.isa === undefined)
    {
        var object = {};

        for (var name in json)
            if (json.hasOwnProperty(name))
            {
                var value = [self _resolved:json[name]];

                /* A reference names its entity by URL. */
                object[name] = (name === "@odata.id" && OISIsPending(json[name]) && value != nil) ? [[self absoluteURLForPath:value] absoluteString] : value;
            }

        return object;
    }

    return json;
}

/* Port only: the operation that sends a request made when its turn comes
   (make() answers the request, or nil for nothing to send) and takes its
   response (done(response, next), next(error)). */
- (JSObject)_operation:(Function)make done:(Function)done objectID:(CPManagedObjectID)objectID
{
    return {
        objectID: objectID,
        make: make,     /* for a change set: the request, */
        done: done,     /* and what to do with its response */
        send: function(next)
        {
            var error = nil,
                operation = this,
                request = make(@ref(error));

            if (request == nil)
                return next(error);

            operation.request = request;

            [self _send:request then:function(response, sendError)
            {
                if (response == nil)
                    return next(sendError);

                var noted = function(failure)
                {
                    if (failure == nil)
                        [self noteMessagesOf:response operation:operation];

                    next(failure);
                };

                if (done != nil)
                    done(response, noted);
                else
                    noted(nil);
            }];
        }
    };
}

/* -addPostOf:object:to:error: */
- (JSObject)_postOf:(OISWrite)write object:(CPManagedObject)object
{
    var entity = [object entity],
        temporaryID = [object objectID],
        url = [CPURL URLWithString:[[[_client configuration] serviceRoot] absoluteString] + [_mapper entitySetForEntity:entity]];

    var operation = [self _operation:function(error)
    {
        return [_client requestWithMethod:@"POST" URL:url body:[self _resolved:[write body]] etag:nil error:error];
    } done:function(response, next)
    {
        [self _createdEntityFrom:response URL:url then:function(payload, error)
        {
            if (payload == nil)
                return next(error);

            var idError = nil,
                oid = [self objectIDFromPayload:payload entity:entity error:@ref(idError)];

            if (oid == nil)
                return next(idError);

            [_assigned setObject:oid forKey:temporaryID];
            [self cacheNodeForObjectID:oid entity:[oid entity] payload:payload error:nil];
            operation.objectID = oid;
            next(nil);
        }];
    } objectID:temporaryID];

    /* not in a change set: the next POST may need this one's key */
    operation.alone = YES;

    return operation;
}

/* Port only: an inserted object's deferred relationships, written when
   its turn comes (ODataKit: OISWriteDeferred, in -executeSave:error:). */
/* Each in turn: handler(failure, the operation that failed). */
- (void)_sendEach:(CPArray)operations then:(Function)handler
{
    var at = 0;

    var next = function(failure)
    {
        if (failure != nil)
            return handler(failure, operations[at - 1]);

        if (at >= operations.length)
            return handler(nil, nil);

        operations[at++].send(next);
    };

    next(nil);
}

/* A save of two or more requests is one $batch change set, so it takes
   effect whole or not at all (Part 1 section 11.7.4). $batch is required
   only of Advanced services: one that answers the batch request itself
   with 400, 404, 405, 415 or 501 has run none of it, and gets the requests
   one at a time from then on. Any other failure fails the save: TripPin,
   for one, can apply part of a batch and then answer 500.
   (Port only: handler(failure, the operation that failed).  The POSTs,
   which ODataKit sends from -obtainPermanentIDsForObjects:error:, and
   what waited for them, go first and one at a time, as there: each needs
   the key the one before it was given.) */
- (void)_sendOperations:(CPArray)operations then:(Function)handler
{
    var alone = [],
        together = [];

    for (var index = 0; index < operations.length; index++)
        (operations[index].make != nil && !operations[index].alone ? together : alone).push(operations[index]);

    [self _sendEach:alone then:function(failure, failed)
    {
        if (failure != nil)
            return handler(failure, failed);

        [self _sendTogether:together then:handler];
    }];
}

- (void)_sendTogether:(CPArray)operations then:(Function)handler
{
    if (!operations.length)
        return handler(nil, nil);

    var configuration = [_client configuration],
        batchSupport = [_schema capability:@"Capabilities.BatchSupport" forEntitySet:nil],
        supported = (batchSupport != nil && batchSupport.isa && [batchSupport isKindOfClass:[CPDictionary class]]) ? [batchSupport objectForKey:@"Supported"] : nil,
        batchable = !OISRefused([_schema capability:@"Capabilities.BatchSupported" forEntitySet:nil]) && !OISRefused(supported);

    if (!(operations.length > 1 && [configuration batchSaves] && !_batchRefused && batchable))
        return [self _sendEach:operations then:handler];

    var requests = [];

    for (var index = 0; index < operations.length; index++)
    {
        var error = nil,
            request = operations[index].make(@ref(error));

        if (request == nil)
            return handler(error, operations[index]);

        operations[index].request = request;
        requests.push(request);
    }

    [_client sendChangeSet:requests target:[OISCallback callbackWithFunction:function(exchange)
    {
        var responses = [exchange responses],
            batchError = [exchange error];

        if (batchError == nil && responses != nil)
        {
            /* what each answer means, in turn */
            var at = 0;

            var next = function(failure)
            {
                if (failure != nil)
                    return handler(failure, operations[at - 1]);

                if (at >= operations.length)
                    return handler(nil, nil);

                var operation = operations[at],
                    response = responses[at];

                at++;

                var noted = function(failure)
                {
                    if (failure == nil)
                        [self noteMessagesOf:response operation:operation];

                    next(failure);
                };

                if (operation.done != nil)
                    operation.done(response, noted);
                else
                    noted(nil);
            };

            return next(nil);
        }

        if (batchError == nil)
            batchError = OISError(ODataIncrementalStoreErrorDecoding, @"The service did not answer");

        var failedURL = [[batchError userInfo] objectForKey:CPURLErrorFailingURLErrorKey],
            failedText = (failedURL != nil && failedURL.isa && [failedURL respondsToSelector:@selector(absoluteString)]) ? [failedURL absoluteString] : failedURL,
            status = [[[batchError userInfo] objectForKey:ODataErrorHTTPStatusKey] intValue] || 0,
            path = (failedText || @"").split("?")[0],
            refused = path.endsWith("$batch") && (status === 400 || status === 404 || status === 405 || status === 415 || status === 501);

        if (!refused)
        {
            /* In a $batch the failed part is named. */
            var failed = nil;

            for (var each = 0; each < requests.length; each++)
                if (failedText != nil && [[requests[each] URL] absoluteString] === failedText)
                    failed = operations[each];

            return handler(batchError, failed);
        }

        /* Refused as JSON: multipart, which every service with $batch
           reads, from then on. */
        if ([configuration JSONBatch])
        {
            [configuration setJSONBatch:NO];

            return [self _sendTogether:operations then:handler];
        }

        _batchRefused = YES;
        [self _sendEach:operations then:handler];
    }] action:@selector(exchangeDidFinish:)];
}

/* A $ref request changes the entity, and may change its ETag, without
   returning it; read it back so the next write does not send a stale one.
   (Port only: one after another, then next().) */
- (void)_readBack:(CPArray)referenced then:(Function)next
{
    var at = 0;

    var each = function()
    {
        if (at >= referenced.length)
            return next();

        var object = referenced[at++],
            objectID = [self _identityOf:object];

        if ([_etags objectForKey:objectID] == nil)
            return each();

        var identifier = [self identifierFromObjectID:objectID error:nil],
            url = (identifier != nil) ? [_builder URLForReadingIdentifier:identifier entity:[object entity] error:nil] : nil;

        if (url == nil)
        {
            [_etags removeObjectForKey:objectID];
            return each();
        }

        [self _JSONAtURL:url headers:nil then:function(fresh, error)
        {
            if (OISIsObject(fresh))
                [self cacheNodeForObjectID:objectID entity:[object entity] payload:fresh error:nil];
            else
                [_etags removeObjectForKey:objectID];

            each();
        }];
    };

    each();
}

- (JSObject)_deferredWritesOf:(CPManagedObject)object referenced:(CPArray)referenced
{
    var temporaryID = [object objectID];

    return {
        objectID: temporaryID,
        send: function(next)
        {
            var write = [self writeForObject:object mode:OISWriteDeferred posted:[]],
                operations = [],
                error = nil;

            if ([[write references] count])
                referenced.push(object);

            if (![self _addPatchOf:write object:object to:operations error:@ref(error)])
                return next(error);

            var at = 0;

            var each = function(failure)
            {
                if (failure != nil || at >= operations.length)
                    return next(failure);

                operations[at++].send(each);
            };

            each(nil);
        }
    };
}

/* PATCH the body, if there is one, with the entity's ETag; then the $ref
   requests. Nothing at all for an object with nothing to send, such as the
   to-many side of a relationship whose to-one side was bound. */
- (BOOL)_addPatchOf:(OISWrite)write object:(CPManagedObject)object to:(CPArray)operations error:(@ref)error
{
    var objectID = [self _identityOf:object];

    if ([write hasBody])
    {
        var url = [self editURLForObjectID:objectID error:error];

        if (url == nil)
            return NO;

        var etag = [self currentETagForObjectID:objectID],
            values = @{},
            names = [[[object entity] attributesByName] allKeys];

        /* The object's values as they are now, for a service that answers
           a PATCH with neither the entity nor a body. */
        for (var index = 0; index < names.length; index++)
        {
            var value = [object valueForKey:names[index]];

            if (value != nil)
                [values setObject:value forKey:names[index]];
        }

        operations.push([self _operation:function(requestError)
        {
            return [_client requestWithMethod:@"PATCH" URL:url body:[self _resolved:[write body]] etag:etag error:requestError];
        } done:function(response, next)
        {
            [self _absorbResponse:response objectID:objectID entity:[object entity] values:values URL:url then:next];
        } objectID:objectID]);
    }

    return [self _addReferencesOf:write to:operations error:error];
}

- (BOOL)_addReferencesOf:(OISWrite)write to:(CPArray)operations error:(@ref)error
{
    var references = [write references];

    for (var index = 0; index < references.length; index++)
        operations.push([self _referenceOperation:references[index]]);

    return YES;
}

- (JSObject)_referenceOperation:(CPArray)reference
{
    return [self _operation:function(requestError)
    {
        var body = (reference[2] === [CPNull null]) ? nil : [self _resolved:reference[2]];

        return [_client requestWithMethod:reference[0] URL:reference[1] body:body etag:nil error:requestError];
    } done:nil objectID:nil];
}

- (JSObject)_deleteOf:(CPManagedObject)object error:(@ref)error
{
    var objectID = [object objectID],
        url = [self editURLForObjectID:objectID error:error];

    if (url == nil)
        return nil;

    var etag = [self currentETagForObjectID:objectID];

    return [self _operation:function(requestError)
    {
        return [_client requestWithMethod:@"DELETE" URL:url body:nil etag:etag error:requestError];
    } done:function(response, next)
    {
        [self forgetObjectID:objectID];
        next(nil);
    } objectID:objectID];
}

/* The entity a POST created. Prefer asks for it in the response; a service
   that answers 204 anyway gives its URL in Location (Part 1 section
   11.4.2), which is read back.  (Port only: handler(payload, error).) */
- (void)_createdEntityFrom:(ODataHTTPResponse)response URL:(CPURL)url then:(Function)handler
{
    var json = [[response data] length] ? [response JSONWithError:nil] : nil;

    var tagged = function(entity)
    {
        if (entity["@odata.etag"] === undefined && [response etag] != nil)
        {
            entity = Object.assign({}, entity);
            entity["@odata.etag"] = [response etag];
        }

        handler(entity, nil);
    };

    if (OISIsObject(json))
        return tagged(json);

    var location = [response valueForHeader:@"Location"] || [response valueForHeader:@"OData-EntityId"],
        created = [location length] ? [[CPURL URLWithString:location relativeToURL:url] absoluteURL] : nil;

    if (created == nil)
        return handler(nil, OISError(ODataIncrementalStoreErrorDecoding, [CPString stringWithFormat:@"POST %@ returned neither the entity nor its Location", [url lastPathComponent]]));

    [self _JSONAtURL:created headers:nil then:function(read, error)
    {
        if (read == nil)
            return handler(nil, error);

        if (!OISIsObject(read))
            return handler(nil, OISError(ODataIncrementalStoreErrorDecoding, [CPString stringWithFormat:@"Expected an entity at %@", created]));

        tagged(read);
    }];
}

/* After a PATCH: the entity as the service now has it. From the body when
   it sent one; else the object's own values, which the service just
   accepted, under the new ETag from the header. With neither body nor
   ETag header, an entity that had an ETag is read back, since sending the
   old one would fail the next write with 412.  (Port only: next(error);
   the object's values are those it had when the save was asked for.) */
- (void)_absorbResponse:(ODataHTTPResponse)response objectID:(CPManagedObjectID)objectID entity:(CPEntityDescription)entity values:(CPDictionary)values URL:(CPURL)url then:(Function)next
{
    var json = [[response data] length] ? [response JSONWithError:nil] : nil;

    if (OISIsObject(json))
    {
        if (json["@odata.etag"] === undefined && [response etag] != nil)
        {
            json = Object.assign({}, json);
            json["@odata.etag"] = [response etag];
        }

        [self cacheNodeForObjectID:objectID entity:entity payload:json error:nil];

        return next(nil);
    }

    var keep = function()
    {
        [self rememberETag:[response etag] forObjectID:objectID];

        var kept = [_nodeCache objectForKey:objectID],
            merged = @{},
            properties = [[entity relationshipsByName] allValues];

        /* The to-ones the row had are the row's still. */
        for (var index = 0; index < properties.length; index++)
        {
            var related = (kept != nil && ![properties[index] isToMany]) ? [kept valueForPropertyDescription:properties[index]] : nil;

            if (related != nil)
                [merged setObject:related forKey:[properties[index] name]];
        }

        [merged addEntriesFromDictionary:values];
        [_nodeCache setObject:[[CPIncrementalStoreNode alloc] initWithObjectID:objectID withValues:merged version:[self versionForObjectID:objectID]] forKey:objectID];
        next(nil);
    };

    if (![[response etag] length] && [_etags objectForKey:objectID] != nil)
    {
        [self _JSONAtURL:url headers:nil then:function(fresh, error)
        {
            if (OISIsObject(fresh))
            {
                [self cacheNodeForObjectID:objectID entity:entity payload:fresh error:nil];

                return next(nil);
            }

            [_etags removeObjectForKey:objectID];
            keep();
        }];

        return;
    }

    keep();
}

/* --- mapping ---------------------------------------------------------- */

/* Whether this side of a relationship is written. Core Data changes both
   sides of a relationship, and the service needs to hear it once:
   - to-one: always, as a bind;
   - to-many opposite a to-one: never, the to-one side's bind says it;
   - many-to-many: from one side only, the first by entity and then
     relationship name;
   - to-many with no inverse: always. */
- (BOOL)writesRelationship:(CPRelationshipDescription)rel
{
    if (![_mapper servesProperty:rel])
        return NO;

    if (![rel isToMany])
        return YES;

    var inverse = [rel inverseRelationship];

    /* An inverse the service does not serve cannot write the link: this does. */
    if (inverse == nil || ![_mapper servesProperty:inverse])
        return YES;

    if (![inverse isToMany])
        return NO;

    var order = [[[rel entity] name] compare:[[inverse entity] name]];

    if (order === CPOrderedSame)
        order = [[rel name] compare:[inverse name]];

    return order !== CPOrderedDescending;
}

/* Port only: the ID an object is written under: the one its POST gave,
   until the context gives it to the object. */
- (CPManagedObjectID)_identityOf:(CPManagedObject)object
{
    var objectID = [object objectID];

    return [objectID isTemporaryID] ? [_assigned objectForKey:objectID] || objectID : objectID;
}

/* The resource path of a related object ("Categories(2)"), or nil while it
   is unsaved: a temporary ID not yet assigned, or an object the save posts
   later.  (Port only: for an object the save posts earlier, `posted`, what
   stands for its path until it has one.) */
- (id)entityPathForObject:(CPManagedObject)target posted:(CPArray)posted
{
    var oid = [target objectID],
        index;

    for (index = 0; index < [_unposted count]; index++)
        if ([_unposted[index] isEqual:oid])
            return nil;

    if ([oid isTemporaryID])
    {
        var assigned = [_assigned objectForKey:oid];

        if (assigned == nil)
        {
            for (index = 0; index < posted.length; index++)
                if ([posted[index] isEqual:oid])
                    return [OISPendingPath pathOfObjectWithID:oid];

            return nil;
        }

        oid = assigned;
    }

    return [[ODataResourceIdentifier identifierFromReference:[self referenceObjectForObjectID:oid]] path];
}

/* Port only: a reference to the object at a path (@odata.id), which may be
   one yet to be had. */
- (JSObject)_referenceToPath:(id)path
{
    return { "@odata.id": OISIsPending(path) ? path : [[self absoluteURLForPath:path] absoluteString] };
}

- (ODataClient)client
{
    return _client;
}

- (ODataPropertyMapper)mapper
{
    return _mapper;
}

- (CPURL)canonicalURLForObjectID:(CPManagedObjectID)objectID error:(@ref)error
{
    var identifier = [self identifierFromObjectID:objectID error:error];

    return (identifier != nil) ? [self absoluteURLForPath:[identifier path]] : nil;
}

- (CPURL)absoluteURLForPath:(CPString)path
{
    return [[CPURL URLWithString:path relativeToURL:[[_client configuration] serviceRoot]] absoluteURL];
}

- (CPManagedObjectID)objectIDOf:(id)value
{
    return [value isKindOfClass:[CPManagedObject class]] ? [value objectID] : value;
}

- (OISWrite)writeForObject:(CPManagedObject)object mode:(int)mode posted:(CPArray)posted
{
    var write = [[OISWrite alloc] init],
        body = [write body],
        entity = [object entity],
        changed = (mode === OISWriteUpdate) ? [object changedValues] : nil,
        only = (mode === OISWriteDeferred) ? [_deferred objectForKey:[object objectID]] : nil,
        index;

    if (mode === OISWriteInsert && [_mapper entityIsDerivedInItsSet:entity])
        body["@odata.type"] = @"#" + [_mapper qualifiedTypeForEntity:entity];

    var unwritable = [self unwritablePropertiesOf:entity insert:mode === OISWriteInsert];

    if (mode !== OISWriteDeferred)
    {
        var keyAttributes = [_mapper keyAttributesForEntity:entity],
            keyNames = {},
            attributes = [[entity attributesByName] allValues];

        for (index = 0; index < [keyAttributes count]; index++)
            keyNames[[keyAttributes[index] name]] = true;

        for (index = 0; index < attributes.length; index++)
        {
            var attr = attributes[index],
                name = [attr name];

            if ([attr isTransient] || ![_mapper servesProperty:attr])
                continue;   /* not the service's */

            var value = [object primitiveValueForKey:name];

            if (keyNames[name])
            {
                /* A key goes in a POST only when the client chose it; the
                   service assigns the rest. Keys are never PATCHed. */
                if (mode === OISWriteInsert && OISKeyIsSet(value))
                    body[[_mapper propertyForAttribute:attr]] = [[_mapper values] JSONForCoreDataValue:value attribute:attr];

                continue;
            }

            if (mode === OISWriteUpdate && [changed objectForKey:name] == nil)
                continue;

            if ([_mapper attributeHoldsDynamicProperties:attr])
            {
                var old = (mode === OISWriteUpdate) ? [[object committedValuesForKeys:[name]] objectForKey:name] : nil;

                var dynamic = @{},
                    names;

                [[_mapper values] addDynamicProperties:OISDynamicChanges(old, value) toJSON:dynamic];
                names = [dynamic allKeys];

                for (var each = 0; each < names.length; each++)
                    body[names[each]] = [dynamic objectForKey:names[each]];
                continue;
            }

            /* What the service sets (Core.Computed, read only), and after
               the entity is made, what it will not change (Core.Immutable). */
            if ([_mapper attributeIsComputed:attr])
                continue;

            if (mode === OISWriteUpdate && [_mapper attributeIsImmutable:attr])
                continue;

            if (unwritable.indexOf([_mapper propertyForAttribute:attr]) !== -1)
                continue;

            var json = [[_mapper values] JSONForCoreDataValue:value attribute:attr];

            /* POST omits unset optional properties (section 11.4.2); PATCH
               sends null to clear one. */
            if (mode === OISWriteInsert && (json === null || json === undefined || json === [CPNull null]))
                continue;

            body[[_mapper propertyForAttribute:attr]] = (json === [CPNull null] || json === undefined) ? null : json;
        }
    }

    var identity = [self _identityOf:object],
        entityURL = (mode === OISWriteInsert || [identity isTemporaryID]) ? nil : [self editURLForObjectID:identity error:nil],
        relationships = [[[entity relationshipsByName] allValues] sortedArrayUsingFunction:function(a, b)
        {
            return [[a name] compare:[b name]];
        }];

    for (index = 0; index < relationships.length; index++)
    {
        var rel = relationships[index],
            name = [rel name];

        if (![self writesRelationship:rel])
            continue;

        if (only != nil && only.indexOf(name) === -1)
            continue;

        if (mode === OISWriteUpdate && [changed objectForKey:name] == nil)
            continue;

        var wire = [_mapper propertyForRelationship:rel],
            bindKey = wire + @"@odata.bind",
            refURL = (entityURL != nil) ? [CPURL URLWithString:[entityURL absoluteString] + @"/" + wire + @"/$ref"] : nil;

        if (![rel isToMany])
        {
            var target = [object valueForKey:name];

            if (mode === OISWriteInsert)
            {
                /* A bind in the POST: the only way to create an entity whose
                   relationship is required (JSON Format section 8.5). */
                if (target == nil)
                    continue;

                var path = [self entityPathForObject:target posted:posted];

                if (path != nil)
                {
                    body[bindKey] = path;
                    continue;
                }

                /* A one-to-one with an object posted after this one: its
                   POST binds back to this, which makes the link; nothing
                   waits. */
                var inverse = [rel inverseRelationship],
                    unposted = NO;

                for (var each = 0; each < [_unposted count]; each++)
                    if ([_unposted[each] isEqual:[target objectID]])
                        unposted = YES;

                if (unposted && inverse != nil && ![inverse isToMany] && [self writesRelationship:inverse] && [target valueForKey:[inverse name]] === object)
                    continue;

                [write deferred].push(name);
                continue;
            }

            /* Changing an existing entity's reference: PUT or DELETE its
               $ref (Part 1 sections 11.4.6.3, 11.4.6.2). */
            if (refURL == nil)
                continue;

            if (target != nil)
            {
                var path = [self entityPathForObject:target posted:posted];

                if (path == nil)
                    continue;

                [write references].push([@"PUT", refURL, [self _referenceToPath:path]]);
            }
            else
                [write references].push([@"DELETE", refURL, [CPNull null]]);

            continue;
        }

        var current = [[object valueForKey:name] allObjects] || [];

        if (mode === OISWriteInsert)
        {
            var paths = [];

            for (var each = 0; each < current.length; each++)
            {
                var path = [self entityPathForObject:current[each] posted:posted];

                if (path == nil)
                {
                    paths = nil;
                    [write deferred].push(name);
                    break;
                }

                paths.push(path);
            }

            if ([paths count])
                body[bindKey] = paths;

            continue;
        }

        /* Update, or deferred from an insert (where nothing was committed):
           POST a reference for each addition, DELETE one for each removal. */
        var before = [CPMutableSet set],
            after = [CPMutableSet set];

        if (mode === OISWriteUpdate && ![[object objectID] isTemporaryID])
        {
            var committed = [[object committedValuesForKeys:[name]] objectForKey:name],
                members = [committed respondsToSelector:@selector(allObjects)] ? [committed allObjects] : [];

            for (var each = 0; each < members.length; each++)
                [before addObject:[self objectIDOf:members[each]]];
        }

        for (var each = 0; each < current.length; each++)
        {
            var oid = [current[each] objectID];

            [after addObject:oid];

            if ([before containsObject:oid])
                continue;

            var path = [self entityPathForObject:current[each] posted:posted];

            if (path == nil || refURL == nil)
                continue;

            [write references].push([@"POST", refURL, [self _referenceToPath:path]]);
        }

        var gone = [before allObjects];

        for (var each = 0; each < gone.length; each++)
        {
            if ([after containsObject:gone[each]] || entityURL == nil)
                continue;

            var identifier = [self identifierFromObjectID:gone[each] error:nil],
                url = (identifier != nil) ? [_builder URLForReferenceFromEntityURL:entityURL relationship:rel target:[self absoluteURLForPath:[identifier path]]] : nil;

            if (url != nil)
                [write references].push([@"DELETE", url, [CPNull null]]);
        }
    }

    return write;
}

- (CPDictionary)dictionaryFromPayload:(JSObject)payload entity:(CPEntityDescription)entity properties:(CPArray)properties
{
    var out = @{},
        wanted = [properties count] ? properties : [[entity attributesByName] allKeys];

    for (var index = 0; index < wanted.length; index++)
    {
        var prop = wanted[index],
            isDescription = typeof prop !== "string" && [prop isKindOfClass:[CPExpressionDescription class]];

        if (isDescription && !OISKeyPathOf(prop))
        {
            /* $compute's: typed as the description says. */
            var raw = payload[[prop name]];

            if (raw === undefined || raw === null)
                continue;

            var typed = [[CPAttributeDescription alloc] init];

            [typed setName:[prop name]];
            [typed setAttributeType:[prop expressionResultType]];

            var value = ([typed attributeType] === CPUndefinedAttributeType) ? OISJSONObjects(raw) : [[_mapper values] coreDataValueForJSON:OISJSONObjects(raw) attribute:typed];

            if (value != nil)
                [out setObject:value forKey:[prop name]];

            continue;
        }

        var name = (typeof prop === "string") ? prop : [prop name],
            attributeName = isDescription ? OISKeyPathOf(prop) : name,
            parts = (attributeName != nil) ? attributeName.split(".") : [];

        if (parts.length && [_mapper attributeHoldsDynamicProperties:[[entity attributesByName] objectForKey:parts[0]]])
        {
            /* The bag, or one of its entries (dynamicProperties.Nickname). */
            var value = [self dynamicPropertiesInPayload:payload entity:entity];

            for (var each = 1; each < parts.length; each++)
                value = (value != nil && value.isa !== undefined && [value isKindOfClass:[CPDictionary class]]) ? [value objectForKey:parts[each]] : nil;

            if (value != nil)
                [out setObject:value forKey:name];

            continue;
        }

        if (attributeName != nil && attributeName.indexOf(".") !== -1)
        {
            /* Through to-one relationships: in the expanded rows. */
            var value = [self valueAtKeyPath:attributeName inPayload:payload entity:entity];

            if (value != nil)
                [out setObject:value forKey:name];

            continue;
        }

        var attr = (attributeName != nil) ? [[entity attributesByName] objectForKey:attributeName] : nil;

        if (attr == nil)
            continue;

        var raw = payload[[_mapper propertyForAttribute:attr]],
            value = (raw !== undefined && raw !== null) ? [[_mapper values] coreDataValueForJSON:OISJSONObjects(raw) attribute:attr] : nil;

        if (value != nil)
            [out setObject:value forKey:name];
    }

    return out;
}

/* A key path through to-one relationships, read from a row and the rows
   expanded into it. */
- (id)valueAtKeyPath:(CPString)keyPath inPayload:(JSObject)payload entity:(CPEntityDescription)entity
{
    var parts = keyPath.split("."),
        json = payload,
        at = entity;

    for (var index = 0; index + 1 < parts.length; index++)
    {
        var relationship = [[at relationshipsByName] objectForKey:parts[index]];

        if (relationship == nil || [relationship isToMany] || !OISIsObject(json))
            return nil;

        json = json[[_mapper propertyForRelationship:relationship]];
        at = [relationship destinationEntity];
    }

    var attribute = [[at attributesByName] objectForKey:parts[parts.length - 1]],
        raw = (OISIsObject(json) && attribute != nil) ? json[[_mapper propertyForAttribute:attribute]] : nil;

    return (raw !== undefined && raw !== null) ? [[_mapper values] coreDataValueForJSON:OISJSONObjects(raw) attribute:attribute] : nil;
}

- (CPManagedObjectID)objectIDFromPayload:(JSObject)payload entity:(CPEntityDescription)entity error:(@ref)error
{
    /* A row of a derived type says so (JSON Format section 4.5.3): its
       object is of the sub-entity standing for that type. A single entity
       may say it only by its context's cast. */
    entity = [_mapper entity:entity forTypeName:payload["@odata.type"] || OISCastInContext(payload["@odata.context"])];

    var keyAttrs = [_mapper keyAttributesForEntity:entity];

    if (![keyAttrs count])
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorMissingKey, [entity name] || @"?");

        return nil;
    }

    var keys = @{};

    for (var index = 0; index < keyAttrs.length; index++)
    {
        var attr = keyAttrs[index],
            wire = [_mapper propertyForAttribute:attr],
            raw = (payload[wire] !== undefined) ? payload[wire] : payload[[attr name]],
            /* With IEEE754Compatible an Int64 key arrives as "1": decoded,
               it is the same key, and the same object ID, as 1. */
            value = (raw !== undefined && raw !== null) ? [self referenceValue:[[_mapper values] coreDataValueForJSON:OISJSONObjects(raw) attribute:attr]] : nil;

        if (value == nil || value === [CPNull null])
        {
            if (error)
                @deref(error) = OISError(ODataIncrementalStoreErrorDecoding, [CPString stringWithFormat:@"Missing key %@", wire]);

            return nil;
        }

        [keys setObject:value forKey:wire];
    }

    var identifier = [self identifierForEntity:entity keys:keys],
        oid = [self newObjectIDForEntity:entity referenceObject:[identifier data]];

    /* No ETag from here: this may be a reference ($select=ProductID inside
       another row), whose ETag is the entity's current one while the row
       the store keeps may be older. -cacheNodeForObjectID: takes it with
       the row. */
    var editLink = payload["@odata.editLink"];

    if (typeof editLink === "string")
    {
        var resolved = [[CPURL URLWithString:editLink relativeToURL:[[_client configuration] serviceRoot]] absoluteURL];

        if (resolved != nil)
            [_editLinks setObject:resolved forKey:oid];
    }

    return oid;
}

/* What an entity's JSON names that is declared: the model's properties,
   what it could not map (OData.unmapped), and, with $metadata, every
   property of the type and its base types. An open type's dynamic
   properties are the rest. */
- (CPSet)declaredNamesOfEntity:(CPEntityDescription)entity
{
    var names = [CPMutableSet set],
        attributes = [[entity attributesByName] allValues],
        relationships = [[entity relationshipsByName] allValues],
        index;

    for (index = 0; index < attributes.length; index++)
        if (![_mapper attributeHoldsDynamicProperties:attributes[index]])
            [names addObject:[_mapper propertyForAttribute:attributes[index]]];

    for (index = 0; index < relationships.length; index++)
        [names addObject:[_mapper propertyForRelationship:relationships[index]]];

    for (var e = entity; e != nil; e = [e superentity])
    {
        /* ODataModelBuilder's ODataUserInfoUnmapped, which is not
           translated (LATER: ODataModelBuilder); its key is. */
        var unmapped = [[e userInfo] objectForKey:@"OData.unmapped"];

        if (typeof unmapped === "string" && unmapped.length)
            [names addObjectsFromArray:unmapped.split(",")];
    }

    var schema = [_mapper schema];

    for (var t = [_mapper entityTypeForEntity:entity]; t != nil; t = ([t baseType] != nil) ? [schema entityTypeNamed:[t baseType]] : nil)
    {
        [names addObjectsFromArray:[[t declaredProperties] allKeys]];
        [names addObjectsFromArray:[[t declaredNavigationProperties] allKeys]];
    }

    return names;
}

/* An open type's dynamic properties, from its JSON. */
- (CPDictionary)dynamicPropertiesInPayload:(JSObject)payload entity:(CPEntityDescription)entity
{
    return [[_mapper values] dynamicPropertiesInJSON:OISJSONObjects(payload) declared:[self declaredNamesOfEntity:entity]];
}

- (CPIncrementalStoreNode)cacheNodeForObjectID:(CPManagedObjectID)objectID entity:(CPEntityDescription)entity payload:(JSObject)payload error:(@ref)error
{
    var values = @{},
        attributes = [[entity attributesByName] allValues],
        index;

    for (index = 0; index < attributes.length; index++)
    {
        var attr = attributes[index];

        if ([_mapper attributeHoldsDynamicProperties:attr])
        {
            [values setObject:[self dynamicPropertiesInPayload:payload entity:entity] forKey:[attr name]];
            continue;
        }

        var raw = payload[[_mapper propertyForAttribute:attr]],
            value = (raw !== undefined && raw !== null) ? [[_mapper values] coreDataValueForJSON:OISJSONObjects(raw) attribute:attr] : nil;

        /* A value that cannot be this attribute's type (a date that does not
           parse) is left out rather than stored as the wrong class, and so
           is null: an attribute that is nil has no value in a node. */
        if (value != nil && value !== [CPNull null])
            [values setObject:value forKey:[attr name]];
    }

    /* Expanded navigation properties: a to-one's object ID goes in the node,
       so Core Data need not ask for it; a related entity that came whole is
       cached in its own right. */
    var relationships = [[entity relationshipsByName] allValues];

    for (index = 0; index < relationships.length; index++)
    {
        var rel = relationships[index],
            wire = [_mapper propertyForRelationship:rel],
            inline = payload[wire],
            destination = [rel destinationEntity];

        if (inline === undefined || destination == nil)
            continue;

        if (![rel isToMany])
        {
            if (inline === null)
                [values setObject:[CPNull null] forKey:[rel name]];
            else if (OISIsObject(inline))
            {
                var related = [self objectIDFromPayload:inline entity:destination error:nil];

                if (related == nil)
                    continue;

                [values setObject:related forKey:[rel name]];

                if ([self payloadIsWhole:inline entity:[related entity]])
                    [self cacheNodeForObjectID:related entity:[related entity] payload:inline error:nil];
            }
        }
        else if (Array.isArray(inline))
        {
            /* The members too, when they all came: none unnamed, and no
               Nav@odata.nextLink to more. */
            var members = (payload[wire + @"@odata.nextLink"] !== undefined) ? nil : [];

            for (var each = 0; each < inline.length; each++)
            {
                var related = OISIsObject(inline[each]) ? [self objectIDFromPayload:inline[each] entity:destination error:nil] : nil;

                if (related == nil)
                {
                    members = nil;
                    continue;
                }

                if (members != nil)
                    members.push(related);

                if ([self payloadIsWhole:inline[each] entity:destination])
                    [self cacheNodeForObjectID:related entity:[related entity] payload:inline[each] error:nil];
            }

            [self _setMembers:members ofRelationshipNamed:[rel name] forObjectID:objectID];
        }
    }

    /* What the service does not serve: as it was saved here, else nothing. */
    var kept = [_kept objectForKey:objectID] || {};

    for (var name in kept)
    {
        if (!kept.hasOwnProperty(name))
            continue;

        var property = [[entity propertiesByName] objectForKey:name],
            isRelationship = [property isKindOfClass:[CPRelationshipDescription class]];

        if (isRelationship && [property isToMany])
            continue;

        if (kept[name] !== [CPNull null] || isRelationship)
            [values setObject:kept[name] forKey:name];
    }

    [self rememberETag:payload["@odata.etag"] forObjectID:objectID];
    [self rememberStreamsIn:payload objectID:objectID];

    var node = [[CPIncrementalStoreNode alloc] initWithObjectID:objectID withValues:values version:[self versionForObjectID:objectID]];

    [_nodeCache setObject:node forKey:objectID];

    return node;
}

/* Whether an inline entity carries more than its key. A key-only one
   ($select=Key) names the entity; caching it would replace a good row
   with an empty one. An entity whose only attributes are its key has no
   more to carry: its key is the whole row, and is cached (a currency
   known by its code, expanded two levels down, would else be asked for
   again, one request each). */
- (BOOL)payloadIsWhole:(JSObject)payload entity:(CPEntityDescription)entity
{
    var keyAttributes = [_mapper keyAttributesForEntity:entity],
        keys = {},
        attributes = [[entity attributesByName] allValues],
        others = 0,
        index;

    for (index = 0; index < [keyAttributes count]; index++)
        keys[[keyAttributes[index] name]] = true;

    for (index = 0; index < attributes.length; index++)
    {
        if (keys[[attributes[index] name]])
            continue;

        others++;

        if (payload[[_mapper propertyForAttribute:attributes[index]]] !== undefined)
            return YES;
    }

    return others === 0;
}

/* --- streams ---------------------------------------------------------- */

/* Its media resource (@"") if it is a media entity, and its stream
   properties, as the schema has them; @"" alone without one. */
- (CPArray)streamNamesOfEntity:(CPEntityDescription)entity
{
    var type = [_mapper entityTypeForEntity:entity];

    if (type == nil)
        return [@""];

    var names = [];

    if ([_schema entityTypeHasStream:type])
        names.push(@"");

    return names.concat([_schema streamPropertiesOfEntityType:type] || []);
}

/* What a row says of its streams (JSON Format sections 4.5.10-13): each
   one's links, media ETag and content type. A stream the row says nothing
   of is at its conventional URL, and has no ETag to trust. */
- (void)rememberStreamsIn:(JSObject)payload objectID:(CPManagedObjectID)objectID
{
    var found = {},
        names = [self streamNamesOfEntity:[objectID entity]],
        what = [@"mediaReadLink", @"mediaEditLink", @"mediaEtag", @"mediaContentType"];

    for (var index = 0; index < names.length; index++)
    {
        var info = @{};

        for (var each = 0; each < what.length; each++)
        {
            var value = payload[names[index] + @"@odata." + what[each]];

            if (typeof value === "string")
                [info setObject:value forKey:what[each]];
        }

        if ([info count])
            found[names[index]] = info;
    }

    if (Object.keys(found).length)
        [_streams setObject:found forKey:objectID];
    else
        [_streams removeObjectForKey:objectID];
}

/* The name as the object's type has it, or nil with an error. A stream is
   named as $metadata names it; @"" is a media entity's media resource. */
- (CPString)streamNamed:(CPString)name objectID:(CPManagedObjectID)objectID error:(@ref)error
{
    var names = [self streamNamesOfEntity:[objectID entity]],
        spelled = [name length] ? ODataSchemaSpelling(name, names) : @"";

    /* Without $metadata any name is taken on trust. */
    if (names.indexOf(spelled) !== -1 || [_mapper entityTypeForEntity:[objectID entity]] == nil)
        return spelled;

    if (error)
        @deref(error) = OISError(ODataIncrementalStoreErrorNoStream, [name length]
            ? [CPString stringWithFormat:@"%@ has no stream property %@", [[objectID entity] name], name]
            : [CPString stringWithFormat:@"%@ is not a media entity", [[objectID entity] name]]);

    return nil;
}

/* What the object's last row said of it: mediaReadLink, mediaEditLink,
   mediaEtag, mediaContentType, as far as it said. */
- (CPDictionary)streamInfo:(CPString)name objectID:(CPManagedObjectID)objectID
{
    var info = ([_streams objectForKey:objectID] || {})[name];

    return (info != nil) ? [info copy] : @{};
}

/* A link from a row, or the stream's conventional URL: the entity's, then
   /$value or /Name. */
- (CPURL)streamURL:(CPString)name objectID:(CPManagedObjectID)objectID link:(CPString)link error:(@ref)error
{
    if ([link length])
    {
        var resolved = [[CPURL URLWithString:link relativeToURL:[[_client configuration] serviceRoot]] absoluteURL];

        if (resolved != nil)
            return [self serviceURLForLink:resolved];
    }

    var entity = [self editURLForObjectID:objectID error:error];

    if (entity == nil)
        return nil;

    return [CPURL URLWithString:[entity absoluteString] + @"/" + ([name length] ? name : @"$value")];
}

/* PORT: -streamDirectory and -fileNameForStream:objectID: are not here. A
   browser has no files to keep a stream in: what is downloaded is kept as
   it came (its bytes, a Uint8Array from ODataXHRTransport), for as long as
   the store is open and its media ETag is current. */

/* Downloaded, or what was downloaded before while its media ETag is
   current; nil with ODataIncrementalStoreErrorNoStream when there is
   nothing in it.  (Port only: ODataKit's -fileForStream:objectID:
   contentType:error:, answered later: handler(data, contentType, error).) */
- (void)_dataForStream:(CPString)name objectID:(CPManagedObjectID)objectID then:(Function)handler
{
    var info = [self streamInfo:name objectID:objectID],
        kept = ([_streamFiles objectForKey:objectID] || {})[name],
        there = kept != nil;

    /* Current: the ETag the row gives is the one it was downloaded at. */
    if (there && [info objectForKey:@"mediaEtag"] != nil && [info objectForKey:@"mediaEtag"] === kept.etag)
        return handler(kept.data, kept.type, nil);

    var error = nil,
        url = [self streamURL:name objectID:objectID link:[info objectForKey:@"mediaReadLink"] error:@ref(error)];

    if (url == nil)
        return handler(nil, nil, error);

    var request = [CPURLRequest requestWithURL:url];

    [request setHTTPMethod:@"GET"];
    [request setValue:@"*/*" forHTTPHeaderField:@"Accept"];

    if (there && kept.etag != nil)
        [request setValue:kept.etag forHTTPHeaderField:@"If-None-Match"];

    [self _send:request then:function(response, failure)
    {
        if (response == nil && there && [[[failure userInfo] objectForKey:ODataErrorHTTPStatusKey] intValue] === 304)
            return handler(kept.data, kept.type, nil);

        if (response == nil)
            return handler(nil, nil, failure);

        if ([response status] === 304 && there)
            return handler(kept.data, kept.type, nil);

        if ([response status] === 204)
            return handler(nil, nil, OISError(ODataIncrementalStoreErrorNoStream, [CPString stringWithFormat:@"Nothing is in %@", url]));

        var data = [response data],
            type = [response valueForHeader:@"Content-Type"] || [info objectForKey:@"mediaContentType"] || @"application/octet-stream",
            etag = [response etag] || [info objectForKey:@"mediaEtag"];

        if (data == nil)
            data = @"";

        [self keepStreamData:data name:name objectID:objectID etag:etag type:type];
        handler(data, type, nil);
    }];
}

/* (-keepStreamFile:name:objectID:etag:type:) */
- (void)keepStreamData:(id)data name:(CPString)name objectID:(CPManagedObjectID)objectID etag:(CPString)etag type:(CPString)type
{
    var files = [_streamFiles objectForKey:objectID];

    if (files == nil)
    {
        files = {};
        [_streamFiles setObject:files forKey:objectID];
    }

    files[name] = { data: data, etag: etag, type: type };

    /* What is known of the stream now is what was just read or written. */
    var streams = Object.assign({}, [_streams objectForKey:objectID] || {}),
        info = (streams[name] != nil) ? [streams[name] mutableCopy] : @{};

    if (etag != nil)
        [info setObject:etag forKey:@"mediaEtag"];
    else
        [info removeObjectForKey:@"mediaEtag"];

    if (type != nil)
        [info setObject:type forKey:@"mediaContentType"];

    streams[name] = info;
    [_streams setObject:streams forKey:objectID];
}

/* PUT (data) or DELETE (nil), with If-Match when its media ETag is known.
   (Port only: ODataKit's -putStream:objectID:data:contentType:error:,
   answered later: handler(error or nil). The data is what XMLHttpRequest
   sends: a string, a Uint8Array, an ArrayBuffer, a Blob.) */
- (void)_putStream:(CPString)name objectID:(CPManagedObjectID)objectID data:(id)data contentType:(CPString)contentType then:(Function)handler
{
    var info = [self streamInfo:name objectID:objectID],
        error = nil,
        url = [self streamURL:name objectID:objectID link:[info objectForKey:@"mediaEditLink"] error:@ref(error)];

    if (url == nil)
        return handler(error);

    var request = [CPURLRequest requestWithURL:url];

    [request setHTTPMethod:(data != nil) ? @"PUT" : @"DELETE"];

    if (data != nil)
    {
        [request setHTTPBody:data];
        [request setValue:[contentType length] ? contentType : @"application/octet-stream" forHTTPHeaderField:@"Content-Type"];
    }

    if ([info objectForKey:@"mediaEtag"] != nil)
        [request setValue:[info objectForKey:@"mediaEtag"] forHTTPHeaderField:@"If-Match"];

    [self _send:request then:function(response, failure)
    {
        if (response == nil)
            return handler(failure);

        /* The entity may have changed with it (its version, say): read again. */
        [self discardCachedRowsForObjectIDs:[objectID]];

        if (data == nil)
        {
            var files = [_streamFiles objectForKey:objectID],
                streams = [_streams objectForKey:objectID];

            if (files != nil)
                delete files[name];

            if (streams != nil)
            {
                streams = Object.assign({}, streams);
                delete streams[name];
                [_streams setObject:streams forKey:objectID];
            }

            return handler(nil);
        }

        /* The new media ETag: the response's, or, from a service that
           answers with the entity instead (TripPin: 200, no ETag header),
           its row's. */
        var etag = [response etag],
            body = ([response status] === 200 && [[response data] length]) ? [response JSONWithError:nil] : nil;

        if (OISIsObject(body))
        {
            [self cacheNodeForObjectID:objectID entity:[objectID entity] payload:body error:nil];
            etag = etag || [[self streamInfo:name objectID:objectID] objectForKey:@"mediaEtag"];
        }

        /* What was put is what is there: kept as downloaded, at the new ETag. */
        if (etag != nil)
            [self keepStreamData:data name:name objectID:objectID etag:etag type:contentType];
        else if ([_streamFiles objectForKey:objectID] != nil)
            delete [_streamFiles objectForKey:objectID][name];

        handler(nil);
    }];
}

/* POST a new media entity of the entity's set: its object ID, the row the
   service answered with kept.  (Port only: ODataKit's -postMediaEntity:
   data:contentType:error:, answered later: handler(objectID, error).) */
- (void)_postMediaEntity:(CPEntityDescription)entity data:(id)data contentType:(CPString)contentType then:(Function)handler
{
    var root = [[[_client configuration] serviceRoot] absoluteString] || @"";

    if (![root hasSuffix:@"/"])
        root += @"/";

    var url = [CPURL URLWithString:root + [_mapper collectionPathForEntity:entity]],
        request = [CPURLRequest requestWithURL:url];

    [request setHTTPMethod:@"POST"];
    [request setHTTPBody:data];
    [request setValue:[contentType length] ? contentType : @"application/octet-stream" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"return=representation" forHTTPHeaderField:@"Prefer"];

    [self _send:request then:function(response, failure)
    {
        if (response == nil)
            return handler(nil, failure);

        var error = nil,
            json = [response JSONWithError:@ref(error)];

        if (json == nil)
            return handler(nil, error);

        if (!OISIsObject(json))
            return handler(nil, OISError(ODataIncrementalStoreErrorDecoding, @"A new media entity came back without its row"));

        var objectID = [self objectIDFromPayload:json entity:entity error:@ref(error)];

        if (objectID == nil)
            return handler(nil, error);

        [self cacheNodeForObjectID:objectID entity:[objectID entity] payload:json error:nil];
        handler(objectID, nil);
    }];
}

/* --- ETags ------------------------------------------------------------ */

- (void)rememberETag:(id)etag forObjectID:(CPManagedObjectID)objectID
{
    if (typeof etag !== "string" || !etag.length)
        return;

    if ([_etags objectForKey:objectID] !== etag)
    {
        [_etags setObject:etag forKey:objectID];
        [_versions setObject:([_versions objectForKey:objectID] || 0) + 1 forKey:objectID];
    }
}

- (int)versionForObjectID:(CPManagedObjectID)objectID
{
    return [_versions objectForKey:objectID] || 1;
}

/* nil when the service has not given one: no If-Match is sent then, rather
   than one the service never issued. */
- (CPString)currentETagForObjectID:(CPManagedObjectID)objectID
{
    return [_etags objectForKey:objectID];
}

- (void)discardCachedRowsForObjectIDs:(CPArray)objectIDs
{
    if (objectIDs == nil)
    {
        _nodeCache = [CDValueMap map];
        _members = [CDValueMap map];
        _related = [CDValueMap map];
        _answers = [];

        return;
    }

    for (var index = 0; index < objectIDs.length; index++)
    {
        [_nodeCache removeObjectForKey:objectIDs[index]];
        [_members removeObjectForKey:objectIDs[index]];
        [_related removeObjectForKey:objectIDs[index]];
    }
}

/* Temporal.Update, Upsert or Delete (OData-Temporal section 4.3.2) on the
   set of an entity with application time (ODataTemporalPredicate.j),
   which the service does all or nothing. Each delta time slice is
   attribute values by Core Data name, its period included; a missing end
   is no end, and a missing object key attribute matches every object.
   Answers the slices the service made or changed (for Delete, the periods
   it took away) as attribute values. The rows kept of the entity are
   dropped, and the context's objects of it refreshed, so they and the
   next fetch show the timeline as it is now.
   (Port only: ODataKit's -performTemporalAction:onEntityNamed:
   deltaTimeslices:context:error: waits; this answers later,
   handler(slices, error).) */
- (void)performTemporalAction:(CPString)action onEntityNamed:(CPString)entityName deltaTimeslices:(CPArray)deltas context:(CPManagedObjectContext)context completionHandler:(Function)handler
{
    var entity = [[[[self persistentStoreCoordinator] managedObjectModel] entitiesByName] objectForKey:entityName];

    if ([@"Update", @"Upsert", @"Delete"].indexOf(action) === -1 || entity == nil)
        return handler(nil, OISError(ODataIncrementalStoreErrorUnsupportedRequest,
            [CPString stringWithFormat:@"Temporal.%@ on %@: Update, Upsert or Delete, on an entity of the model", action, entityName]));

    var slices = [],
        index;

    for (index = 0; index < [deltas count]; index++)
    {
        var delta = deltas[index],
            names = [delta allKeys],
            json = @{};

        for (var each = 0; each < names.length; each++)
        {
            var name = names[each],
                attribute = [[entity attributesByName] objectForKey:name];

            if (attribute == nil)
                return handler(nil, OISError(ODataIncrementalStoreErrorUnsupportedRequest,
                    [CPString stringWithFormat:@"%@ is not an attribute of %@: a delta time slice has attribute values", name, entityName]));

            var value = [delta objectForKey:name];

            if ([_mapper attributeHoldsDynamicProperties:attribute])
            {
                if (value != nil && value.isa !== undefined && [value isKindOfClass:[CPDictionary class]])
                    [[_mapper values] addDynamicProperties:value toJSON:json];

                continue;
            }

            [json setObject:(value === [CPNull null]) ? value : [[_mapper values] JSONForCoreDataValue:value attribute:attribute] forKey:[_mapper propertyForAttribute:attribute]];
        }

        slices.push({ "Timeslice": json });
    }

    var root = entity;

    while ([root superentity] != nil)
        root = [root superentity];

    var base = [[[_client configuration] serviceRoot] absoluteString] || @"";

    if (![base hasSuffix:@"/"])
        base += @"/";

    var error = nil,
        url = [CPURL URLWithString:[CPString stringWithFormat:@"%@%@/Org.OData.Temporal.V1.%@", base, [_mapper collectionPathForEntity:root], action]],
        request = [_client requestWithMethod:@"POST" URL:url body:{ "deltaTimeslices": slices } etag:nil error:@ref(error)];

    if (request == nil)
        return handler(nil, error);

    [self _send:request then:function(response, failure)
    {
        if (response == nil)
            return handler(nil, failure);

        var bodyError = nil,
            body = ([response status] === 204) ? {} : [response JSONWithError:@ref(bodyError)];

        if (!OISIsObject(body))
            return handler(nil, bodyError);

        var out = [],
            items = Array.isArray(body["value"]) ? body["value"] : [];

        for (var index = 0; index < items.length; index++)
        {
            var slice = OISIsObject(items[index]) ? items[index]["Timeslice"] : nil;

            if (OISIsObject(slice))
                out.push([self dictionaryFromPayload:slice entity:entity properties:nil]);
        }

        /* The timeline has changed: its rows are read again. */
        var objectIDs = [_nodeCache allKeys],
            stale = [];

        for (var index = 0; index < objectIDs.length; index++)
            if ([[objectIDs[index] entity] isKindOfEntity:root])
                stale.push(objectIDs[index]);

        [self discardCachedRowsForObjectIDs:stale];
        _answers = [];

        var registered = [[context registeredObjects] allObjects] || [];

        for (var index = 0; index < registered.length; index++)
            if ([[registered[index] entity] isKindOfEntity:root] && ![registered[index] hasChanges])
                [context refreshObject:registered[index] mergeChanges:NO];

        handler(out, nil);
    }];
}

- (void)forgetObjectID:(CPManagedObjectID)objectID
{
    [_nodeCache removeObjectForKey:objectID];
    [_members removeObjectForKey:objectID];
    [_related removeObjectForKey:objectID];
    [_streams removeObjectForKey:objectID];
    [_streamFiles removeObjectForKey:objectID];
    [_etags removeObjectForKey:objectID];
    [_versions removeObjectForKey:objectID];
    [_deferred removeObjectForKey:objectID];
    [_editLinks removeObjectForKey:objectID];
    [_kept removeObjectForKey:objectID];
}

/* Where an object is written: its edit link when the service gave one,
   else its conventional URL. An edit link on the service's own host keeps
   the service root's scheme and port. */
- (CPURL)editURLForObjectID:(CPManagedObjectID)objectID error:(@ref)error
{
    var link = [_editLinks objectForKey:objectID];

    if (link != nil)
        return [self serviceURLForLink:link];

    var identifier = [self identifierFromObjectID:objectID error:error];

    return (identifier != nil) ? [_builder URLForIdentifier:identifier error:error] : nil;
}

/* A link the service gave, on the service root's scheme and port when it
   is on its host. */
- (CPURL)serviceURLForLink:(CPURL)link
{
    var root = [[_client configuration] serviceRoot],
        s = [link absoluteString],
        r = [root absoluteString],
        scheme = s.indexOf("://"),
        rootScheme = r.indexOf("://");

    if (scheme === -1 || rootScheme === -1)
        return link;

    var path = s.indexOf("/", scheme + 3),
        rootPath = r.indexOf("/", rootScheme + 3);

    if (path === -1 || rootPath === -1)
        return link;

    var host = s.substring(scheme + 3, path).replace(/:\d+$/, "").toLowerCase(),
        rootHost = r.substring(rootScheme + 3, rootPath).replace(/:\d+$/, "").toLowerCase();

    if (host !== rootHost)
        return link;

    return [CPURL URLWithString:r.substring(0, rootPath) + s.substring(path)] || link;
}

- (ODataResourceIdentifier)identifierFromObjectID:(CPManagedObjectID)objectID error:(@ref)error
{
    var identifier = [ODataResourceIdentifier identifierFromReference:[self referenceObjectForObjectID:objectID]];

    if (identifier == nil)
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorDecoding, @"Bad reference object");

        return nil;
    }

    return identifier;
}

// LATER: keys the client gives (-clientKeysForObject:error:, with
// postOnObtainPermanentIDs off): a key set on a new object goes in its POST.

/* An entity's identifier from its keys by wire name, marking the ones
   whose literal is unquoted. */
- (ODataResourceIdentifier)identifierForEntity:(CPEntityDescription)entity keys:(CPDictionary)keys
{
    var identifier = [[ODataResourceIdentifier alloc] initWithEntitySet:[_mapper entitySetForEntity:entity] keys:keys],
        unquoted = [CPMutableSet set],
        keyAttributes = [_mapper keyAttributesForEntity:entity];

    for (var index = 0; index < [keyAttributes count]; index++)
    {
        switch ([[_mapper values] edmTypeOfAttribute:keyAttributes[index]])
        {
            case ODataEdmGuid:
            case ODataEdmDateTimeOffset:
            case ODataEdmDate:
            case ODataEdmTimeOfDay:
                [unquoted addObject:[_mapper propertyForAttribute:keyAttributes[index]]];
                break;

            default:
                break;
        }
    }

    [identifier setUnquotedKeys:unquoted];

    return identifier;
}

/* A key as it goes into an object ID's reference object, which is JSON:
   numbers and strings as they are, anything else in its OData form. */
- (id)referenceValue:(id)value
{
    if (value == nil || typeof value === "number" || typeof value === "string")
        return value;

    if ([value isKindOfClass:[CPUUID class]])
        return [value UUIDString];

    if ([value isKindOfClass:[CPDate class]])
        return ODataDateTimeOffsetString(value);

    if ([value isKindOfClass:[CPData class]])
        return ODataBase64URLString(value);

    return [value description];
}

/* By name first: -entity raises for a request made with a name that no
   context has used yet. */
- (CPEntityDescription)resolvedEntity:(CPFetchRequest)fetch
{
    if ([fetch entityName] != nil)
        return [[[[self persistentStoreCoordinator] managedObjectModel] entitiesByName] objectForKey:[fetch entityName]];

    return [fetch entity];
}

@end
