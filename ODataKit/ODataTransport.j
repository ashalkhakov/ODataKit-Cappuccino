/*
 * ODataTransport.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataKit/ODataTransport.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// ODataKit - requests on their way: exchanges, transports, HTTP responses.
//
// What a client and a service share of HTTP: an exchange (a request, and
// once it is done its response, target-action), the transport that
// carries it, a response and its OData control information, and
// Core.Messages.
//
// Two conventions of this translation, which everything downstream
// relies on:
//
//   - A body is a string.  Where ODataKit has NSData (an exchange's and a
//     response's `data`, a request's HTTPBody) there is a CPString here:
//     the JSON or the text as it travelled.
//   - JSON is plain JavaScript.  -JSONWithError: parses with JSON.parse,
//     so an object is an Object and an array an Array, NOT a CPDictionary
//     and a CPArray: read `json["value"]`, ask `Array.isArray(json)`.
//     ODataMessage's +messagesInJSON: and -JSONObject, and
//     ODataNormalizedControlInformation(), take and give the same.
//     Headers are not JSON: they are a CPDictionary.
//
// A request is a CPURLRequest (Cappuccino has no mutable variant: every
// CPURLRequest can be changed).

@import <Foundation/Foundation.j>

ODataMessagesAnnotation = @"@Org.OData.Core.V1.Messages";

// A JSON object, as against an array, a string, a number, null.
var OISIsJSONObject = function(json)
{
    return json !== nil && json !== undefined && typeof json === "object" && !Array.isArray(json) && !json.isa;
};

// Core.Messages (the Core vocabulary's MessageType): what a service says
// of a request it answered, alongside the answer: a price rounded, a
// field ignored. In a JSON body as the instance annotation
// @Org.OData.Core.V1.Messages (or @Core.Messages), of the whole response
// or of one entity in it.
@implementation ODataMessage : CPObject
{
    CPString _code     @accessors(property=code);
    CPString _message  @accessors(property=message);
    CPString _severity @accessors(property=severity);  // success, info, warning, error
    CPString _target   @accessors(property=target);
    CPArray  _details  @accessors(property=details);
}

+ (id)messageWithCode:(CPString)code text:(CPString)text severity:(CPString)severity target:(CPString)target
{
    var message = [[self alloc] init];

    [message setCode:code || @""];
    [message setMessage:text || @""];
    [message setSeverity:severity || @"info"];
    [message setTarget:target];
    [message setDetails:[]];

    return message;
}

// The messages an object of a JSON body carries: nil for none.
+ (CPArray)messagesInJSON:(id)json
{
    if (!OISIsJSONObject(json))
        return nil;

    var list = json[ODataMessagesAnnotation] || json[@"@Core.Messages"];

    if (!Array.isArray(list))
        return nil;

    var messages = [];

    for (var i = 0; i < list.length; i++)
    {
        var message = OISMessageFromJSON(list[i]);

        if (message)
            messages.push(message);
    }

    return messages.length ? messages : nil;
}

// A plain JavaScript object, as all JSON here.
- (id)JSONObject
{
    var json = { "code": _code || @"", "message": _message || @"", "severity": _severity || @"info" };

    if (_target)
        json["target"] = _target;

    if ([_details count])
    {
        json["details"] = [];

        for (var i = 0; i < _details.length; i++)
            json["details"].push([_details[i] JSONObject]);
    }

    return json;
}

- (CPString)description
{
    return @"<ODataMessage " + _severity + @" " + _code + @": " + _message + (_target ? @" at " + _target : @"") + @">";
}

@end

var OISMessageFromJSON = function(json)
{
    if (!OISIsJSONObject(json))
        return nil;

    var code = json["code"],
        text = json["message"],
        severity = json["severity"],
        target = json["target"],
        message = [ODataMessage messageWithCode:typeof code === "string" ? code : (code == nil ? nil : String(code))
                                           text:typeof text === "string" ? text : @""
                                       severity:typeof severity === "string" ? severity : @"info"
                                         target:typeof target === "string" ? target : nil],
        details = [],
        list = Array.isArray(json["details"]) ? json["details"] : [];

    for (var i = 0; i < list.length; i++)
    {
        var inner = OISMessageFromJSON(list[i]);

        if (inner)
            details.push(inner);
    }

    [message setDetails:details];

    return message;
};

@implementation ODataHTTPResponse : CPObject
{
    int          _status  @accessors(property=status);
    CPString     _data    @accessors(property=data);     // the body, as text: see the top of the file
    CPDictionary _headers @accessors(property=headers);
    CPURL        _URL     @accessors(property=URL);
}

- (CPString)etag
{
    return [self valueForHeader:@"ETag"];
}

// Header names are case-insensitive (RFC 9110), whatever case the
// transport kept them in.
- (CPString)valueForHeader:(CPString)name
{
    var keys = [_headers allKeys],
        wanted = name.toLowerCase();

    for (var i = 0; i < keys.length; i++)
        if (keys[i].toLowerCase() === wanted)
            return [_headers objectForKey:keys[i]];

    return nil;
}

// The JSON body, as plain JavaScript values (see the top of the file),
// with control information spelled one way whatever the payload's
// OData-Version: a 4.01 payload may leave out the odata. prefix (JSON
// Format 4.01 section 4.5), so @etag, @nextLink and Orders@count become
// @odata.etag, @odata.nextLink and Orders@odata.count. A payload that
// says it is 4.0 is taken as it is; one that says nothing, as 4.01.
- (id)JSONWithError:(@ref)error
{
    var json = nil;

    try
    {
        json = JSON.parse(_data || @"");
    }
    catch (exception)
    {
        if (error)
            @deref(error) = [CPError errorWithDomain:CPCocoaErrorDomain code:3840
                                            userInfo:@{ CPLocalizedDescriptionKey: @"The data is not JSON: " + exception.message }];

        return nil;
    }

    return json ? ODataNormalizedControlInformation(json, [self valueForHeader:@"OData-Version"]) : nil;
}

@end

// MARK: - Control information

// The control information names of JSON Format 4.01 section 4.5.
var OISControlNames = nil;

var OISControlName = function(/* CPString */ annotation)
{
    if (!OISControlNames)
    {
        OISControlNames = {};

        [@"context", @"metadataEtag", @"type", @"count", @"nextLink", @"deltaLink", @"id",
         @"editLink", @"readLink", @"etag", @"navigationLink", @"associationLink",
         @"mediaEditLink", @"mediaReadLink", @"mediaContentType", @"mediaEtag",
         @"removed", @"delta", @"bind"].forEach(function(name)
        {
            OISControlNames[name] = YES;
        });
    }

    return OISControlNames.hasOwnProperty(annotation) ? @"odata." + annotation : nil;
};

