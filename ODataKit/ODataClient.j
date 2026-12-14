/*
 * ODataClient.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataIncrementalStore/ODataClient.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Requests go out through a transport and come back by target-action (an
// ODataExchange). In a browser nothing may wait, so ODataKit's synchronous
// methods, which wait on a condition for the exchange to finish and return
// what it gave, give it to a handler here instead: -sendRequest:error: is
// -sendRequest:completionHandler:, whose handler is handler(response,
// error), and so on. Each is marked "PORT" where it is, and does what
// ODataKit's does, in its order.
//
// LATER: tracing - OTelKit's spans (OISTracedWire, -tracer,
// -spanNameFor:) are left out.
//
// Bodies are strings and JSON is plain JavaScript: see ODataTransport.j.

@import <Foundation/Foundation.j>

@import "ODataConfiguration.j"
@import "ODataTransport.j"
@import "ODataError.j"
@import "ODataValue.j"
@import "ODataBatch.j"

// PORT: ODataKit's waits on a condition until the exchange has finished;
// this one is told, and tells a function.
@implementation OISWaiter : CPObject
{
    Function _finished;
}

- (id)initWithFunction:(Function)finished
{
    if (self = [super init])
        _finished = finished;

    return self;
}

- (void)exchangeDidFinish:(ODataExchange)exchange
{
    _finished(exchange);
}

@end

// A request the service accepted to answer later (202): its status
// monitor, polled until it answers, within the configuration's asyncTimeout.
@implementation OISStatusMonitor : CPObject
{
    ODataExchange _exchange @accessors(property=exchange);  // the one sent: its request, the caller's context
    CPURL         _URL      @accessors(property=URL);
    CPDate        _deadline @accessors(property=deadline);
    // Finishes the caller's exchange from the answer, as the first response
    // would have: a JavaScript function of the wire exchange.
    Function      _finish   @accessors(property=finish);
}

@end

var OISIsHTTPResponse = function(response)
{
    return [response isKindOfClass:[CPHTTPURLResponse class]];
};

var OISHeaderOf = function(/* CPHTTPURLResponse */ response, /* CPString */ name)
{
    var headers = [response allHeaderFields],
        keys = [headers allKeys],
        wanted = name.toLowerCase();

    for (var i = 0; i < keys.length; i++)
        if (keys[i].toLowerCase() === wanted)
            return [headers objectForKey:keys[i]];

    return nil;
};

// MARK: - The client

// $expand's items, at its top level: A($select=B,C),D is A($select=B,C) and D.
var OISTopLevelItems = function(/* CPString */ list)
{
    var items = [],
        depth = 0,
        quoted = NO,
        start = 0;

    for (var i = 0; i < list.length; i++)
    {
        var c = list.charAt(i);

        if (c === "'")
            quoted = !quoted;
        else if (quoted)
            continue;
        else if (c === "(")
            depth++;
        else if (c === ")")
            depth--;
        else if (c === "," && depth === 0)
        {
            items.push(list.substring(start, i));
            start = i + 1;
        }
    }

    items.push(list.substring(start));

    return items;
};

// An $expand item behind a type cast: Ns.Type/Nav(...).
var OISIsCastExpansion = function(/* CPString */ item)
{
    var open = item.indexOf("("),
        path = open === -1 ? item : item.substring(0, open),
        slash = path.indexOf("/");

    return slash !== -1 && path.substring(0, slash).indexOf(".") !== -1;
};

