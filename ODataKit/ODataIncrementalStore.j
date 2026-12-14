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
@import "ODataQueryBuilder.j"
@import "ODataModelBuilder.j"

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

/* A plain JavaScript object answers no message. */
function OISIsPending(value)
{
    return value != nil && value.isa !== undefined && [value isKindOfClass:[OISPendingPath class]];
}

function OISRefused(value)
{
    return value === NO;
}

function OISIsObject(json)
{
    return json !== null && json !== undefined && typeof json === "object" && !Array.isArray(json);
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

    /* Port only. */
    CDValueMap          _related;     /* object ID -> {relationship: object ID or CPNull}, to-ones asked for */
    CPArray             _answers;     /* fetches prepared: {request, signature, offset, objectIDs | count | rows} */
    CDValueMap          _assigned;    /* temporary ID -> the permanent ID its POST gave */
    BOOL                _savePrepared;
    BOOL                _batchRefused;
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
    _metadataProblems = [];
    _related = [CDValueMap map];
    _answers = [];
    _assigned = [CDValueMap map];
    _savePrepared = NO;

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

    // LATER: persistent history (ODataHistoryLog).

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

        // LATER: what is not served (OData.served NO) is not kept (-keepWhatIsNotServedOf:).
        return [self executeSave:request error:error];
    }

    // LATER: batch updates and deletes, persistent history.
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

// LATER: -keepWhatIsNotServedOf:, -keepInCachedNodeOf: (OData.served NO).

