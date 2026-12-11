/*
 * ODataSnapshotTransport.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Tests/ODataSnapshotTransport.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Snapshot HTTP transport - no network.
//
// Each JSON file is one OData v4 request/response pair. Matching is
// method + path relative to the service root + query dictionary.
// Bodies (POST/PATCH) are compared as JSON objects.
//
// The pairs are ODataKit's own, read where they are
// (../ODataKit/Tests/Snapshots, and its Zoo), under Node. A snapshot is a
// plain JavaScript object, as all JSON here (ODataTransport.j).
//
// PORT: one addition. ODataKit's transport answers from memory and
// finishes the exchange before -startExchange: returns. A browser's never
// does, and code that only works when it does would pass here and fail
// there; so this one keeps the answer back. -startExchange: finds it (the
// request is matched, and counted in hits or refusals, then) and queues
// the exchange; -deliver finishes every queued exchange, those started
// meanwhile too, and says how many. -setDeliversAtOnce:YES is ODataKit's
// behaviour: finished from inside -startExchange:.
// A $batch is answered when it is started, as any request, and kept back
// with the rest.

@import <Foundation/Foundation.j>

@import "../ODataKit/ODataClient.j"
@import "../ODataKit/ODataError.j"
@import "../ODataKit/ODataBatch.j"

// ODataKit's snapshots, from the repository's root, where the tests run.
ODataSnapshotDirectory = function()
{
    return process.cwd() + @"/../ODataKit/Tests/Snapshots";
};

var OISUnescape = function(/* CPString */ s)
{
    if (!s)
        return @"";

    s = s.split(@"+").join(@" ");

    try
    {
        return decodeURIComponent(s);
    }
    catch (malformed)
    {
        return s;
    }
};

// CAPPUCCINO: CPURL has no -query (-parameterString gives it, which is
// another part of a URL in Foundation), and its -path keeps the percent
// escapes NSURL's -path resolves. Both read from the absolute string.
var OISURLQuery = function(/* CPURL */ url)
{
    var whole = [url absoluteString] || @"",
        hash = whole.indexOf(@"#"),
        rest = hash === -1 ? whole : whole.substring(0, hash),
        mark = rest.indexOf(@"?");

    return mark === -1 ? nil : rest.substring(mark + 1);
};

var OISURLPath = function(/* CPURL */ url)
{
    var path = [[url absoluteURL] path] || @"";

    try
    {
        return decodeURIComponent(path);
    }
    catch (malformed)
    {
        return path;
    }
};

// A plain object: a name is there or it is not, whatever its value.
var OISQueryDictionary = function(/* CPURL */ url)
{
    var out = {},
        query = OISURLQuery(url);

    if (![query length])
        return out;

    var pairs = query.split(@"&");

    for (var i = 0; i < pairs.length; i++)
    {
        var pair = pairs[i],
            eq = pair.indexOf(@"=");

        if (eq === -1)
        {
            out[OISUnescape(pair)] = @"";
            continue;
        }

        var name = OISUnescape(pair.substring(0, eq)),
            value = OISUnescape(pair.substring(eq + 1));

        if (name.length)
            out[name] = value;
    }

    return out;
};

var OISRelativePath = function(/* CPURL */ url, /* CPURL */ root)
{
    var full = OISURLPath(url),
        base = root ? OISURLPath(root) : @"";

    if (base.length && ![base hasSuffix:@"/"])
        base = base + @"/";

    if (base.length && [full hasPrefix:base])
        full = full.substring(base.length);
    else if ([full hasPrefix:@"/"])
        full = full.substring(1);

    while ([full hasPrefix:@"/"])
        full = full.substring(1);

    if ([full hasSuffix:@"/"] && full.length > 1)
        full = full.substring(0, full.length - 1);

    return full;
};