// Percent-encoded, as UTF-8, but for RFC 3986's unreserved characters.
var OISEncodeQueryValue = function(/* CPString */ value)
{
    return encodeURIComponent(value).replace(/[!'()*]/g, function(c)
    {
        return "%" + c.charCodeAt(0).toString(16).toUpperCase();
    });
};

var OISRemovingPercentEncoding = function(/* CPString */ text)
{
    try
    {
        return decodeURIComponent(text);
    }
    catch (malformed)
    {
        return nil;
    }
};

// The URL without $expand's items behind a type cast (a derived type's
// own navigation properties, Ns.Type/Nav), which a service may not take
// (ODataKit's before 0.3.11 answers 501); nil when it has none.
var OISURLWithoutCastExpansions = function(/* CPURL */ url)
{
    // The URL's query, taken apart and put together by hand: Cappuccino
    // has no CPURLComponents.
    var whole = [url absoluteString],
        hash = whole.indexOf("#"),
        fragment = hash === -1 ? "" : whole.substring(hash),
        rest = hash === -1 ? whole : whole.substring(0, hash),
        mark = rest.indexOf("?"),
        query = mark === -1 ? "" : rest.substring(mark + 1);

    if (!query.length)
        return nil;

    var parts = [],
        changed = NO,
        given = query.split("&");

    for (var i = 0; i < given.length; i++)
    {
        var part = given[i],
            equals = part.indexOf("="),
            name = equals === -1 ? part : OISRemovingPercentEncoding(part.substring(0, equals));

        if (name !== "$expand")
        {
            parts.push(part);
            continue;
        }

        var value = OISRemovingPercentEncoding(part.substring(equals + 1)) || "",
            kept = [],
            items = OISTopLevelItems(value);

        for (var j = 0; j < items.length; j++)
        {
            if (OISIsCastExpansion(items[j]))
                changed = YES;
            else
                kept.push(items[j]);
        }

        if (kept.length)
            parts.push(part.substring(0, equals) + "=" + OISEncodeQueryValue(kept.join(",")));
    }

    if (!changed)
        return nil;

    return [CPURL URLWithString:rest.substring(0, mark) + (parts.length ? "?" + parts.join("&") : "") + fragment];
};

@implementation ODataClient : CPObject
{
    ODataConfiguration _configuration @accessors(readonly, getter=configuration);
    // nil: ODataDefaultTransport().
    id                 _transport     @accessors(property=transport);
    // A service refused $expand's type casts: left out from then on.
    BOOL               _castExpansionsRefused;
    // PORT: the requests of each change set on its way, by its exchange's
    // UID. ODataKit keeps them in the exchange's context, which is safe
    // there because its caller waits; here the caller has the exchange
    // back before the answer comes, and its context is the caller's to set.
    Object             _changeSets;
}

- (id)initWithConfiguration:(ODataConfiguration)configuration
{
    if (self = [super init])
    {
        _configuration = configuration;
        _castExpansionsRefused = NO;
        _changeSets = {};
    }

    return self;
}

// Sends a request with the configuration's headers. When it is done, the
// action goes to the target: the exchange's response is set, or its error
// (an HTTP error status is an error). The exchange is returned, too, for
// its context.
//
// The client's own exchange rides in the transport's as its context.
- (ODataExchange)sendRequest:(CPURLRequest)request target:(id)target action:(SEL)action
{
    var req = [request copy];

    [_configuration applyToRequest:req];

    var exchange = [[ODataExchange alloc] initWithRequest:req target:target action:action];

    [self transport:req context:exchange action:@selector(requestDidFinish:)];

    return exchange;
}

// The wire exchange carries context (the client's exchange, or a status
// monitor) back to action.
- (void)transport:(CPURLRequest)request context:(id)context action:(SEL)action
{
    var transport = _transport || ODataDefaultTransport(),
        wire = [[ODataExchange alloc] initWithRequest:request target:self action:action];

    [wire setContext:context];

    if (!transport)
    {
        [wire setError:OISError(ODataIncrementalStoreErrorTransport, @"No transport")];
        [wire finish];

        return;
    }

    [transport startExchange:wire];
}

// An HTTP response from the wire as an ODataHTTPResponse, or the error an
// error status is.
- (ODataHTTPResponse)responseFrom:(ODataExchange)wire error:(@ref)error
{
    if ([wire error])
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorTransport, [[wire error] localizedDescription]);

        return nil;
    }

    var http = [wire URLResponse];

    if (!OISIsHTTPResponse(http))
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorTransport, @"No HTTP response");

        return nil;
    }

    var body = [wire data] || @"";

    if ([http statusCode] >= 400)
    {
        var code = [http statusCode] == 412
            ? ODataIncrementalStoreErrorOptimisticLocking
            : ODataIncrementalStoreErrorHTTP + [http statusCode];

        if (error)
            @deref(error) = OISHTTPErrorWithChallenge(OISHTTPError(code, [http statusCode], [http URL] || [[wire request] URL], body),
                                                      OISHeaderOf(http, @"WWW-Authenticate"));

        return nil;
    }

    var out = [[ODataHTTPResponse alloc] init];

    [out setStatus:[http statusCode]];
    [out setData:body];
    [out setHeaders:[http allHeaderFields] || @{}];
    [out setURL:[http URL]];

    return out;
}