// The same, for JSON already parsed, from a payload of this OData-Version.
ODataNormalizedControlInformation = function(json, /* CPString */ version)
{
    if (version && version.indexOf(@"4.0") === 0 && version.indexOf(@"4.01") !== 0)
        return json;

    if (Array.isArray(json))
    {
        var list = [];

        for (var i = 0; i < json.length; i++)
            list.push(ODataNormalizedControlInformation(json[i], version));

        return list;
    }

    if (!OISIsJSONObject(json))
        return json;

    var out = {};

    for (var key in json)
    {
        if (!json.hasOwnProperty(key))
            continue;

        var value = ODataNormalizedControlInformation(json[key], version),
            at = key.lastIndexOf(@"@"),
            prefixed = at === -1 ? nil : OISControlName(key.substring(at + 1));

        if (prefixed)
        {
            var spelled = key.substring(0, at) + @"@" + prefixed;

            if (!json.hasOwnProperty(spelled))
                out[spelled] = value;

            continue;
        }

        out[key] = value;
    }

    return out;
};

// MARK: - Exchanges

// PORT: Cappuccino's CPHTTPURLResponse cannot be made with a status and
// headers (only CPURLConnection fills one in, through private setters),
// so this is the response a transport makes: NSHTTPURLResponse's
// initializer, on a subclass, so that -isKindOfClass:CPHTTPURLResponse,
// -URL, -statusCode and -allHeaderFields are what they are for
// Cappuccino's own.
@implementation ODataURLResponse : CPHTTPURLResponse