// JSON values, member for member, whatever order an object's are in.
var OISJSONEqual = function(a, b)
{
    if (a === b)
        return YES;

    if (a == nil || b == nil || typeof a !== typeof b || typeof a !== "object")
        return NO;

    if (Array.isArray(a) || Array.isArray(b))
    {
        if (!Array.isArray(a) || !Array.isArray(b) || a.length !== b.length)
            return NO;

        for (var i = 0; i < a.length; i++)
            if (!OISJSONEqual(a[i], b[i]))
                return NO;

        return YES;
    }

    var names = Object.keys(a);

    if (names.length !== Object.keys(b).length)
        return NO;

    for (var i = 0; i < names.length; i++)
        if (!b.hasOwnProperty(names[i]) || !OISJSONEqual(a[names[i]], b[names[i]]))
            return NO;

    return YES;
};

var OISIsObject = function(json)
{
    return json != nil && typeof json === "object" && !Array.isArray(json);
};

var OISResponse = function(/* CPURL */ url, /* int */ status, /* CPDictionary */ headers)
{
    return [[ODataURLResponse alloc] initWithURL:url statusCode:status HTTPVersion:@"HTTP/1.1" headerFields:headers];
};

// PORT: no OISAppendText(): a body is a string. The message is returned,
// where ODataKit appends it to its data. The reason phrase is ODataBatch.j's
// (CAPPUCCINO: CPHTTPURLResponse has no +localizedStringForStatusCode:).
var OISAppendMessage = function(/* int */ status, /* CPDictionary */ headers, /* CPString */ body, /* CPString */ contentID)
{
    var out = @"Content-Type: application/http\r\nContent-Transfer-Encoding: binary\r\n";

    if (contentID)
        out += @"Content-ID: " + contentID + @"\r\n";

    out += @"\r\nHTTP/1.1 " + status + @" " + ODataHTTPReasonPhrase(status) + @"\r\n";

    var names = headers ? [headers allKeys] : [];

    for (var i = 0; i < names.length; i++)
        out += names[i] + @": " + [headers objectForKey:names[i]] + @"\r\n";

    out += @"\r\n";

    if ([body length])
        out += body;

    return out + @"\r\n";
};

// A snapshot's media type: its Content-Type header, or what its body is.
var OISSnapshotMediaType = function(/* Object */ resp)
{
    var type = OISIsObject(resp["headers"]) ? resp["headers"]["Content-Type"] : nil;

    if (!type)
    {
        if (resp["bodyXML"])
            type = @"application/xml";
        else if (typeof resp["body"] === "string")
            type = @"text/plain";
        else if (resp["body"] != nil)
            type = @"application/json";
    }

    return type ? type.split(@";")[0].trim().toLowerCase() : nil;
};

// Whether an Accept header admits a media type: type/subtype, type/* or */*.
// Parameters and q-values are ignored, as they are by the services the
// client talks to.
var OISAccepts = function(/* CPString */ accept, /* CPString */ type)
{
    if (![accept length])
        return YES;

    var major = type.split(@"/")[0],
        ranges = accept.split(@",");

    for (var i = 0; i < ranges.length; i++)
    {
        var r = ranges[i].split(@";")[0].trim().toLowerCase();

        if (r === @"*/*" || r === type)
            return YES;

        if (r === major + @"/*")
            return YES;
    }

    return NO;
};

@implementation ODataSnapshotTransport : CPObject
{
    CPURL    _serviceRoot    @accessors(property=serviceRoot);
    CPArray  _snapshotNames  @accessors(readonly, getter=snapshotNames);
    // Answer $batch with 404, as a service without it does.
    BOOL     _refusesBatches @accessors(property=refusesBatches);
    // What the service is like now. A snapshot with a "state" answers only
    // while the transport is in that state, and before any without one: the
    // same request can be answered one way, then, once the test says the
    // service has changed, another.
    CPString _state          @accessors(property=state);
    // PORT: see the top of the file. Default NO: answers wait for -deliver.
    BOOL     _deliversAtOnce @accessors(property=deliversAtOnce);
    CPArray  _snapshots;
    CPArray  _hits;
    CPArray  _refusals;
    CPArray  _batches;
    CPArray  _queue;
}