- (void)requestDidFinish:(ODataExchange)wire
{
    if ([self awaitedMonitor:wire finish:function(answer) { [self requestDidFinish:answer]; }])
        return;

    var exchange = [wire context],
        error = nil;

    [exchange setResponse:[self responseFrom:wire error:@ref(error)]];
    [exchange setError:error];
    [exchange setURLResponse:[wire URLResponse]];
    [exchange setData:[wire data]];
    [exchange finish];
}

// 202 to a request that preferred respond-async: its answer is at the
// status monitor in Location (Part 1 section 11.6), polled for it here;
// finish is given the answer as though it had been the response.
- (BOOL)awaitedMonitor:(ODataExchange)wire finish:(Function)finish
{
    var http = [wire URLResponse],
        location = OISIsHTTPResponse(http) && [http statusCode] == 202 ? OISHeaderOf(http, @"Location") : nil,
        prefer = [[wire request] valueForHTTPHeaderField:@"Prefer"];

    if ([wire error] || !location || !prefer || prefer.toLowerCase().indexOf(@"respond-async") === -1)
        return NO;

    var monitor = [[OISStatusMonitor alloc] init];

    [monitor setExchange:wire];
    [monitor setURL:[[CPURL URLWithString:location relativeToURL:[[wire request] URL]] absoluteURL]];
    [monitor setDeadline:[CPDate dateWithTimeIntervalSinceNow:[_configuration asyncTimeout]]];
    [monitor setFinish:finish];
    [self poll:monitor after:http];

    return YES;
}

// Asks the monitor again once Retry-After has passed (a second when it
// does not say).
- (void)poll:(OISStatusMonitor)monitor after:(CPHTTPURLResponse)response
{
    var retry = OISHeaderOf(response, @"Retry-After"),
        delay = [retry length] ? MAX(0.0, parseFloat(retry) || 0.0) : 1.0;

    delay = MIN(delay, MAX(0.0, [[monitor deadline] timeIntervalSinceNow]));

    setTimeout(function()
    {
        [self transport:[self monitorRequest:monitor method:@"GET"] context:monitor action:@selector(monitorDidAnswer:)];
    }, delay * 1000);
}

// Signed as any request, but not asking to be answered later itself.
- (CPURLRequest)monitorRequest:(OISStatusMonitor)monitor method:(CPString)method
{
    var request = [CPURLRequest requestWithURL:[monitor URL]];

    [request setHTTPMethod:method];
    [_configuration applyToRequest:request];
    [request setValue:nil forHTTPHeaderField:@"Prefer"];
    [request setValue:nil forHTTPHeaderField:@"Repeatability-Request-ID"];
    [request setValue:nil forHTTPHeaderField:@"Repeatability-First-Sent"];

    return request;
}

- (void)monitorDidAnswer:(ODataExchange)wire
{
    var monitor = [wire context],
        http = [wire URLResponse];

    if (![wire error] && OISIsHTTPResponse(http) && [http statusCode] == 202)
    {
        if ([[monitor deadline] timeIntervalSinceNow] > 0)
        {
            [self poll:monitor after:http];

            return;
        }

        // Given up on: the service may stop the work.
        [self transport:[self monitorRequest:monitor method:@"DELETE"] context:nil action:@selector(monitorDidForget:)];

        var caller = [[monitor exchange] context];

        // PORT: a change set's requests are not waited for any more.
        delete _changeSets[[caller UID]];
        [caller setError:OISError(ODataIncrementalStoreErrorTransport, @"The service had not answered at " + [[monitor URL] absoluteString] + @" in time")];
        [caller finish];

        return;
    }

    // The answer, as application/http; anything else stands as it is.
    var type = OISIsHTTPResponse(http) ? OISHeaderOf(http, @"Content-Type") : nil,
        wrapped = OISIsHTTPResponse(http) && [http statusCode] == 200 && type && type.toLowerCase().indexOf(@"application/http") === 0,
        message = wrapped ? ODataHTTPMessage([wire data]) : nil,
        answer = [[ODataExchange alloc] initWithRequest:[[monitor exchange] request] target:nil action:nil];

    [answer setContext:[[monitor exchange] context]];
    [answer setError:[wire error]];
    [answer setURLResponse:[wire URLResponse]];
    [answer setData:[wire data]];

    if (message && [message status])
    {
        [answer setURLResponse:[[ODataURLResponse alloc] initWithURL:[[[monitor exchange] request] URL] statusCode:[message status]
                                                         HTTPVersion:@"HTTP/1.1" headerFields:[message headers]]];
        [answer setData:[message body]];
    }

    // Not a 202 any more, so not polled again.
    [monitor finish](answer);
}

