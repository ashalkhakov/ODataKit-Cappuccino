/*
 * ODataBatch.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataKit/ODataBatch.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// ODataIncrementalStore - multipart $batch (Part 1 section 11.7).
//
// OData 4.0's batch format: a multipart/mixed body whose parts are HTTP
// messages, with a nested multipart/mixed change set for requests that
// succeed or fail together. The JSON batch format is 4.01 only.
//
// Bodies are strings, here as everywhere (ODataTransport.j): a batch's
// body, a part's, an application/http message. Headers are a CPDictionary.

@import <Foundation/Foundation.j>
// CPUUID is FreeCoreData's.
@import <CoreData/CoreData.j>

// One HTTP message out of a batch: a request (method, URL) or a response
// (status), its headers, its body, and its Content-ID if it had one.
@implementation ODataBatchPart : CPObject
{
    CPString     _method    @accessors(property=method);
    CPString     _URLString @accessors(property=URLString);
    int          _status    @accessors(property=status);
    CPDictionary _headers   @accessors(property=headers);
    CPString     _body      @accessors(property=body);
    CPString     _contentID @accessors(property=contentID);
    // The boundary of the change set the part came in; nil for a part of the
    // batch itself.
    CPString     _changeSet @accessors(property=changeSet);
}

- (id)init
{
    if (self = [super init])
    {
        _headers = @{};
        _body = @"";
        // PORT: an instance variable starts as nil, not as 0.
        _status = 0;
    }

    return self;
}

// Case-insensitive, as header names are.
- (CPString)valueForHeader:(CPString)name
{
    var keys = [_headers allKeys],
        wanted = name.toLowerCase();

    for (var i = 0; i < keys.length; i++)
        if (keys[i].toLowerCase() === wanted)
            return [_headers objectForKey:keys[i]];

    return nil;
}

@end

// MARK: - Writing

// PORT: no OISAppend(): a body is a string, and what ODataKit appends to
// its data is added to the string.

// Headers a request of a batch carries: what describes it, not what the
// batch request carries for them all.
var OISBatchCarriesHeader = function(/* CPString */ name)
{
    var lower = name.toLowerCase();

    return lower !== @"authorization" && lower !== @"user-agent" && lower !== @"content-length" && lower !== @"host";
};

// PORT: -sortedArrayUsingSelector:@selector(compare:) of a dictionary's
// keys: by their UTF-16 code units, as -compare: has them.
var OISSortedNames = function(/* CPDictionary */ headers)
{
    return headers ? [headers allKeys].slice().sort() : [];
};

// A batch holding one change set of these requests, each with an absolute
// URL (services such as TripPin reject relative ones in a batch). The
// Content-IDs are 1, 2, ... in order.
function ODataChangeSetBody(/* CPArray of CPURLRequest */ requests, /* CPString */ batchBoundary)
{
    var changeSet = @"changeset_" + [[CPUUID UUID] UUIDString],
        out = @"--" + batchBoundary + @"\r\nContent-Type: multipart/mixed; boundary=" + changeSet + @"\r\n\r\n",
        contentID = 1;

    for (var i = 0; i < requests.length; i++)
    {
        var request = requests[i];

        out += @"--" + changeSet + @"\r\nContent-Type: application/http\r\nContent-Transfer-Encoding: binary\r\nContent-ID: " + (contentID++) + @"\r\n\r\n";
        out += ([request HTTPMethod] || @"GET") + @" " + [[request URL] absoluteString] + @" HTTP/1.1\r\n";

        var headers = [request allHTTPHeaderFields],
            names = OISSortedNames(headers);

        for (var n = 0; n < names.length; n++)
        {
            if (!OISBatchCarriesHeader(names[n]))
                continue;

            out += names[n] + @": " + [headers objectForKey:names[n]] + @"\r\n";
        }

        out += @"\r\n";

        if ([[request HTTPBody] length])
            out += [request HTTPBody];

        out += @"\r\n";
    }

    out += @"--" + changeSet + @"--\r\n--" + batchBoundary + @"--\r\n";

    return out;
}

// MARK: - Reading

// The boundary parameter of a multipart Content-Type, or nil.
function ODataMultipartBoundary(/* CPString */ contentType)
{
    var parameters = (contentType || @"").split(@";");

    for (var i = 0; i < parameters.length; i++)
    {
        // The whitespace character set's: a space or a tab.
        var p = parameters[i].replace(/^[ \t]+|[ \t]+$/g, @"");

        if (p.toLowerCase().indexOf(@"boundary=") === 0)
        {
            var value = p.substring(9);

            if (value.length >= 2 && value.charAt(0) === @"\"" && value.charAt(value.length - 1) === @"\"")
                value = value.substring(1, value.length - 1);

            return value.length ? value : nil;
        }
    }

    return nil;
}

// Where text is in data, from an index on: -1 when it is not (PORT:
// JavaScript's not found, for NSNotFound).
var OISFind = function(/* CPString */ data, /* CPString */ text, /* int */ from)
{
    if (from >= data.length)
        return -1;

    return data.indexOf(text, from);
};