- (id)initWithDirectory:(CPString)directory serviceRoot:(CPURL)serviceRoot error:(@ref)error
{
    if (self = [super init])
    {
        _serviceRoot = serviceRoot;
        _hits = [];
        _refusals = [];
        _batches = [];
        _queue = [];
        _refusesBatches = NO;
        _deliversAtOnce = NO;

        var fs = process.mainModule.require("fs"),
            names = nil;

        try
        {
            names = fs.readdirSync(directory);
        }
        catch (exception)
        {
            if (error)
                @deref(error) = [CPError errorWithDomain:CPCocoaErrorDomain code:260
                                                userInfo:@{ CPLocalizedDescriptionKey: String(exception.message) }];

            return nil;
        }

        var loaded = [],
            labels = [];

        names = names.slice().sort();

        for (var i = 0; i < names.length; i++)
        {
            var name = names[i];

            if (![name hasSuffix:@".json"] || name === @"index.json")
                continue;

            var path = directory + @"/" + name,
                data = nil,
                json = nil;

            try
            {
                data = fs.readFileSync(path, "utf8");
            }
            catch (exception)
            {
                continue;
            }

            try
            {
                json = JSON.parse(data);
            }
            catch (exception)
            {
                if (error)
                    @deref(error) = OISError(ODataIncrementalStoreErrorDecoding, @"Snapshot " + name + @" is not JSON: " + exception.message);

                return nil;
            }

            if (!OISIsObject(json))
            {
                if (error)
                    @deref(error) = OISError(ODataIncrementalStoreErrorDecoding, @"Snapshot " + name + @" is not an object");

                return nil;
            }

            json["_file"] = name;
            loaded.push(json);
            labels.push(name.substring(0, name.length - @".json".length));
        }

        _snapshots = loaded;
        _snapshotNames = labels;
    }

    return self;
}

- (CPArray)hits
{
    return _hits.slice();
}

// $batch, as a service implements it: each request of the change set is
// answered from the snapshots, and the change set fails whole if any of
// them does. One entry per batch: the number of requests in it.
- (CPArray)batches
{
    return _batches.slice();
}

// POST $batch: every request of the change set answered from the
// snapshots, in order. A failure answers for the whole change set, alone
// (Part 1 section 11.7.7.5).
- (CPString)sendBatch:(CPURLRequest)request returningResponse:(@ref)response
{
    var multipart = @{ @"Content-Type": @"multipart/mixed; boundary=" + @"batchresponse_1", @"OData-Version": @"4.0" };

    if (_refusesBatches)
    {
        if (response)
            @deref(response) = OISResponse([request URL], 404, @{ @"Content-Type": @"application/json" });

        return @"{\"error\":{\"code\":\"\",\"message\":\"Resource not found for the segment '$batch'.\"}}";
    }

    var boundary = ODataMultipartBoundary([request valueForHTTPHeaderField:@"Content-Type"] || @""),
        parts = boundary ? ODataBatchParts([request HTTPBody] || @"", boundary) : nil,
        accept = [request valueForHTTPHeaderField:@"Accept"];

    if (!parts || !accept || accept.indexOf(@"multipart/mixed") !== 0)
    {
        _refusals.push(@"$batch that is not a multipart request asking for a multipart response");

        if (response)
            @deref(response) = OISResponse([request URL], 400, @{});

        return @"";
    }

    _batches.push(parts.length);

    var changeSet = @"",
        failure = nil;

    for (var i = 0; i < parts.length; i++)
    {
        var part = parts[i],
            url = [CPURL URLWithString:[part URLString] || @""],
            inner = [[url scheme] length] ? [CPURLRequest requestWithURL:url] : nil,
            status = 0,
            headers = @{},
            body = nil;

        if (!inner)
        {
            // TripPin: "a base URI was not specified for the batch reader".
            status = 500;
            body = @"{\"error\":{\"code\":\"\",\"message\":\"relative URI in a batch\"}}";
            _refusals.push(@"relative URI in a batch: " + [part URLString]);
        }
        else
        {
            [inner setHTTPMethod:[part method]];
            [inner setHTTPBody:[[part body] length] ? [part body] : nil];

            var names = [[part headers] allKeys];

            for (var n = 0; n < names.length; n++)
                [inner setValue:[[part headers] objectForKey:names[n]] forHTTPHeaderField:names[n]];

            var innerResponse = nil,
                error = nil;

            body = [self sendRequest:inner returningResponse:@ref(innerResponse) error:@ref(error)];

            if (body == nil)
            {
                status = 404;
                body = JSON.stringify({ "error": { "code": @"", "message": [error localizedDescription] || @"" } });
            }
            else
            {
                status = [innerResponse statusCode];
                headers = [innerResponse allHeaderFields];
            }
        }

        if (status >= 400)
        {
            failure = @"--batchresponse_1\r\n" + OISAppendMessage(status, headers, body, [part contentID]) + @"--batchresponse_1--\r\n";
            break;
        }

        changeSet += @"--changesetresponse_1\r\n" + OISAppendMessage(status, headers, body, [part contentID]);
    }

    if (response)
        @deref(response) = OISResponse([request URL], 200, multipart);

    if (failure)
        return failure;

    return @"--batchresponse_1\r\nContent-Type: multipart/mixed; boundary=changesetresponse_1\r\n\r\n" +
           changeSet + @"--changesetresponse_1--\r\n--batchresponse_1--\r\n";
}