- (void)monitorDidForget:(ODataExchange)wire
{
}

// PORT: start(waiter) sends, with the waiter as its target; handler(exchange,
// error) when it has finished. ODataKit's gives up at a deadline of its
// own; here the transport's timeout is the only one.
- (void)waitFor:(Function)start completionHandler:(Function)handler
{
    var waiter = [[OISWaiter alloc] initWithFunction:function(exchange)
    {
        if ([exchange error])
            return handler(nil, [exchange error]);

        handler(exchange, nil);
    }];

    start(waiter);
}

// Any read: a derived type's to-ones, asked for behind its cast
// ($expand=Ns.Type/Nav), refused (400, 501): asked again without them, and
// left out from then on; each is then read when it is asked for.
// PORT: -sendRequest:error:, handler(response, error).
- (void)sendRequest:(CPURLRequest)request completionHandler:(Function)handler
{
    var read = ([request HTTPMethod] || @"GET") === @"GET",
        plain = read && _castExpansionsRefused ? OISURLWithoutCastExpansions([request URL]) : nil;

    if (plain)
    {
        var without = [request copy];

        [without setURL:plain];
        request = without;
    }

    [self sendRequestOnce:request completionHandler:function(response, failure)
    {
        var status = [[[failure userInfo] objectForKey:ODataErrorHTTPStatusKey] intValue];

        plain = read && !response && (status == 400 || status == 501) ? OISURLWithoutCastExpansions([request URL]) : nil;

        if (!plain)
            return handler(response, response ? nil : failure);

        _castExpansionsRefused = YES;

        var without = [request copy];

        [without setURL:plain];
        [self sendRequestOnce:without completionHandler:function(again, againFailure)
        {
            handler(again, again ? nil : againFailure);
        }];
    }];
}

// PORT: -sendRequestOnce:error:, handler(response, error).
- (void)sendRequestOnce:(CPURLRequest)request completionHandler:(Function)handler
{
    // Its repeatability headers once, so that a repeat is the same request.
    var prepared = [request copy];

    [_configuration applyToRequest:prepared];
    request = prepared;

    var send = function(aRequest, then)
    {
        [self waitFor:function(waiter)
        {
            return [self sendRequest:aRequest target:waiter action:@selector(exchangeDidFinish:)];
        } completionHandler:function(exchange, failure)
        {
            then([exchange response], failure);
        }];
    };

    var again = 0;

    var answered = function(response, failure)
    {
        // No answer at all to a repeatable request: sent again, the same.
        if (again < 2 && !response && [request valueForHTTPHeaderField:@"Repeatability-Request-ID"] &&
            [[failure userInfo] objectForKey:ODataErrorHTTPStatusKey] == nil)
        {
            again++;

            return send(request, answered);
        }

        var refused = !response && [[[failure userInfo] objectForKey:ODataErrorHTTPStatusKey] intValue] == 401;

        var finish = function(response, failure, refused)
        {
            // Refused still: what the service would take, as $metadata says.
            var expected = refused ? [_configuration expectedCredentials] : nil;

            if (expected)
            {
                var info = [[failure userInfo] mutableCopy];

                [info setObject:expected forKey:CPLocalizedRecoverySuggestionErrorKey];
                failure = [CPError errorWithDomain:[failure domain] code:[failure code] userInfo:info];
            }

            handler(response, response ? nil : failure);
        };

        // Refused: once more, with a fresh token from the provider.
        if (refused && [_configuration refreshCredentials])
        {
            var fresh = [request copy];

            [fresh setValue:nil forHTTPHeaderField:@"Authorization"];

            return send(fresh, function(response, failure)
            {
                finish(response, failure, !response && [[[failure userInfo] objectForKey:ODataErrorHTTPStatusKey] intValue] == 401);
            });
        }

        finish(response, failure, refused);
    };

    send(request, answered);
}

// PORT: -JSONAtURL:error:, handler(json, error). JSON is JavaScript's own;
// CPNull for 204 No Content.
- (void)JSONAtURL:(CPURL)url completionHandler:(Function)handler
{
    [self JSONAtURL:url headers:nil completionHandler:handler];
}