// Header lines and what follows the blank line after them. CRLF or LF.
var OISSplitHeaders = function(/* CPString */ data, /* @ref */ lines, /* @ref */ body)
{
    var blank = OISFind(data, @"\r\n\r\n", 0),
        skip = 4,
        lf = OISFind(data, @"\n\n", 0);

    if (blank === -1 || (lf !== -1 && lf < blank))
    {
        blank = lf;
        skip = 2;
    }

    var text = blank === -1 ? data : data.substring(0, blank);

    // PORT: a string is its own text; ODataKit's is not when its bytes are
    // not UTF-8.
    if (text == nil)
        return NO;

    text = text.split(@"\r\n").join(@"\n");
    @deref(lines) = text.split(@"\n");

    var start = blank === -1 ? data.length : blank + skip;

    @deref(body) = data.substring(start);

    return YES;
};

var OISHeaderDictionary = function(/* CPArray */ lines)
{
    var headers = [CPMutableDictionary dictionary];

    for (var i = 0; i < lines.length; i++)
    {
        var line = lines[i],
            colon = line.indexOf(@":");

        if (colon === -1)
            continue;

        var name = line.substring(0, colon).replace(/^[ \t]+|[ \t]+$/g, @""),
            value = line.substring(colon + 1).replace(/^[ \t]+|[ \t]+$/g, @"");

        if (name.length)
            [headers setObject:value forKey:name];
    }

    return headers;
};

var OISHeader = function(/* CPDictionary */ headers, /* CPString */ name)
{
    var keys = [headers allKeys],
        wanted = name.toLowerCase();

    for (var i = 0; i < keys.length; i++)
        if (keys[i].toLowerCase() === wanted)
            return [headers objectForKey:keys[i]];

    return nil;
};

// An application/http part: a request line or a status line, headers,
// and a body.
var OISHTTPMessage = function(/* CPString */ data, /* CPString */ contentID)
{
    var lines = nil,
        body = nil;

    if (!OISSplitHeaders(data, @ref(lines), @ref(body)) || !lines.length)
        return nil;

    var part = [[ODataBatchPart alloc] init];

    [part setContentID:contentID];

    var first = lines[0].split(@" ");

    if (lines[0].indexOf(@"HTTP/") === 0)
    {
        if (first.length < 2)
            return nil;

        [part setStatus:parseInt(first[1], 10) || 0];
    }
    else
    {
        if (first.length < 2)
            return nil;

        [part setMethod:first[0]];
        [part setURLString:first[1]];
    }

    [part setHeaders:OISHeaderDictionary(lines.slice(1))];
    [part setBody:body];

    return part;
};

// The same change set in OData 4.01's JSON batch format (JSON Format
// section 19): {"requests": [...]}, one atomicity group, ids 1, 2, ...,
// absolute URLs, JSON bodies as JSON.
//
// PORT: written as text, member by member, so that a body that is JSON
// goes in as its own text: read into JavaScript's values and written
// again, a number the value coder wrote with a CPDecimalNumber's digits
// would come out as the double nearest to it.
function ODataJSONBatchBody(/* CPArray of CPURLRequest */ requests)
{
    var out = [],
        identifier = 1;

    for (var i = 0; i < requests.length; i++)
    {
        var request = requests[i],
            item = [];

        item.push(@"\"id\":" + JSON.stringify(String(identifier++)));
        item.push(@"\"atomicityGroup\":\"g1\"");
        item.push(@"\"method\":" + JSON.stringify([request HTTPMethod] || @"GET"));
        item.push(@"\"url\":" + JSON.stringify([[request URL] absoluteString] || @""));

        var given = [request allHTTPHeaderFields],
            names = given ? [given allKeys] : [],
            headers = [];

        for (var n = 0; n < names.length; n++)
        {
            if (OISBatchCarriesHeader(names[n]))
                headers.push(JSON.stringify(names[n].toLowerCase()) + @":" + JSON.stringify(String([given objectForKey:names[n]])));
        }

        if (headers.length)
            item.push(@"\"headers\":{" + headers.join(@",") + @"}");

        var body = [request HTTPBody];

        if ([body length])
        {
            var isJSON = YES;

            try
            {
                JSON.parse(body);
            }
            catch (exception)
            {
                isJSON = NO;
            }

            item.push(@"\"body\":" + (isJSON ? body : JSON.stringify(body)));
        }

        out.push(@"{" + item.join(@",") + @"}");
    }

    return @"{\"requests\":[" + out.join(@",") + @"]}";
}

// PORT: JSON is JavaScript's own (ODataTransport.j): an object, as against
// an array, a string, a number, null.
var OISIsJSONObject = function(value)
{
    return value != nil && typeof value === "object" && !Array.isArray(value);
};