// Requests answered with an error a real service would send: missing
// version headers, a body that is not JSON, an Accept it cannot meet.
- (CPArray)refusals
{
    return _refusals.slice();
}

// The snapshot of that name: a plain JavaScript object.
- (id)snapshotNamed:(CPString)name
{
    for (var i = 0; i < _snapshots.length; i++)
    {
        var file = _snapshots[i]["_file"];

        if (file === name + @".json" || file.substring(0, file.length - @".json".length) === name)
            return _snapshots[i];
    }

    return nil;
}

- (BOOL)matches:(id)snapshot request:(CPURLRequest)request
{
    var want = snapshot["request"];

    if (!OISIsObject(want))
        return NO;

    var method = want["method"] || @"GET";

    if (method !== [request HTTPMethod])
        return NO;

    var wantPath = want["path"] || @"";

    while ([wantPath hasPrefix:@"/"])
        wantPath = wantPath.substring(1);

    var gotPath = OISRelativePath([request URL], _serviceRoot);

    if (wantPath !== gotPath)
        return NO;

    var wantQuery = want["query"],
        gotQuery = OISQueryDictionary([request URL]);

    if (OISIsObject(wantQuery))
    {
        if (Object.keys(wantQuery).length !== Object.keys(gotQuery).length)
            return NO;

        for (var key in wantQuery)
            if (wantQuery.hasOwnProperty(key) && gotQuery[key] !== wantQuery[key])
                return NO;
    }
    else if (Object.keys(gotQuery).length)
        return NO;

    var wantBody = want["body"];

    if (wantBody !== undefined)
    {
        if (![[request HTTPBody] length])
            return NO;

        var gotBody = nil;

        try
        {
            gotBody = JSON.parse([request HTTPBody]);
        }
        catch (exception)
        {
            return NO;
        }

        if (!OISJSONEqual(wantBody, gotBody))
            return NO;
    }

    var wantHeaders = want["headers"];

    if (OISIsObject(wantHeaders))
    {
        for (var key in wantHeaders)
        {
            if (!wantHeaders.hasOwnProperty(key))
                continue;

            var got = [request valueForHTTPHeaderField:key];

            // null in a snapshot: the header must not be sent.
            if (wantHeaders[key] === null)
            {
                if (got != nil)
                    return NO;
            }
            else if (got !== wantHeaders[key])
                return NO;
        }
    }

    return YES;
}