- (id)initWithURL:(CPURL)url statusCode:(int)statusCode HTTPVersion:(CPString)HTTPVersion headerFields:(CPDictionary)headerFields
{
    if (self = [super initWithURL:url])
    {
        _statusCode = statusCode;
        _responseHeaders = headerFields ? [CPDictionary dictionaryWithDictionary:headerFields] : @{};
    }

    return self;
}

@end

// One request on its way, and once it is done, how it went. Whoever
// starts an exchange gives it a target and an action; -finish sends the
// action to the target, with the exchange as its argument, once:
//
//   - (void)exchangeDidFinish:(ODataExchange)exchange;
//
// That is how both layers report: a transport fills in the HTTP response
// and data, or an error, and finishes; the client fills in the OData
// response (or change-set responses), or an OData error, and finishes.
@implementation ODataExchange : CPObject
{
    CPURLRequest      _request     @accessors(readonly, getter=request);
    id                _context     @accessors(property=context);      // the starter's own, untouched
    // Set by the transport.
    CPURLResponse     _URLResponse @accessors(property=URLResponse);
    CPString          _data        @accessors(property=data);         // the body, as text: see the top of the file
    // Set by the transport (a request that never got an answer) or the client.
    CPError           _error       @accessors(property=error);
    // Set by the client.
    ODataHTTPResponse _response    @accessors(property=response);
    CPArray           _responses   @accessors(property=responses);    // a change set's, in order
    id                _target;
    SEL               _action;
    BOOL              _finished;
}

- (id)initWithRequest:(CPURLRequest)request target:(id)target action:(SEL)action
{
    if (self = [super init])
    {
        _request = [request copy];
        _target = target;
        _action = action;
        _finished = NO;
    }

    return self;
}

- (BOOL)isFinished
{
    return _finished;
}

// Sends the action to the target the first time it is called; later
// calls do nothing. The target is let go of after.
- (void)finish
{
    if (_finished)
        return;

    _finished = YES;

    var target = _target,
        action = _action;

    _target = nil;

    if (target && action)
        [target performSelector:action withObject:self];
}

@end

// How requests reach a service: the ODataTransport protocol, informal
// here. A transport is any object that answers
//
//   - (void)startExchange:(ODataExchange)exchange;
//
// Send the exchange's request; when it is done - before returning, or
// later - set URLResponse and data, or error, and call -finish.
//
// (ODataKit's one rule, not to finish by waiting for the thread that
// started the exchange, has nothing to say here: there is one thread and
// nobody waits.)

// MARK: - Default transports

// PORT: the transport of a browser, in the place of ODataKit's
// NSURLSession and NSURLConnection transports: XMLHttpRequest,
// asynchronous. The answer's body is its text. A request that accepts
// anything (Accept: */*, which only a stream's download sends) is
// answered in bytes, a Uint8Array, unless it is refused: an error's body
// is text. A request's body goes as it is: text, or for a stream what
// XMLHttpRequest sends (a Uint8Array, an ArrayBuffer, a Blob).
@implementation ODataXHRTransport : CPObject

// Whether a browser keeps the header to itself: the forbidden request
// headers of the Fetch standard, and User-Agent, which Chromium keeps
// too. A browser does not throw when one is set: it leaves it out and
// writes an error in its console, once a request.
+ (BOOL)browserKeepsHeader:(CPString)name
{
    var lower = [name lowercaseString];

    if ([lower hasPrefix:@"proxy-"] || [lower hasPrefix:@"sec-"])
        return YES;

    return [[@"accept-charset", @"accept-encoding", @"access-control-request-headers", @"access-control-request-method",
             @"connection", @"content-length", @"cookie", @"cookie2", @"date", @"dnt", @"expect", @"host", @"keep-alive",
             @"origin", @"referer", @"set-cookie", @"te", @"trailer", @"transfer-encoding", @"upgrade", @"user-agent",
             @"via"] containsObject:lower];
}