// The responses of a JSON batch response, in order, as parts: status,
// headers, the body as text (JSON re-serialised), and the request's id as
// the Content-ID. nil if it is not one.
function ODataJSONBatchParts(/* CPString */ body)
{
    var json = nil;

    try
    {
        json = [body length] ? JSON.parse(body) : nil;
    }
    catch (exception)
    {
        json = nil;
    }

    var responses = OISIsJSONObject(json) ? json["responses"] : nil;

    if (!Array.isArray(responses))
        return nil;

    var parts = [];

    for (var i = 0; i < responses.length; i++)
    {
        var response = responses[i];

        if (!OISIsJSONObject(response))
            return nil;

        var part = [[ODataBatchPart alloc] init];

        [part setStatus:parseInt(response["status"], 10) || 0];

        var identifier = response["id"];

        [part setContentID:typeof identifier === "string" ? identifier : (identifier == nil ? nil : String(identifier))];

        var headers = [CPMutableDictionary dictionary],
            given = OISIsJSONObject(response["headers"]) ? response["headers"] : {};

        for (var name in given)
            if (Object.prototype.hasOwnProperty.call(given, name))
                [headers setObject:String(given[name]) forKey:name];

        var content = response["body"],
            data = @"";

        if (typeof content === "string" && (OISHeader(headers, @"Content-Type") || @"").toLowerCase().indexOf(@"application/json") !== 0)
            data = content;
        else if (content != nil)
        {
            // PORT: JSON.stringify() writes a fragment as it is, where
            // ODataKit writes it inside an array and cuts the brackets off.
            data = JSON.stringify(content);

            if (!OISHeader(headers, @"Content-Type"))
                [headers setObject:@"application/json" forKey:@"Content-Type"];
        }

        [part setHeaders:headers];
        [part setBody:data];
        parts.push(part);
    }

    return parts;
}

// One application/http message (a request or a response), as a batch
// part or a status monitor's answer carries it; nil if it is not one.
function ODataHTTPMessage(/* CPString */ data)
{
    return data != nil ? OISHTTPMessage(data, nil) : nil;
}

function ODataHTTPReasonPhrase(/* int */ status)
{
    var phrases = { 200: @"OK", 201: @"Created", 202: @"Accepted", 204: @"No Content", 304: @"Not Modified",
                    400: @"Bad Request", 401: @"Unauthorized", 403: @"Forbidden", 404: @"Not Found",
                    405: @"Method Not Allowed", 406: @"Not Acceptable", 409: @"Conflict", 410: @"Gone",
                    412: @"Precondition Failed", 415: @"Unsupported Media Type", 424: @"Failed Dependency",
                    500: @"Internal Server Error", 501: @"Not Implemented", 504: @"Gateway Timeout" };

    return phrases.hasOwnProperty(status) ? phrases[status] : @"Status";
}

// A response as an application/http message: status line, headers (not
// Content-Length), a blank line, the body.
function ODataHTTPResponseMessage(/* int */ status, /* CPDictionary */ headers, /* CPString */ body)
{
    var out = @"HTTP/1.1 " + status + @" " + ODataHTTPReasonPhrase(status) + @"\r\n",
        names = OISSortedNames(headers);

    for (var i = 0; i < names.length; i++)
    {
        if (names[i].toLowerCase() === @"content-length")
            continue;

        out += names[i] + @": " + [headers objectForKey:names[i]] + @"\r\n";
    }

    out += @"\r\n";

    if ([body length])
        out += body;

    return out;
}

// The HTTP messages in a multipart/mixed body, in order, with any nested
// change set flattened into its members. Requests and responses both.
function ODataBatchParts(/* CPString */ body, /* CPString */ boundary)
{
    var delimiter = @"--" + boundary,
        at = OISFind(body, delimiter, 0);

    if (at === -1)
        return nil;

    var parts = [];

    while (YES)
    {
        var after = at + delimiter.length;

        if (after + 2 <= body.length && body.substring(after, after + 2) === @"--")
            break;  // the closing delimiter

        var eol = OISFind(body, @"\n", after);

        if (eol === -1)
            return nil;

        var start = eol + 1,
            // A part ends at the line break before the next delimiter.
            next = OISFind(body, @"\n" + delimiter, start);

        if (next === -1)
            return nil;

        var end = next;

        if (end > start && body.charAt(end - 1) === @"\r")
            end--;

        var raw = body.substring(start, end),
            lines = nil,
            content = nil;

        if (!OISSplitHeaders(raw, @ref(lines), @ref(content)))
            return nil;

        var mime = OISHeaderDictionary(lines),
            type = OISHeader(mime, @"Content-Type") || @"";

        if (type.toLowerCase().indexOf(@"multipart/mixed") === 0)
        {
            var inner = ODataMultipartBoundary(type),
                members = inner ? ODataBatchParts(content, inner) : nil;

            if (!members)
                return nil;

            for (var i = 0; i < members.length; i++)
            {
                if (![members[i] changeSet])
                    [members[i] setChangeSet:inner];

                parts.push(members[i]);
            }
        }
        else
        {
            var message = OISHTTPMessage(content, OISHeader(mime, @"Content-ID"));

            if (!message)
                return nil;

            parts.push(message);
        }

        at = next + 1;
    }

    return parts;
}