// What a real service checks before it looks at the resource: the
// version headers, a Content-Type for a body, and an Accept it can meet.
// A mismatch is an OData error response, as a service would send, rather
// than a missing snapshot.
- (CPString)refusalOfRequest:(CPURLRequest)request snapshot:(id)snapshot status:(@ref)status
{
    if (![request valueForHTTPHeaderField:@"OData-MaxVersion"])
    {
        @deref(status) = 400;

        return @"OData-MaxVersion is required (Part 1 section 13.3)";
    }

    if ([[request HTTPBody] length])
    {
        var ct = [request valueForHTTPHeaderField:@"Content-Type"];

        if (!ct || ct.toLowerCase().indexOf(@"application/json") !== 0)
        {
            @deref(status) = 415;

            return @"Request body Content-Type " + (ct || @"(none)") + @" is not JSON";
        }

        if (![request valueForHTTPHeaderField:@"OData-Version"])
        {
            @deref(status) = 400;

            return @"OData-Version is required with a payload (Part 1 section 13.3)";
        }
    }

    var type = OISSnapshotMediaType(snapshot["response"] || {}),
        accept = [request valueForHTTPHeaderField:@"Accept"];

    if ([type length] && !OISAccepts(accept, type))
    {
        @deref(status) = 406;

        return @"Accept " + accept + @" does not admit " + type;
    }

    return nil;
}

// Answers from memory; the exchange finishes at -deliver, or before this
// returns when the transport delivers at once.
- (void)startExchange:(ODataExchange)exchange
{
    var response = nil,
        error = nil;

    [exchange setData:[self sendRequest:[exchange request] returningResponse:@ref(response) error:@ref(error)]];
    [exchange setURLResponse:response];
    // An answer with nothing in it is an answer.
    [exchange setError:[exchange data] != nil ? nil : error];

    if (_deliversAtOnce)
        [exchange finish];
    else
        _queue.push(exchange);
}

// PORT: finishes every exchange that waits, in the order they were
// started, and those their targets start meanwhile; the number finished.
- (int)deliver
{
    var count = 0;

    while (_queue.length)
    {
        [_queue.shift() finish];
        count++;
    }

    return count;
}

// The answer to one request, synchronously; -startExchange: is built on
// it. The body, as text ("" for none), or nil with the error when there
// is no snapshot for the request.
- (CPString)sendRequest:(CPURLRequest)request returningResponse:(@ref)response error:(@ref)error
{
    if ([request HTTPMethod] === @"POST" && OISRelativePath([request URL], _serviceRoot) === @"$batch")
        return [self sendBatch:request returningResponse:response];

    var hit = nil,
        state = _state;

    for (var i = 0; i < _snapshots.length && !hit; i++)
    {
        var snapshot = _snapshots[i];

        if (state && snapshot["state"] === state && [self matches:snapshot request:request])
            hit = snapshot;
    }

    for (var i = 0; i < _snapshots.length && !hit; i++)
    {
        var snapshot = _snapshots[i];

        if (snapshot["state"] == nil && [self matches:snapshot request:request])
            hit = snapshot;
    }

    if (!hit)
    {
        var bits = [];

        bits.push([request HTTPMethod] || @"?");
        bits.push([[request URL] absoluteString] || @"?");

        var ifMatch = [request valueForHTTPHeaderField:@"If-Match"];

        if ([ifMatch length])
            bits.push(@"If-Match=" + ifMatch);

        if ([[request HTTPBody] length])
            bits.push([request HTTPBody]);

        var msg = @"No snapshot for " + bits.join(@" ");

        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorTransport, msg);

        return nil;
    }

    var refusedStatus = 0,
        refusal = [self refusalOfRequest:request snapshot:hit status:@ref(refusedStatus)];

    if (refusal)
    {
        _refusals.push(refusal);

        if (response)
            @deref(response) = OISResponse([request URL], refusedStatus, @{ @"Content-Type": @"application/json" });

        return JSON.stringify({ "error": { "code": @"", "message": refusal } });
    }

    _hits.push(hit["_file"]);

    var resp = hit["response"] || {},
        status = resp["status"] || 200,
        headers = @{};

    if (OISIsObject(resp["headers"]))
    {
        for (var name in resp["headers"])
            if (resp["headers"].hasOwnProperty(name))
                [headers setObject:resp["headers"][name] forKey:name];
    }

    var body = @"";

    if (typeof resp["bodyXML"] === "string")
        body = resp["bodyXML"];
    else if (typeof resp["body"] === "string")
        body = resp["body"];
    else if (resp["body"] != nil)
        body = JSON.stringify(resp["body"]);

    if (response)
        @deref(response) = OISResponse([request URL], status, headers);

    return body;
}

@end
