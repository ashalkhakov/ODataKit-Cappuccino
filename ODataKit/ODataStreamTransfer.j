/*
 * ODataStreamTransfer.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataIncrementalStore/ODataStreamTransfer.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Streams (Part 1 section 11.1.2) are blobs: a media entity's media
// resource (HasStream="true", at Entity(1)/$value) and stream properties
// (Edm.Stream, at Entity(1)/Photo). They stay out of Core Data: a row
// keeps only what the service says of each, its links, media ETag and
// content type, and a transfer downloads one or uploads one.
//
//   var photo = [[ODataStreamTransfer alloc] initWithObject:person stream:@"Photo"];
//   [photo downloadWithTarget:self action:@selector(photoDidArrive:)];   // [photo data], or [photo error]
//
//   var upload = [[ODataStreamTransfer alloc] initWithEntityName:@"Picture" context:context];
//   [upload uploadData:png contentType:@"image/png" target:self action:@selector(pictureDidUpload:)];
//   // a new media entity: [upload object]
//
// PORT: there are no files here. ODataKit downloads a stream into a file
// (fileURL) and uploads one from a file; here a download gives the
// stream's data and an upload takes it: bytes, as XMLHttpRequest has them
// (a Uint8Array from a download; a Uint8Array, an ArrayBuffer, a Blob or a
// File, or a string, for an upload). What was downloaded is kept by the
// store while the stream's media ETag is current: downloading again costs
// nothing, or, when the row gave no ETag, a request answered 304. An
// upload is a PUT with If-Match when the media ETag is known. A new media
// entity is POSTed with its stream; its other properties are then set on
// the object and saved as any change is.
//
// PORT: nothing waits (ODataKit's -download:, -uploadFile:contentType:
// error: and -remove: do): each call takes a target and an action, which
// arrives later with the transfer, its data or error set.

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>

@import "ODataError.j"
@import "ODataIncrementalStore.j"

var OISTransferDownload = 0,
    OISTransferUpload = 1,
    OISTransferRemove = 2;

@implementation ODataStreamTransfer : CPObject
{
    // A stream of a saved object: its media resource (name nil), or a
    // stream property by its name in $metadata.
    CPManagedObject        _object @accessors(readonly, getter=object);
    CPString               _name @accessors(readonly, getter=name);
    CPManagedObjectContext _context @accessors(readonly, getter=context);
    // What the object's row said of the stream, or the last transfer found.
    CPString               _mediaETag @accessors(readonly, getter=mediaETag);
    CPString               _contentType @accessors(readonly, getter=contentType);
    // What a download left of the stream (PORT: ODataKit's fileURL).
    id                     _data @accessors(readonly, getter=data);
    CPError                _error @accessors(readonly, getter=error);

    CPString               _entityName;
    ODataIncrementalStore  _store;
    CPManagedObjectID      _objectID;
    CPEntityDescription    _entity;
    CPString               _stream;
    // The work.
    int                    _kind;
    id                     _upload;
    CPString               _uploadType;
    CPManagedObjectID      _created;
}

- (id)initWithObject:(CPManagedObject)object stream:(CPString)name
{
    if (self = [super init])
    {
        _object = object;
        _name = [name copy];
        _context = [object managedObjectContext];
    }

    return self;
}

// A media entity of the entity, made by the first upload.
- (id)initWithEntityName:(CPString)entityName context:(CPManagedObjectContext)context
{
    if (self = [super init])
    {
        _entityName = [entityName copy];
        _context = context;
    }

    return self;
}

// MARK: - Waiting

// LATER: not translated, it waits: -download:
// LATER: not translated, it waits: -uploadFile:contentType:error:
// LATER: not translated, it waits: -remove:

// MARK: - Not waiting

// nil data with ODataIncrementalStoreErrorNoStream when there is nothing
// in it.
- (void)downloadWithTarget:(id)target action:(SEL)action
{
    _kind = OISTransferDownload;
    [self startWithTarget:target action:action];
}

// (ODataKit's -uploadFile:contentType:target:action:)
- (void)uploadData:(id)data contentType:(CPString)contentType target:(id)target action:(SEL)action
{
    _kind = OISTransferUpload;
    _upload = data;
    _uploadType = [contentType copy];
    [self startWithTarget:target action:action];
}

// A stream property emptied (DELETE); a media entity is deleted whole, as
// any object is.  (Port only: ODataKit's -remove: waits.)
- (void)removeWithTarget:(id)target action:(SEL)action
{
    _kind = OISTransferRemove;
    [self startWithTarget:target action:action];
}

// The requests, then the action. (ODataKit: the context at the start and
// the end, on its queue; the requests between on a thread of their own.)
- (void)startWithTarget:(id)target action:(SEL)action
{
    var returned = NO;

    var deliver = function()
    {
        // The action comes later, never before this returns: what the
        // store kept is answered at once, and what failed before a request.
        if (!returned)
        {
            returned = YES;
            setTimeout(deliver, 0);

            return;
        }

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

// MARK: - The steps

- (BOOL)fail:(int)code message:(CPString)message
{
    _error = OISError(code, message);

    return NO;
}

// The store, the object's ID, the stream's name.
- (BOOL)prepare
{
    _error = nil;

    if (_object != nil)
    {
        _objectID = [_object objectID];

        if ([_objectID isTemporaryID])
            return [self fail:ODataIncrementalStoreErrorUnsupportedRequest message:@"A stream is of a saved object"];

        _store = [[_objectID persistentStore] isKindOfClass:[ODataIncrementalStore class]] ? [_objectID persistentStore] : nil;
    }
    else
    {
        _entity = [[[[[self context] persistentStoreCoordinator] managedObjectModel] entitiesByName] objectForKey:_entityName || @""];

        if (_entity == nil)
            return [self fail:ODataIncrementalStoreErrorModelMismatch message:[CPString stringWithFormat:@"No entity %@", _entityName]];

        if (_kind !== OISTransferUpload)
            return [self fail:ODataIncrementalStoreErrorNoStream message:@"A media entity yet to be has no stream to read"];

        var stores = [[[self context] persistentStoreCoordinator] persistentStores];

        for (var index = 0; index < stores.length; index++)
            if ([stores[index] isKindOfClass:[ODataIncrementalStore class]])
                _store = stores[index];
    }

    if (_store == nil)
        return [self fail:ODataIncrementalStoreErrorUnsupportedRequest message:@"Streams are an ODataIncrementalStore's"];

    if (_objectID != nil)
    {
        var error = nil;

        _stream = [_store streamNamed:_name objectID:_objectID error:@ref(error)];

        if (_stream == nil)
        {
            _error = error;

            return NO;
        }

        if (_kind === OISTransferRemove && ![_stream length])
            return [self fail:ODataIncrementalStoreErrorUnsupportedRequest message:@"A media entity is deleted whole"];

        [self takeInfo];
    }

    return YES;
}

- (void)takeInfo
{
    var info = [_store streamInfo:_stream objectID:_objectID];

    _mediaETag = [[info objectForKey:@"mediaEtag"] copy];
    _contentType = [[info objectForKey:@"mediaContentType"] copy];
}

// The requests.  (Port only: ODataKit's -perform, and then.)
- (void)performThen:(Function)then
{
    switch (_kind)
    {
        case OISTransferDownload:
            [_store _dataForStream:_stream objectID:_objectID then:function(data, type, error)
            {
                _data = data;

                if (data == nil)
                    _error = error;

                then();
            }];
            break;

        case OISTransferUpload:
            if (_upload == nil)
            {
                _error = OISError(ODataIncrementalStoreErrorNoStream, @"Nothing to upload");
                then();
                break;
            }

            if (_objectID != nil)
                [_store _putStream:_stream objectID:_objectID data:_upload contentType:_uploadType then:function(error)
                {
                    _error = error;
                    then();
                }];
            else
                [_store _postMediaEntity:_entity data:_upload contentType:_uploadType then:function(created, error)
                {
                    _created = created;

                    if (created == nil)
                        _error = error;

                    then();
                }];
            break;

        case OISTransferRemove:
            [_store _putStream:_stream objectID:_objectID data:nil contentType:nil then:function(error)
            {
                _error = error;
                then();
            }];
            break;
    }
}

// A new media entity as an object in the context.
- (void)finish
{
    if (_error != nil)
        return;

    if (_created != nil)
    {
        _object = [[self context] objectWithID:_created];
        _objectID = _created;
        _created = nil;
        _stream = @"";
    }

    if (_store != nil && _objectID != nil)
        [self takeInfo];
}

@end