// PORT: -JSONAtURL:headers:error:, handler(json, error).
- (void)JSONAtURL:(CPURL)url headers:(CPDictionary)headers completionHandler:(Function)handler
{
    var req = [CPURLRequest requestWithURL:url],
        names = [headers allKeys] || [];

    [req setHTTPMethod:@"GET"];

    for (var i = 0; i < [names count]; i++)
        [req setValue:[headers objectForKey:names[i]] forHTTPHeaderField:names[i]];

    [self sendRequest:req completionHandler:function(response, error)
    {
        if (!response)
            return handler(nil, error);

        if ([response status] == 204)
            return handler([CPNull null], nil);

        var jsonError = nil,
            json = [response JSONWithError:@ref(jsonError)];

        handler(json, json == nil ? jsonError : nil);
    }];
}

// PORT: -textAtURL:error:, handler(text, error).
- (void)textAtURL:(CPURL)url completionHandler:(Function)handler
{
    var req = [CPURLRequest requestWithURL:url];

    [req setHTTPMethod:@"GET"];
    [req setValue:@"text/plain" forHTTPHeaderField:@"Accept"];

    [self sendRequest:req completionHandler:function(response, error)
    {
        if (!response)
            return handler(nil, error);

        handler([response data] || @"", nil);
    }];
}

// PORT: -sendJSONMethod:URL:body:etag:error:, handler(response, error).
- (void)sendJSONMethod:(CPString)method
                   URL:(CPURL)url
                  body:(id)body
                  etag:(CPString)etag
     completionHandler:(Function)handler
{
    var error = nil,
        req = [self requestWithMethod:method URL:url body:body etag:etag error:@ref(error)];

    if (!req)
        return handler(nil, error);

    [self sendRequest:req completionHandler:handler];
}

// PORT: -sendChangeSet:error:, handler(responses, error).
- (void)sendChangeSet:(CPArray)requests completionHandler:(Function)handler
{
    [self waitFor:function(waiter)
    {
        return [self sendChangeSet:requests target:waiter action:@selector(exchangeDidFinish:)];
    } completionHandler:function(exchange, error)
    {
        handler([exchange responses], error);
    }];
}

