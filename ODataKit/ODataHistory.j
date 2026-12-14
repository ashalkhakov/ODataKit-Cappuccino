/*
 * ODataHistory.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataIncrementalStore/ODataHistory.m
 * (and its header, ODataHistory.h).
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Persistent history for a store over a service.
//
// With CPPersistentHistoryTrackingKey, the store keeps Core Data's
// persistent history: each save it makes is a transaction, and so is each
// read of what changed at the service (-[ODataIncrementalStore
// fetchRemoteChangesWithCompletionHandler:]). An app catches up as with
// any store that tracks history: it fetches the transactions after the
// last token it kept (CPPersistentHistoryChangeRequest) and merges each
// one's objectIDNotification into its contexts.
//
// The history lives as long as the store: it is kept in memory, not with
// the service. A token from an earlier store stands before everything this
// one has recorded.
//
// Core Data's history classes are abstract on Apple ("create a concrete
// instance") and concrete in FreeCoreData; either way a subclass that
// answers every getter itself is one a store can hand out.
//
// PORT: the instance variables are named apart from the superclasses'
// (which Objective-J would refuse a second declaration of), and each class
// answers -copy itself, FreeCoreData's copying the superclass's variables.
// No locks: nothing runs beside anything here. No NSSecureCoding; the
// token is coded as CPCoding has it.

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>

@import "ODataError.j"

// The author of the transactions that record the service's changes.
ODataRemoteChangesAuthor = @"ODataIncrementalStore.remote";

// MARK: - Token

@implementation ODataHistoryToken : CPPersistentHistoryToken
{
    CPString _storeID           @accessors(readonly, getter=storeID);
    CPString _logID             @accessors(readonly, getter=logID);  // the history it belongs to
    int      _transactionNumber @accessors(readonly, getter=transactionNumber);
}

- (id)initWithStoreID:(CPString)storeID logID:(CPString)logID number:(int)number
{
    if (self = [super init])
    {
        _storeID = [storeID copy];
        _logID = [logID copy];
        _transactionNumber = number;
    }

    return self;
}

- (id)initWithCoder:(CPCoder)coder
{
    return [self initWithStoreID:[coder decodeObjectForKey:@"storeID"] || @""
                           logID:[coder decodeObjectForKey:@"logID"] || @""
                          number:[coder decodeObjectForKey:@"transactionNumber"] || 0];
}

- (void)encodeWithCoder:(CPCoder)coder
{
    [coder encodeObject:[self storeID] forKey:@"storeID"];
    [coder encodeObject:[self logID] forKey:@"logID"];
    [coder encodeObject:[self transactionNumber] forKey:@"transactionNumber"];
}

- (id)copy
{
    return self;
}

// Apple's history requests ask their token for this: where it stands in
// each store's history.
- (CPDictionary)storeTokens
{
    var tokens = @{};

    [tokens setObject:[self transactionNumber] forKey:[self storeID] || @""];

    return tokens;
}

// PORT: FreeCoreData for Cappuccino's own spellings of the same, which
// its coordinator and its tokens read.
- (CPDictionary)_positions
{
    return [self storeTokens];
}

- (int)_transactionNumberForStoreIdentifier:(CPString)identifier
{
    return (identifier === ([self storeID] || @"")) ? [self transactionNumber] : 0;
}

- (BOOL)isEqual:(id)other
{
    if (other == nil || other.isa === undefined || ![other isKindOfClass:[ODataHistoryToken class]])
        return NO;

    return [other transactionNumber] === [self transactionNumber] && [[other logID] isEqualToString:[self logID]];
}

- (CPString)description
{
    return [CPString stringWithFormat:@"<ODataHistoryToken %@ #%d>", [self storeID], [self transactionNumber]];
}

@end

// MARK: - Change

@implementation ODataHistoryChange : CPPersistentHistoryChange
{
    int                            _itsID;
    CPManagedObjectID              _objectID;
    int                            _type;
    CPSet                          _properties;
    CPPersistentHistoryTransaction _itsTransaction;
}

- (id)initWithID:(int)changeID type:(int)type objectID:(CPManagedObjectID)objectID updatedProperties:(CPSet)updatedProperties
{
    if (self = [super init])
    {
        _itsID = changeID;
        _type = type;
        _objectID = objectID;
        _properties = [updatedProperties copy];
    }

    return self;
}

- (void)setTransaction:(CPPersistentHistoryTransaction)transaction
{
    _itsTransaction = transaction;
}

- (int)changeID
{
    return _itsID;
}

- (CPManagedObjectID)changedObjectID
{
    return _objectID;
}

- (int)changeType
{
    return _type;
}

- (CPDictionary)tombstone
{
    return nil;
}

- (CPPersistentHistoryTransaction)transaction
{
    return _itsTransaction;
}

- (CPSet)updatedProperties
{
    return _properties;
}

- (id)copy
{
    return self;
}

- (CPString)description
{
    var type = (_type === CPPersistentHistoryChangeTypeInsert) ? @"insert" : ((_type === CPPersistentHistoryChangeTypeUpdate) ? @"update" : @"delete");

    return [CPString stringWithFormat:@"<ODataHistoryChange #%d %@ %@>", _itsID, type, _objectID];
}

@end

// MARK: - Transaction

@implementation ODataHistoryTransaction : CPPersistentHistoryTransaction
{
    int               _number;
    CPDate            _stamp;
    CPArray           _itsChanges;
    CPString          _itsStoreID;
    CPString          _itsAuthor;
    CPString          _itsContextName;
    ODataHistoryToken _token;
    BOOL              _withoutChanges;
}

- (id)initWithNumber:(int)number changes:(CPArray)changes storeID:(CPString)storeID author:(CPString)author contextName:(CPString)contextName token:(ODataHistoryToken)token
{
    if (self = [super init])
    {
        _number = number;
        _stamp = [CPDate date];
        _itsChanges = [changes copy];
        _itsStoreID = [storeID copy];
        _itsAuthor = [author copy];
        _itsContextName = [contextName copy];
        _token = token;
        _withoutChanges = NO;

        for (var index = 0; index < _itsChanges.length; index++)
            [_itsChanges[index] setTransaction:self];
    }

    return self;
}

// The same transaction, answered without its changes (TransactionsOnly).
- (id)withoutChanges
{
    var t = [[ODataHistoryTransaction alloc] initWithNumber:_number changes:[] storeID:_itsStoreID author:_itsAuthor contextName:_itsContextName token:_token];

    t._stamp = _stamp;
    t._withoutChanges = YES;
    t._itsChanges = _itsChanges;

    return t;
}

- (CPDate)timestamp
{
    return _stamp;
}

- (CPArray)changes
{
    return _withoutChanges ? nil : _itsChanges;
}

- (int)transactionNumber
{
    return _number;
}

- (CPString)storeID
{
    return _itsStoreID;
}

// PORT: a page has no bundle identifier and no process.
- (CPString)bundleID
{
    return [[CPBundle mainBundle] bundleIdentifier] || @"";
}

- (CPString)processID
{
    return @"";
}

- (CPString)contextName
{
    return _itsContextName;
}

- (CPString)author
{
    return _itsAuthor;
}

- (CPPersistentHistoryToken)token
{
    return _token;
}

- (CPNotification)objectIDNotification
{
    var inserted = [CPMutableSet set],
        updated = [CPMutableSet set],
        deleted = [CPMutableSet set];

    for (var index = 0; index < _itsChanges.length; index++)
    {
        var change = _itsChanges[index];

        switch ([change changeType])
        {
            case CPPersistentHistoryChangeTypeInsert:
                [inserted addObject:[change changedObjectID]];
                break;

            case CPPersistentHistoryChangeTypeUpdate:
                [updated addObject:[change changedObjectID]];
                break;

            case CPPersistentHistoryChangeTypeDelete:
                [deleted addObject:[change changedObjectID]];
                break;
        }
    }

    var info = @{};

    if ([inserted count])
        [info setObject:inserted forKey:CPInsertedObjectIDsKey];

    if ([updated count])
        [info setObject:updated forKey:CPUpdatedObjectIDsKey];

    if ([deleted count])
        [info setObject:deleted forKey:CPDeletedObjectIDsKey];

    return [CPNotification notificationWithName:CPManagedObjectContextDidSaveObjectIDsNotification object:nil userInfo:info];
}

- (id)copy
{
    return self;
}

- (CPString)description
{
    return [CPString stringWithFormat:@"<ODataHistoryTransaction #%d %@ %d changes>", _number, _itsAuthor || @"", _itsChanges.length];
}

@end

// MARK: - Result

// CPPersistentHistoryResult, answered by us.
@implementation ODataHistoryResult : CPPersistentHistoryResult
{
    id  _storeResult;
    int _storeResultType;
}

- (id)initWithResult:(id)result type:(int)type
{
    if (self = [super init])
    {
        _storeResult = result;
        _storeResultType = type;
    }

    return self;
}

- (id)result
{
    return _storeResult;
}

- (int)resultType
{
    return _storeResultType;
}

@end

// MARK: - The log

// A store's history: what it records, and the answers to history requests.
@implementation ODataHistoryLog : CPObject
{
    CPString _storeID @accessors(readonly, getter=storeID);
    CPString _logID;
    CPArray  _transactions;
    int      _nextChange;
}

- (id)initWithStoreID:(CPString)storeID
{
    if (self = [super init])
    {
        _storeID = [storeID copy];
        _logID = [CPString UUID];
        _transactions = [];
        _nextChange = 1;
    }

    return self;
}

- (int)lastTransactionNumber
{
    return _transactions.length ? [_transactions[_transactions.length - 1] transactionNumber] : 0;
}

- (ODataHistoryToken)currentToken
{
    return [[ODataHistoryToken alloc] initWithStoreID:[self storeID] logID:_logID number:[self lastTransactionNumber]];
}

// Records a transaction of these changes; nothing when all are empty.
// updated maps each updated object's ID to the names of its changed
// properties (none: unknown).
// PORT: updated is a CDValueMap, a CPDictionary's keys being strings, and
// the names an array.
- (CPPersistentHistoryTransaction)recordInserted:(CPArray)inserted updated:(CDValueMap)updated deleted:(CPArray)deleted author:(CPString)author contextName:(CPString)contextName
{
    var changed = [updated allKeys] || [];

    if (![inserted count] && !changed.length && ![deleted count])
        return nil;

    var number = [self lastTransactionNumber] + 1,
        changes = [],
        index;

    for (index = 0; index < [inserted count]; index++)
        changes.push([[ODataHistoryChange alloc] initWithID:_nextChange++ type:CPPersistentHistoryChangeTypeInsert objectID:inserted[index] updatedProperties:nil]);

    for (index = 0; index < changed.length; index++)
    {
        var oid = changed[index],
            properties = nil,
            names = [updated objectForKey:oid];

        if ([names count])
        {
            properties = [CPMutableSet set];

            for (var each = 0; each < names.length; each++)
            {
                var property = [[[oid entity] propertiesByName] objectForKey:names[each]];

                if (property != nil)
                    [properties addObject:property];
            }
        }

        changes.push([[ODataHistoryChange alloc] initWithID:_nextChange++ type:CPPersistentHistoryChangeTypeUpdate objectID:oid updatedProperties:properties]);
    }

    for (index = 0; index < [deleted count]; index++)
        changes.push([[ODataHistoryChange alloc] initWithID:_nextChange++ type:CPPersistentHistoryChangeTypeDelete objectID:deleted[index] updatedProperties:nil]);

    var token = [[ODataHistoryToken alloc] initWithStoreID:[self storeID] logID:_logID number:number],
        transaction = [[ODataHistoryTransaction alloc] initWithNumber:number changes:changes storeID:[self storeID] author:author contextName:contextName token:token];

    _transactions.push(transaction);

    return transaction;
}

// PORT: no OISRequestValue(): FreeCoreData for Cappuccino's request says
// its anchors itself (-anchorDate, -anchorTransactionNumber,
// -isPurgeRequest), where ODataKit reads each platform's private ones.

// The transaction number a request's anchor stands at: transactions after
// it are fetched, those before it deleted.
- (BOOL)anchorOf:(CPPersistentHistoryChangeRequest)request number:(@ref)number date:(@ref)date
{
    @deref(number) = -1;
    @deref(date) = nil;

    var token = [request token];

    if (token != nil && [token isKindOfClass:[ODataHistoryToken class]])
    {
        @deref(number) = [[token logID] isEqualToString:_logID] ? [token transactionNumber] : 0;

        return YES;
    }

    if (token != nil && [token respondsToSelector:@selector(_transactionNumberForStoreIdentifier:)])
    {
        // FreeCoreData's own token, from -currentPersistentHistoryTokenFromStores:.
        @deref(number) = [token _transactionNumberForStoreIdentifier:[self storeID]] || 0;

        return YES;
    }

    var when = [request anchorDate];

    if (when != nil && [when isKindOfClass:[CPDate class]])
    {
        @deref(date) = when;

        return YES;
    }

    var transaction = [request anchorTransactionNumber];

    if (typeof transaction === "number" && transaction >= 0)
    {
        @deref(number) = transaction;

        return YES;
    }

    @deref(number) = 0;  // no anchor: everything

    return YES;
}

// The answer to a CPPersistentHistoryChangeRequest: a
// CPPersistentHistoryResult, as a store returns one.
- (CPPersistentStoreResult)resultForRequest:(CPPersistentHistoryChangeRequest)request error:(@ref)error
{
    var number = -1,
        date = nil;

    [self anchorOf:request number:@ref(number) date:@ref(date)];

    var purge = !![request isPurgeRequest],
        selected = [],
        kept = [],
        index;

    for (index = 0; index < _transactions.length; index++)
    {
        var t = _transactions[index],
            after = date ? [[t timestamp] compare:date] === CPOrderedDescending : [t transactionNumber] > number,
            before = date ? [[t timestamp] compare:date] === CPOrderedAscending : [t transactionNumber] < number;

        if (purge)
        {
            if (before)
                selected.push(t);
            else
                kept.push(t);
        }
        else if (after)
            selected.push(t);
    }

    if (purge)
        _transactions = kept;

    var type = [request resultType],
        result;

    switch (type)
    {
        case CPPersistentHistoryResultTypeStatusOnly:
            result = YES;
            break;

        case CPPersistentHistoryResultTypeCount:
            result = selected.length;
            break;

        case CPPersistentHistoryResultTypeObjectIDs:
            result = [];

            for (index = 0; index < selected.length; index++)
            {
                var changes = [selected[index] changes];

                for (var each = 0; each < changes.length; each++)
                    result.push([changes[each] changedObjectID]);
            }

            break;

        case CPPersistentHistoryResultTypeChangesOnly:
            result = [];

            for (index = 0; index < selected.length; index++)
                result = result.concat([selected[index] changes]);

            break;

        case CPPersistentHistoryResultTypeTransactionsOnly:
            result = [];

            for (index = 0; index < selected.length; index++)
                result.push([selected[index] withoutChanges]);

            break;

        case CPPersistentHistoryResultTypeTransactionsAndChanges:
        default:
            result = selected;
            break;
    }

    return [[ODataHistoryResult alloc] initWithResult:result type:type];
}

@end