// Whether XMLHttpRequest is a browser's (under Node it is a package's,
// which sends every header).
+ (BOOL)isInBrowser
{
    return typeof document !== "undefined" && typeof navigator !== "undefined" && typeof process === "undefined";
}

- (void)startExchange:(ODataExchange)exchange
{
    var request = [exchange request],
        xhr = new XMLHttpRequest(),
        headers = [request allHTTPHeaderFields],
        names = [headers allKeys],
        body = [request HTTPBody],
        inBrowser = [ODataXHRTransport isInBrowser],
        binary = [request valueForHTTPHeaderField:@"Accept"] === @"*/*",
        done = NO;

    var fail = function(/* CPString */ why)
    {
        if (done)
            return;

        done = YES;
        [exchange setError:[CPError errorWithDomain:@"ODataXHRTransportErrorDomain" code:xhr.status || 0
                                           userInfo:@{ CPLocalizedDescriptionKey: why }]];
        [exchange finish];
    };

    // An answer is an event no one else turns the run loop for (as
    // CPURLConnection does for its own): what the exchange's target left
    // on it - a context's pending changes and their notification, a
    // view's layout - would wait for the user's next event.
    var turn = function()
    {
        [[CPRunLoop currentRunLoop] limitDateForMode:CPDefaultRunLoopMode];
    };

    xhr.onreadystatechange = function()
    {
        if (xhr.readyState !== 4 || done)
            return;

        // No status: the request never got an answer.
        if (!xhr.status)
        {
            fail(@"No answer from " + [[request URL] absoluteString]);
            return turn();
        }

        done = YES;

        if (binary)
        {
            // Node's XMLHttpRequest answers with a Buffer whatever was asked.
            var raw = xhr.response,
                bytes = (raw instanceof ArrayBuffer) ? new Uint8Array(raw) : ((raw != nil && raw.buffer instanceof ArrayBuffer) ? raw : nil);

            if (bytes == nil)
                [exchange setData:(typeof raw === "string") ? raw : @""];
            else if (xhr.status >= 400)
                [exchange setData:new TextDecoder().decode(bytes)];
            else
                [exchange setData:bytes];
        }
        else
            [exchange setData:xhr.responseText || @""];

        [exchange setURLResponse:[[ODataURLResponse alloc] initWithURL:xhr.responseURL ? [CPURL URLWithString:xhr.responseURL] : [request URL]
                                                            statusCode:xhr.status
                                                           HTTPVersion:@"HTTP/1.1"
                                                          headerFields:[CPHTTPURLResponse parseHTTPHeaders:xhr.getAllResponseHeaders()]]];
        [exchange finish];
        turn();
    };

    xhr.ontimeout = function()
    {
        fail(@"The request to " + [[request URL] absoluteString] + @" timed out");
        turn();
    };

    try
    {
        xhr.open([request HTTPMethod] || @"GET", [[request URL] absoluteString], YES);

        if (binary)
            xhr.responseType = "arraybuffer";

        for (var i = 0; i < names.length; i++)
        {
            // A browser keeps some headers to itself (User-Agent, Cookie).
            if (inBrowser && [ODataXHRTransport browserKeepsHeader:names[i]])
                continue;

            try
            {
                xhr.setRequestHeader(names[i], [headers objectForKey:names[i]]);
            }
            catch (refused)
            {
            }
        }

        if ([request withCredentials])
            xhr.withCredentials = YES;

        if ([request timeoutInterval] > 0)
            xhr.timeout = [request timeoutInterval] * 1000;

        // A stream's body is no string, and answers no message.
        xhr.send((body != nil && (body.isa === undefined || [body length])) ? body : null);
    }
    catch (exception)
    {
        fail(String(exception && exception.message || exception));
    }
}

@end

var OISDefaultTransport = nil;

// The transport a client uses when it is given none: XMLHttpRequest. For
// a transport that wraps the network (one that logs, say) to hand
// exchanges on to.
ODataDefaultTransport = function()
{
    if (!OISDefaultTransport)
        OISDefaultTransport = [[ODataXHRTransport alloc] init];

    return OISDefaultTransport;
};