// Sends the requests as one change set of a $batch: they succeed or fail
// together. Reports as -sendRequest:target:action: does, with the
// exchange's responses set (one ODataHTTPResponse a request, in order), or
// its error: that of the request that failed, or of the $batch itself.
- (ODataExchange)sendChangeSet:(CPArray)requests target:(id)target action:(SEL)action
{
    var url = [CPURL URLWithString:[[_configuration serviceRoot] absoluteString] + @"$batch"],
        batch = [CPURLRequest requestWithURL:url];

    [batch setHTTPMethod:@"POST"];

    if ([_configuration JSONBatch])
    {
        // 4.01's JSON batch format (JSON Format section 19).
        [batch setHTTPBody:ODataJSONBatchBody(requests)];
        [batch setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
        [batch setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    }
    else
    {
        var boundary = @"batch_" + [[CPUUID UUID] UUIDString];

        [batch setHTTPBody:ODataChangeSetBody(requests, boundary)];
        [batch setValue:@"multipart/mixed; boundary=" + boundary forHTTPHeaderField:@"Content-Type"];
        [batch setValue:@"multipart/mixed" forHTTPHeaderField:@"Accept"];
    }

    [_configuration applyToRequest:batch];

    var exchange = [[ODataExchange alloc] initWithRequest:batch target:target action:action];

    [exchange setContext:requests];
    _changeSets[[exchange UID]] = requests;
    [self transport:batch context:exchange action:@selector(changeSetDidFinish:)];

    return exchange;
}

- (void)changeSetDidFinish:(ODataExchange)wire
{
    if ([self awaitedMonitor:wire finish:function(answer) { [self changeSetDidFinish:answer]; }])
        return;

    var exchange = [wire context],
        requests = _changeSets[[exchange UID]] || [],
        error = nil;

    delete _changeSets[[exchange UID]];

    [exchange setResponses:[self changeSetResponsesFrom:wire requests:requests error:@ref(error)]];
    [exchange setError:error];
    [exchange setURLResponse:[wire URLResponse]];
    [exchange setData:[wire data]];
    [exchange finish];
}

- (CPArray)changeSetResponsesFrom:(ODataExchange)wire requests:(CPArray)requests error:(@ref)error
{
    var response = [self responseFrom:wire error:error];

    if (!response)
        return nil;

    var url = [[wire request] URL],
        type = [response valueForHeader:@"Content-Type"] || @"",
        responseBoundary = ODataMultipartBoundary(type),
        isJSON = type.toLowerCase().indexOf(@"application/json") === 0,
        parts = nil;

    if (isJSON)
        parts = ODataJSONBatchParts([response data]);
    else if (responseBoundary)
        parts = ODataBatchParts([response data], responseBoundary);

    if (!parts)
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorDecoding, isJSON ? @"The $batch response is not a JSON batch response"
                                                                                : @"The $batch response is not a multipart body");

        return nil;
    }

    // A change set that failed is answered with one response: the failure
    // (section 11.7.7.5). In JSON, each of its requests has one, the others
    // 424 Failed Dependency: the failure is the one that is not.
    var failure = nil;

    for (var i = 0; i < parts.length; i++)
    {
        if ([parts[i] status] >= 400 && (!failure || [failure status] == 424))
            failure = parts[i];
    }

    if (failure)
    {
        var index = [failure contentID] ? parseInt([failure contentID], 10) - 1 : 0,
            failed = index >= 0 && index < requests.length ? [requests[index] URL] : url,
            code = [failure status] == 412
                ? ODataIncrementalStoreErrorOptimisticLocking
                : ODataIncrementalStoreErrorHTTP + [failure status];

        if (error)
            @deref(error) = OISHTTPErrorWithChallenge(OISHTTPError(code, [failure status], failed, [failure body]), [failure valueForHeader:@"WWW-Authenticate"]);

        return nil;
    }

    if (parts.length != requests.length)
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorDecoding, @"$batch answered " + parts.length + @" of " + requests.length + @" requests");

        return nil;
    }

    var responses = [];

    for (var i = 0; i < parts.length; i++)
    {
        var part = parts[i],
            one = [[ODataHTTPResponse alloc] init];

        [one setStatus:[part status]];
        [one setData:[part body]];
        [one setHeaders:[part headers]];
        [one setURL:[requests[i] URL]];
        responses.push(one);
    }

    return responses;
}

// The request of a JSON method, not sent: JSON body (a plain JavaScript
// value, as all JSON here), If-Match, Prefer, and the configuration's
// headers.
- (CPURLRequest)requestWithMethod:(CPString)method URL:(CPURL)url body:(id)body etag:(CPString)etag error:(@ref)error
{
    var req = [CPURLRequest requestWithURL:url];

    [req setHTTPMethod:method];

    if (body != nil)
    {
        var text = nil;

        try
        {
            /* OISJSONText: a body may hold what the value coder wrote
               (a CPDecimalNumber's digits, a complex value's dictionary) */
            text = OISJSONText(body);
        }
        catch (exception)
        {
            text = nil;

            if (error)
                @deref(error) = OISError(ODataIncrementalStoreErrorDecoding, @"The body is not JSON: " + exception.message);
        }

        if (text == nil)
        {
            if (error && @deref(error) == nil)
                @deref(error) = OISError(ODataIncrementalStoreErrorDecoding, @"The body is not JSON");

            return nil;
        }

        [req setHTTPBody:text];
    }

    if (etag)
        [req setValue:etag forHTTPHeaderField:@"If-Match"];

    // The entity back in the response, with its new key and ETag, saves a
    // GET (Part 1 section 8.2.8.7). Not for $ref, which has no entity.
    var entity = (method === @"POST" || method === @"PATCH") && ![[url path] hasSuffix:@"/$ref"];

    if (entity)
        [req setValue:@"return=representation" forHTTPHeaderField:@"Prefer"];

    [_configuration applyToRequest:req];

    return req;
}

// PORT: -metadataWithError:, handler(metadata, error).
- (void)metadataWithCompletionHandler:(Function)handler
{
    var url = [CPURL URLWithString:[[_configuration serviceRoot] absoluteString] + @"$metadata"],
        req = [CPURLRequest requestWithURL:url];

    [req setHTTPMethod:@"GET"];
    [req setValue:@"application/xml" forHTTPHeaderField:@"Accept"];

    [self sendRequest:req completionHandler:function(response, error)
    {
        handler([response data], response ? nil : error);
    }];
}

@end
