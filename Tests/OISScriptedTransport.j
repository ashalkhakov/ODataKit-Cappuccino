/*
 * OISScriptedTransport.j
 * ODataKit for Cappuccino
 *
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// PORT: no file of ODataKit's. A snapshot transport whose exchanges a test
// writes down itself, for what ODataKit tests against its own server
// (ODataServiceTests.m), which is not translated: a request is answered
// when it is, to the letter, the one the test expects (method, path, query,
// headers, body), and is "No snapshot for ..." otherwise.
//
// Two things a recorded exchange has not: a body that is not JSON
// (request.rawBody: a stream's bytes, sent with a media type of their own),
// and every request kept as it was sent (-requests).

@import <Foundation/Foundation.j>

@import "ODataSnapshotTransport.j"

@implementation OISScriptedTransport : ODataSnapshotTransport
{
    CPArray _requests;
}

- (id)initWithServiceRoot:(CPURL)serviceRoot
{
    if (self = [super init])
    {
        _serviceRoot = serviceRoot;
        _snapshots = [];
        _snapshotNames = [];
        _hits = [];
        _refusals = [];
        _batches = [];
        _queue = [];
        _requests = [];
        _refusesBatches = NO;
        _deliversAtOnce = NO;
    }

    return self;
}

// An exchange: request is {method, path, query, headers, body or rawBody},
// response {status, headers, body or bodyXML}, as in a snapshot's file.
// One added later is tried first.
- (void)on:(CPString)name request:(JSObject)request response:(JSObject)response
{
    _snapshots.unshift({ "_file": name, "request": request, "response": response });
    _snapshotNames.unshift(name);
}

- (void)on:(CPString)name request:(JSObject)request response:(JSObject)response state:(CPString)state
{
    [self on:name request:request response:response];
    _snapshots[0]["state"] = state;
}

- (CPArray)requests
{
    return _requests.slice();
}

- (int)hitsOf:(CPString)name
{
    var count = 0;

    for (var i = 0; i < _hits.length; i++)
        if (_hits[i] === name)
            count++;

    return count;
}

- (BOOL)matches:(id)snapshot request:(CPURLRequest)request
{
    var want = snapshot["request"];

    if (want && want["rawBody"] !== undefined && [request HTTPBody] !== want["rawBody"])
        return NO;

    return [super matches:snapshot request:request];
}

// A stream's bytes are no JSON, and are not sent as JSON.
- (CPString)refusalOfRequest:(CPURLRequest)request snapshot:(id)snapshot status:(@ref)status
{
    if (snapshot["request"]["rawBody"] === undefined)
        return [super refusalOfRequest:request snapshot:snapshot status:status];

    if (![request valueForHTTPHeaderField:@"OData-MaxVersion"])
    {
        @deref(status) = 400;

        return @"OData-MaxVersion is required (Part 1 section 13.3)";
    }

    return nil;
}

- (CPString)sendRequest:(CPURLRequest)request returningResponse:(@ref)response error:(@ref)error
{
    _requests.push(request);

    return [super sendRequest:request returningResponse:response error:error];
}

@end
