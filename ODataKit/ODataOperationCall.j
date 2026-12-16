/*
 * ODataOperationCall.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataIncrementalStore/ODataOperationCall.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Actions and functions (Part 1 section 11.5) are the methods of a
// service's entities, over the network. One bound to an entity type is an
// instance method: it is called on an object. One bound to a collection
// of them is a class method: it is called on an entity. An unbound one is
// a function of the service, called by the name its entity container
// imports it under. A function has no side effects and is called with
// GET; an action may change things and is called with POST.
//
//   var call = [ODataOperationCall callOfOperation:@"CreateInvoice" inContext:context];
//   [call setParameters:@{ @"customer": customer, @"lines": lines }];
//   [call invokeWithTarget:self action:@selector(invoiceDidCome:)];   // [call result], or [call error]
//
//   [russell invokeODataOperation:@"GetFavoriteAirline" parameters:nil completionHandler:function(airline, error) { ... }];
//
// The operation is found in the store's $metadata, by its simple or
// qualified name, among those bound to the object's entity type or a base
// of it; overloads are told apart by the parameters given. Parameters are
// written as their declared types say, as the store writes attributes: a
// date as a date, an enumeration by its member names, a complex value
// from a CPDictionary, a collection from a CPArray, an object as a
// reference to it. Their names are matched regardless of case.
//
// The result is what the operation returns: a managed object for an
// entity, in the call's context, already saved and its row kept, so
// firing it costs nothing; a CPArray of them for a collection of
// entities, every page of it; otherwise the value as the store reads
// attributes (a CPDictionary for a complex value, a CPArray for a
// collection). CPNull when the operation returns nothing or null.
//
// An action may change the object it is bound to; its kept row is
// discarded, so refreshing the object (refreshObject:mergeChanges:) reads
// it again.
//
// PORT: nothing waits. ODataKit's -invoke: does, and is not here; its
// -invokeODataOperation:parameters:error: takes a function instead, which
// is called with the result and the error.

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>

@import "ODataError.j"
@import "ODataIncrementalStore.j"
@import "ODataSchema.j"
@import "ODataValue.j"

// A parameter or an alias value in a URL: percent-encoded, but for what
// RFC 3986 lets stand and OData literals use.
var OISEncode = function(/* CPString */ value, /* CPString */ allowed)
{
    return encodeURIComponent(value).replace(/[!*'()]|%[0-9A-F]{2}/g, function(c)
    {
        // PORT: encodeURIComponent() leaves ! * ' ( ) as they are.
        var character = c.length === 1 ? c : String.fromCharCode(parseInt(c.substring(1), 16));

        if (character < @"\x80" && allowed.indexOf(character) >= 0)
            return character;

        return c.length === 1 ? @"%" + c.charCodeAt(0).toString(16).toUpperCase() : c;
    });
};

var OISIsCollectionType = function(/* CPString */ type)
{
    return [type hasPrefix:@"Collection("] && [type hasSuffix:@")"];
};

var OISCallElementType = function(/* CPString */ type)
{
    return OISIsCollectionType(type) ? type.substring(11, type.length - 1) : type;
};

@implementation ODataOperationCall : CPObject
{
    CPString               _name @accessors(readonly, getter=name);
    CPManagedObject        _object @accessors(readonly, getter=object);
    CPString               _entityName @accessors(readonly, getter=entityName);
    CPManagedObjectContext _context @accessors(readonly, getter=context);
    CPDictionary           _parameters @accessors(property=parameters);

    // Once invoked: the operation called, and how it went.
    ODataSchemaOperation   _operation @accessors(readonly, getter=operation);
    id                     _result @accessors(readonly, getter=result);
    CPError                _error @accessors(readonly, getter=error);

    ODataIncrementalStore  _store;
    CPManagedObjectID      _objectID;
    CPURLRequest           _request;
    CPEntityDescription    _resultEntity;       // for entities returned
    BOOL                   _returnsCollection;
    CPArray                _resultIDs;          // the entities returned, before they are objects
}

- (id)initWithName:(CPString)name object:(CPManagedObject)object entityName:(CPString)entityName context:(CPManagedObjectContext)context
{
    if (self = [super init])
    {
        _name = [name copy];
        _object = object;
        _entityName = [entityName copy];
        _context = context;
    }

    return self;
}

// Bound to the object's entity type: an instance method. The object must
// be saved.
+ (id)callOfOperation:(CPString)name onObject:(CPManagedObject)object
{
    return [[self alloc] initWithName:name object:object entityName:nil context:[object managedObjectContext]];
}

// Bound to a collection of the entity's type: a class method.
+ (id)callOfOperation:(CPString)name onEntity:(CPString)entityName inContext:(CPManagedObjectContext)context
{
    return [[self alloc] initWithName:name object:nil entityName:entityName context:context];
}

// Unbound, by the name of its import (or its qualified name).
+ (id)callOfOperation:(CPString)name inContext:(CPManagedObjectContext)context
{
    return [[self alloc] initWithName:name object:nil entityName:nil context:context];
}

// MARK: - Invoking

// LATER: not translated, it waits: -invoke:

// Calls it without waiting; the action is sent to the target with the
// call as its argument once the result or the error is in, and never
// before this returns.
- (void)invokeWithTarget:(id)target action:(SEL)action
{
    var returned = NO;

    var deliver = function()
    {
        if (!returned)
        {
            returned = YES;
            setTimeout(deliver, 0);

            return;
        }

        if (!_error)
            [self finish];

        if (target != nil && action != nil)
            [target performSelector:action withObject:self];
    };

    if ([self prepare])
        [self performThen:deliver];
    else
        deliver();

    returned = YES;
}

// PORT: -perform on a thread of its own in ODataKit.
- (void)performThen:(Function)then
{
    [self performWithCompletionHandler:then];
}

- (void)fail:(CPError)error
{
    _error = error;
}

- (void)failWith:(int)code message:(CPString)message
{
    _error = OISError(code, message);
}

// MARK: - Before: the operation and its request

- (ODataIncrementalStore)storeInCoordinator:(CPPersistentStoreCoordinator)coordinator
{
    var stores = [coordinator persistentStores] || [];

    for (var i = 0; i < stores.length; i++)
        if ([stores[i] isKindOfClass:[ODataIncrementalStore class]])
            return stores[i];

    return nil;
}

- (BOOL)prepare
{
    var context = _context,
        model = [[context persistentStoreCoordinator] managedObjectModel],
        boundEntity = nil;

    if (_object)
    {
        _objectID = [_object objectID];

        if ([_objectID isTemporaryID])
        {
            [self failWith:ODataIncrementalStoreErrorUnsupportedRequest
                   message:[CPString stringWithFormat:@"%@ is called on a saved object; this %@ is not saved", _name, [[_object entity] name]]];

            return NO;
        }

        var store = [_objectID persistentStore];

        _store = [store isKindOfClass:[ODataIncrementalStore class]] ? store : nil;
        boundEntity = [_object entity];
    }
    else
    {
        _store = [self storeInCoordinator:[context persistentStoreCoordinator]];

        if (_entityName)
        {
            boundEntity = [[model entitiesByName] objectForKey:_entityName];

            if (!boundEntity)
            {
                [self failWith:ODataIncrementalStoreErrorMissingEntitySet message:[CPString stringWithFormat:@"No entity %@ in the model", _entityName]];

                return NO;
            }
        }
    }

    if (!_store)
    {
        [self failWith:ODataIncrementalStoreErrorUnsupportedRequest message:@"No OData store to call the operation on"];

        return NO;
    }

    var schema = [_store schema],
        mapper = [_store mapper];

    if (!schema)
    {
        [self failWith:ODataIncrementalStoreErrorUnsupportedRequest message:@"Operations are found in $metadata, which the store could not read"];

        return NO;
    }

    var boundType = boundEntity ? [mapper entityTypeForEntity:boundEntity] : nil;

    if (boundEntity && !boundType)
    {
        [self failWith:ODataIncrementalStoreErrorUnsupportedRequest message:[CPString stringWithFormat:@"No entity type for %@ in $metadata", [boundEntity name]]];

        return NO;
    }

    var names = _parameters ? [CPSet setWithArray:[_parameters allKeys]] : nil,
        operation = [schema operationNamed:_name boundToEntityType:boundType collection:!!(boundEntity && !_object) parameterNames:names];

    if (!operation)
    {
        var where = _object ? [CPString stringWithFormat:@"bound to %@", [boundType qualifiedName]]
                  : boundEntity ? [CPString stringWithFormat:@"bound to a collection of %@", [boundType qualifiedName]]
                                : @"imported by the service";

        [self failWith:ODataIncrementalStoreErrorUnsupportedRequest message:[CPString stringWithFormat:@"No operation %@ %@", _name, where]];

        return NO;
    }

    _operation = operation;

    // The return type: an entity (or a collection of them) needs an entity
    // in the model to become objects of.
    if ([operation returnType])
    {
        var element = OISCallElementType([operation returnType]);

        _returnsCollection = OISIsCollectionType([operation returnType]);

        if ([schema entityTypeNamed:element])
        {
            var entities = [model entities];

            for (var i = 0; i < entities.length; i++)
            {
                if (![[mapper qualifiedTypeForEntity:entities[i]] isEqualToString:element])
                    continue;

                _resultEntity = entities[i];
                break;
            }

            if (!_resultEntity)
            {
                [self failWith:ODataIncrementalStoreErrorUnsupportedRequest
                       message:[CPString stringWithFormat:@"%@ returns %@, which no entity in the model stands for", [operation name], element]];

                return NO;
            }
        }
    }

    // Where it is called: after the object or the collection it is bound
    // to, or at the service root by its import's name.
    var root = [[[_store client] configuration] serviceRoot],
        error = nil,
        base;

    if (_object)
    {
        var url = [_store editURLForObjectID:_objectID error:@ref(error)];

        if (!url)
        {
            [self fail:error];

            return NO;
        }

        base = [CPString stringWithFormat:@"%@/%@", [url absoluteString], [operation qualifiedName]];
    }
    else if (boundEntity)
    {
        base = [CPString stringWithFormat:@"%@%@/%@", [root absoluteString], [mapper collectionPathForEntity:boundEntity], [operation qualifiedName]];
    }
    else
    {
        var imported = nil,
            imports = [[schema operationImports] allValues];

        for (var i = 0; i < imports.length; i++)
            if ([[imports[i] operation] isEqualToString:[operation qualifiedName]] && ([[imports[i] name] isEqualToString:_name] || !imported))
                imported = [imports[i] name];

        if (!imported)
        {
            [self failWith:ODataIncrementalStoreErrorUnsupportedRequest
                   message:[CPString stringWithFormat:@"%@ is not imported by the service's container", [operation qualifiedName]]];

            return NO;
        }

        base = [root absoluteString] + OISEncode(imported, @"");
    }

    var given = [self parametersByDeclaredName];

    if (!given)
        return NO;

    var request = nil,
        callerParameters = [operation callerParameters];

    if ([operation isAction])
    {
        // The parameters in the order they are declared: JSON objects have
        // none, but TripPin answers 500 to ShareTrip's in another.
        var members = [];

        for (var i = 0; i < callerParameters.length; i++)
        {
            var parameter = callerParameters[i],
                value = [given objectForKey:[parameter name]];

            if (value == nil)
                continue;

            var json = [self JSONForValue:value parameter:parameter],
                text = json != nil ? OISJSONText(json) : nil;

            if (text == nil)
            {
                // (NSJSONSerialization's own error in ODataKit.)
                if (!_error)
                    [self failWith:ODataIncrementalStoreErrorUnsupportedRequest
                           message:[CPString stringWithFormat:@"%@: %@ cannot be written as %@", [operation name], [parameter name], [parameter type]]];

                return NO;
            }

            members.push(OISJSONText([parameter name]) + @":" + text);
        }

        // An empty placeholder, so the request gets its JSON Content-Type.
        request = [[_store client] requestWithMethod:@"POST" URL:[CPURL URLWithString:base] body:members.length ? {} : nil etag:nil error:@ref(error)];

        if (members.length)
            [request setHTTPBody:@"{" + members.join(@",") + @"}"];
    }
    else
    {
        // name(p=literal,...), complex values, collections and objects by
        // alias: name(p=@p)?@p=<JSON> (Part 2 section 5.1.1.13.1).
        var callArguments = [],
            aliases = [];

        for (var i = 0; i < callerParameters.length; i++)
        {
            var parameter = callerParameters[i],
                value = [given objectForKey:[parameter name]];

            if (value == nil)
                continue;

            var edm = [[mapper values] edmTypeNamed:[parameter type]],
                isInline = edm != ODataEdmComplex && edm != ODataEdmCollection && edm != ODataEdmUnknown &&
                           ![value isKindOfClass:[CPManagedObject class]] && ![value isKindOfClass:[CPManagedObjectID class]];

            if (isInline || value === [CPNull null])
            {
                var literal = [[mapper values] literalForValue:value typeName:[parameter type]];

                callArguments.push([parameter name] + @"=" + OISEncode(literal, @"'(),:@!$*;+="));
                continue;
            }

            var json = [self JSONForValue:value parameter:parameter],
                text = json != nil ? OISJSONText(json) : nil;

            if (text == nil)
            {
                if (!_error)
                    [self failWith:ODataIncrementalStoreErrorUnsupportedRequest
                           message:[CPString stringWithFormat:@"%@: %@ cannot be written as %@", [operation name], [parameter name], [parameter type]]];

                return NO;
            }

            callArguments.push([parameter name] + @"=@" + [parameter name]);
            aliases.push(@"@" + [parameter name] + @"=" + OISEncode(text, @""));
        }

        var called = base + @"(" + callArguments.join(@",") + @")";

        if (aliases.length)
            called += @"?" + aliases.join(@"&");

        request = [[_store client] requestWithMethod:@"GET" URL:[CPURL URLWithString:called] body:nil etag:nil error:@ref(error)];
    }

    if (!request)
    {
        [self fail:error || OISError(ODataIncrementalStoreErrorUnsupportedRequest, [CPString stringWithFormat:@"Cannot call %@ at %@", [operation name], base])];

        return NO;
    }

    _request = request;

    return YES;
}

// The parameters given, under the names the operation declares them by.
- (CPDictionary)parametersByDeclaredName
{
    var out = [CPMutableDictionary dictionary],
        names = [_parameters allKeys] || [],
        callerParameters = [_operation callerParameters];

    for (var i = 0; i < names.length; i++)
    {
        var found = nil;

        for (var j = 0; j < callerParameters.length; j++)
            if ([[callerParameters[j] name] isEqualToString:names[i]])
                found = callerParameters[j];

        for (var j = 0; j < callerParameters.length; j++)
            if (!found && [[callerParameters[j] name] caseInsensitiveCompare:names[i]] == CPOrderedSame)
                found = callerParameters[j];

        if (!found)
        {
            [self failWith:ODataIncrementalStoreErrorUnsupportedRequest
                   message:[CPString stringWithFormat:@"%@ has no parameter %@", [_operation name], names[i]]];

            return nil;
        }

        [out setObject:[_parameters objectForKey:names[i]] forKey:[found name]];
    }

    return out;
}

// A parameter's JSON: an object as a reference to it, anything else as
// its declared type says.
- (id)JSONForValue:(id)value parameter:(ODataSchemaParameter)parameter
{
    if ([value isKindOfClass:[CPArray class]] && [[value firstObject] isKindOfClass:[CPManagedObject class]])
    {
        var references = [];

        for (var i = 0; i < value.length; i++)
        {
            var reference = [self referenceTo:value[i]];

            if (!reference)
                return nil;

            references.push(reference);
        }

        return references;
    }

    if ([value isKindOfClass:[CPManagedObject class]] || [value isKindOfClass:[CPManagedObjectID class]])
        return [self referenceTo:value];

    return [[[_store mapper] values] JSONForValue:value typeName:[parameter type]];
}

- (CPDictionary)referenceTo:(id)object
{
    var oid = [object isKindOfClass:[CPManagedObject class]] ? [object objectID] : object;

    if ([oid isTemporaryID] || ![[oid persistentStore] isKindOfClass:[ODataIncrementalStore class]])
    {
        [self failWith:ODataIncrementalStoreErrorUnsupportedRequest message:[CPString stringWithFormat:@"%@: an object passed must be saved in the service", _name]];

        return nil;
    }

    var error = nil,
        url = [[oid persistentStore] canonicalURLForObjectID:oid error:@ref(error)];

    if (!url)
    {
        [self fail:error];

        return nil;
    }

    return [CPDictionary dictionaryWithObject:[url absoluteString] forKey:@"@odata.id"];
}

// MARK: - Between: the request

// PORT: -perform, which waits in ODataKit: handler() when the result (or
// the IDs of the entities returned), or the error, is in.
- (void)performWithCompletionHandler:(Function)handler
{
    [[_store client] sendRequest:_request completionHandler:function(response, error)
    {
        if (!response)
        {
            [self fail:error];

            return handler();
        }

        // An action bound to the object may have changed it.
        if ([_operation isAction] && _objectID)
            [_store discardCachedRowsForObjectIDs:[_objectID]];

        var jsonError = nil,
            json = [response status] == 204 || ![[response data] length] ? [CPNull null] : [response JSONWithError:@ref(jsonError)];

        if (json == nil)
        {
            [self fail:jsonError || OISError(ODataIncrementalStoreErrorDecoding, [CPString stringWithFormat:@"%@ answered with no JSON object", [_operation name]])];

            return handler();
        }

        if (![_operation returnType] || json === [CPNull null])
        {
            _result = [CPNull null];

            return handler();
        }

        if (typeof json !== "object" || Array.isArray(json))
        {
            [self failWith:ODataIncrementalStoreErrorDecoding message:[CPString stringWithFormat:@"%@ answered with no JSON object", [_operation name]]];

            return handler();
        }

        if (_resultEntity)
            return [self _takeEntitiesOf:json then:handler];

        // A complex value is the object itself; anything else is its "value".
        var values = [[_store mapper] values],
            edm = [values edmTypeNamed:[_operation returnType]],
            value = edm == ODataEdmComplex ? json : json["value"];

        _result = value !== undefined && value !== null ? [values valueForJSON:OISJSONObjects(value) typeName:[_operation returnType]] : [CPNull null];

        if (_result == nil)
            [self failWith:ODataIncrementalStoreErrorDecoding
                   message:[CPString stringWithFormat:@"%@ returned what is not a %@", [_operation name], [_operation returnType]]];

        handler();
    }];
}

// Port only: the rest of ODataKit's -perform for entities, every page of
// them read.
- (void)_takeEntitiesOf:(JSObject)json then:(Function)handler
{
    var take = function(rows)
    {
        var ids = [];

        for (var i = 0; i < rows.length; i++)
        {
            var error = nil,
                oid = [_store objectIDFromPayload:rows[i] entity:_resultEntity error:@ref(error)];

            if (!oid)
            {
                [self fail:error];

                return handler();
            }

            [_store cacheNodeForObjectID:oid entity:[oid entity] payload:rows[i] error:nil];
            ids.push(oid);
        }

        _resultIDs = ids;
        handler();
    };

    if (!_returnsCollection)
        return take([json]);

    var rows = (Array.isArray(json["value"]) ? json["value"] : []).filter(function(row)
        {
            return row !== null && typeof row === "object" && !Array.isArray(row);
        }),
        next = json["@odata.nextLink"];

    if (typeof next !== "string")
        return take(rows);

    [_store _rowsAtURL:[[CPURL URLWithString:next relativeToURL:[_request URL]] absoluteURL] limit:0 pageSize:0 then:function(more, error)
    {
        if (!more)
        {
            [self fail:error || OISError(ODataIncrementalStoreErrorDecoding, @"Bad next link")];

            return handler();
        }

        take(rows.concat(more));
    }];
}

// MARK: - After: objects, in the context

- (void)finish
{
    if (!_resultIDs)
        return;

    var objects = [];

    for (var i = 0; i < _resultIDs.length; i++)
        objects.push([_context objectWithID:_resultIDs[i]]);

    _result = _returnsCollection ? objects : ([objects firstObject] || [CPNull null]);
    _resultIDs = nil;
}

@end

// Port only: whom -invokeODataOperation:parameters:completionHandler: is
// told by.
@implementation OISOperationAnswer : CPObject
{
    Function _handler;
}

- (id)initWithFunction:(Function)handler
{
    if (self = [super init])
        _handler = handler;

    return self;
}

- (void)callDidEnd:(ODataOperationCall)call
{
    _handler([call error] ? nil : [call result], [call error]);
}

@end

@implementation CPManagedObject (ODataOperations)

// [ODataOperationCall callOfOperation:name onObject:self], invoked:
// handler(result, error). (PORT: ODataKit's -invokeODataOperation:
// parameters:error: waits.)
- (void)invokeODataOperation:(CPString)name parameters:(CPDictionary)parameters completionHandler:(Function)handler
{
    var call = [ODataOperationCall callOfOperation:name onObject:self];

    [call setParameters:parameters];
    [call invokeWithTarget:[[OISOperationAnswer alloc] initWithFunction:handler] action:@selector(callDidEnd:)];
}

@end