- (id)newValueForRelationship:(CPRelationshipDescription)relationship forObjectWithID:(CPManagedObjectID)objectID withContext:(CPManagedObjectContext)context error:(@ref)error
{
    if (![_mapper servesProperty:relationship])
    {
        /* Not the service's: nothing, here (what a save gave it is not kept). */
        return [relationship isToMany] ? [] : [CPNull null];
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

// LATER: Core.Messages (-noteMessagesIn:URL:objectID:, -noteMessagesOf:operation:).
// LATER: capabilities (-capability:forEntity:, -notAllowed:entity:term:, -sendableFetch:...,
// -checkCapabilitiesOf:change:error:, -unwritablePropertiesOf:insert:): what the
// service's Capabilities say is not asked yet, so everything is allowed.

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
    var predicate = [fetch predicate];

    return [entity name] + "\n" + ((predicate != nil) ? [predicate predicateFormat] : "") + "\n" + ([fetch includesSubentities] ? "1" : "0");
}

/* Port only: ODataKit's -executeFetch:context:error: as far as it asks the
   service; what it read is kept as the fetch's answer. */
- (void)_prepareFetch:(CPFetchRequest)fetch context:(CPManagedObjectContext)context then:(Function)handler
{
    var entity = [self resolvedEntity:fetch],
        error = nil;

    if (entity == nil)
        return handler(OISError(ODataIncrementalStoreErrorMissingEntitySet, [fetch entityName] || @"Unknown"));

    // LATER: grouping and aggregating ($apply), $compute.

    /* Pending changes are laid over every saved row the fetch finds, and
       its window taken of that: with changes pending, the rows up to the
       window's end are read; without, the window alone. */
    var sent = [fetch copy],
        offset = [fetch fetchOffset] || 0,
        limit = [fetch fetchLimit] || 0,
        whole = offset > 0 && [fetch includesPendingChanges] && [fetch resultType] !== CPDictionaryResultType &&
                [fetch resultType] !== CPCountResultType && [context hasChanges];

    [sent setEntity:entity];

    if (whole)
    {
        [sent setFetchOffset:0];
        [sent setFetchLimit:limit ? offset + limit : 0];
    }

    /* The fetch, typed: what the service is asked. */
    var options = [_builder optionsForFetch:sent entity:entity error:@ref(error)];

    if (options == nil)
        return handler(error);

    var set = [_mapper collectionPathForEntity:entity],
        answer = { request: fetch, signature: [self _signatureOfFetch:fetch entity:entity], offset: whole ? 0 : offset };

    if ([fetch resultType] === CPCountResultType)
    {
        var url = [_builder URLForPath:set + @"/$count" options:options error:@ref(error)];

        if (url == nil)
            return handler(error);

        var request = [CPURLRequest requestWithURL:url];

        [request setHTTPMethod:@"GET"];
        [request setValue:@"text/plain" forHTTPHeaderField:@"Accept"];

        [self _send:request then:function(response, sendError)
        {
            if (response == nil)
                return handler(sendError);

            answer.count = parseInt([response data], 10) || 0;
            [self _keepAnswer:answer];
            handler(nil);
        }];

        return;
    }

    [self _rowsForPath:set options:options limit:[sent fetchLimit] pageSize:[fetch fetchBatchSize] then:function(rows, url, rowsError)
    {
        if (rows == nil)
            return handler(rowsError);

        if ([fetch resultType] === CPDictionaryResultType)
        {
            var dicts = [];

            for (var index = 0; index < rows.length; index++)
                dicts.push([self dictionaryFromPayload:rows[index] entity:entity properties:[fetch propertiesToFetch]]);

            answer.rows = dicts;
            [self _keepAnswer:answer];

            return handler(nil);
        }

        /* Every row is a whole entity, so it is cached whether or not the
           fetch returns faults: firing the fault then costs nothing. */
        var idError = nil,
            kept = [self objectIDsForRows:rows entity:entity URL:url error:@ref(idError)];

        if (kept == nil)
            return handler(idError);

        var objectIDs = [];

        for (var index = 0; index < kept.length; index++)
        {
            /* A set of a base type holds its derived types too; a fetch that
               does not include sub-entities leaves them out. */
            if (![fetch includesSubentities] && [kept[index] entity] !== entity && ![[[kept[index] entity] name] isEqualToString:[entity name]])
                continue;

            objectIDs.push(kept[index]);
        }

        answer.objectIDs = objectIDs;
        [self _keepAnswer:answer];
        handler(nil);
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

// LATER: grouping and aggregating (-aggregates:, -computes:, -planAggregateFetch:...,
// -executeAggregateFetch:..., -URLForFetchRequest:error:).

/* Port only: -rowsAtURL:limit:pageSize:error:, every row of a collection,
   following next links: handler(rows, error). */
- (void)_rowsAtURL:(CPURL)url limit:(CPUInteger)limit pageSize:(CPUInteger)pageSize then:(Function)handler
{
    // LATER: change tracking (Prefer: odata.track-changes, delta links).
    var headers = pageSize ? { "Prefer": [CPString stringWithFormat:@"odata.maxpagesize=%d", pageSize] } : nil,
        rows = [],
        seen = {};

    var page = function(pageURL)
    {
        var absolute = [pageURL absoluteString] || @"";

        if (seen[absolute])
            return handler(nil, OISError(ODataIncrementalStoreErrorDecoding, [CPString stringWithFormat:@"Next link loops back to %@", absolute]));

        seen[absolute] = true;

        [self _JSONAtURL:pageURL headers:headers then:function(json, error)
        {
            if (json == nil)
                return handler(nil, error);

            if (json === [CPNull null])
                return handler(rows, nil);

            if (!OISIsObject(json))
                return handler(nil, OISError(ODataIncrementalStoreErrorDecoding, [CPString stringWithFormat:@"Expected a JSON object from %@", absolute]));

            var value = json["value"],
                items = Array.isArray(value) ? value : [json];

            for (var index = 0; index < items.length; index++)
                if (OISIsObject(items[index]))
                    rows.push(items[index]);

            if (limit && rows.length >= limit)
                return handler(rows.slice(0, limit), nil);

            var next = json["@odata.nextLink"];

            if (typeof next !== "string")
                return handler(rows, nil);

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
    var inserted = [[save insertedObjects] allObjects] || [],
        updated = [[save updatedObjects] allObjects] || [],
        deleted = [[save deletedObjects] allObjects] || [],
        operations = [],   /* {send: function(next), objectID} */
        referenced = [],   /* objects whose $ref requests may change their ETag */
        error = nil,
        index;

    // LATER: capabilities and vocabulary violations (Validation.*) are not
    // checked before sending yet.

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

    _savePrepared = NO;
    _assigned = [CDValueMap map];

    // LATER: persistent history (-recordSave:).
    return [];
}

// LATER: persistent history, batch updates and deletes, change tracking
// (-fetchRemoteChanges:), temporal actions.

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
                request = make(@ref(error));

            if (request == nil)
                return next(error);

            [self _send:request then:function(response, sendError)
            {
                if (response == nil)
                    return next(sendError);

                if (done != nil)
                    done(response, next);
                else
                    next(nil);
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

                if (operation.done != nil)
                    operation.done(response, next);
                else
                    next(nil);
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
        var prop = wanted[index];

        // LATER: $compute's expression descriptions, and dynamic properties by key path.
        if ([prop isKindOfClass:[CPExpressionDescription class]])
            continue;

        var name = [prop isKindOfClass:[CPPropertyDescription class]] ? [prop name] : prop;

        if (name.indexOf(".") !== -1)
        {
            /* Through to-one relationships: in the expanded rows. */
            var value = [self valueAtKeyPath:name inPayload:payload entity:entity];

            if (value != nil)
                [out setObject:value forKey:name];

            continue;
        }

        var attr = [[entity attributesByName] objectForKey:name];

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

// LATER: dynamic properties of open types (-declaredNamesOfEntity:,
// -dynamicPropertiesInPayload:entity:).

- (CPIncrementalStoreNode)cacheNodeForObjectID:(CPManagedObjectID)objectID entity:(CPEntityDescription)entity payload:(JSObject)payload error:(@ref)error
{
    var values = @{},
        attributes = [[entity attributesByName] allValues],
        index;

    for (index = 0; index < attributes.length; index++)
    {
        var attr = attributes[index];

        if ([_mapper attributeHoldsDynamicProperties:attr])
            continue;   // LATER: dynamic properties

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

    // LATER: what the service does not serve, as it was saved here (_kept).
    [self rememberETag:payload["@odata.etag"] forObjectID:objectID];
    // LATER: streams (-rememberStreamsIn:objectID:).

    var node = [[CPIncrementalStoreNode alloc] initWithObjectID:objectID withValues:values version:[self versionForObjectID:objectID]];

    [_nodeCache setObject:node forKey:objectID];

    return node;
}

/* Whether an inline entity carries more than its key. A key-only one
   ($select=Key) names the entity; caching it would replace a good row
   with an empty one. */
- (BOOL)payloadIsWhole:(JSObject)payload entity:(CPEntityDescription)entity
{
    var keyAttributes = [_mapper keyAttributesForEntity:entity],
        keys = {},
        attributes = [[entity attributesByName] allValues],
        index;

    for (index = 0; index < [keyAttributes count]; index++)
        keys[[keyAttributes[index] name]] = true;

    for (index = 0; index < attributes.length; index++)
        if (!keys[[attributes[index] name]] && payload[[_mapper propertyForAttribute:attributes[index]]] !== undefined)
            return YES;

    return NO;
}

// LATER: streams and media entities.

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

- (void)forgetObjectID:(CPManagedObjectID)objectID
{
    [_nodeCache removeObjectForKey:objectID];
    [_members removeObjectForKey:objectID];
    [_related removeObjectForKey:objectID];
    [_etags removeObjectForKey:objectID];
    [_versions removeObjectForKey:objectID];
    [_deferred removeObjectForKey:objectID];
    [_editLinks removeObjectForKey:objectID];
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
