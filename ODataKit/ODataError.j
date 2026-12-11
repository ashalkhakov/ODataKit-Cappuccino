/*
 * ODataError.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataKit/ODataError.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

@import <Foundation/Foundation.j>

ODataIncrementalStoreErrorDomain = @"org.gnu.ois.ODataIncrementalStore";

// ODataIncrementalStoreErrorCode
ODataIncrementalStoreErrorMissingServiceURL = 1;
ODataIncrementalStoreErrorUnsupportedRequest = 2;
ODataIncrementalStoreErrorUnsupportedPredicate = 3;
ODataIncrementalStoreErrorUnsupportedExpression = 4;
ODataIncrementalStoreErrorDecoding = 5;
ODataIncrementalStoreErrorMissingEntitySet = 6;
ODataIncrementalStoreErrorMissingKey = 7;
ODataIncrementalStoreErrorTransport = 8;
ODataIncrementalStoreErrorModelMismatch = 9;
ODataIncrementalStoreErrorSyntax = 10;               // OData URL syntax that does not parse (ODataExpression.j)
ODataIncrementalStoreErrorNotAllowedByService = 11;  // what the service's Capabilities say it does not do
ODataIncrementalStoreErrorNoStream = 12;             // an object with no such stream, or a stream with nothing in it
ODataIncrementalStoreErrorInvalidName = 13;          // a name a builder writes as it is, not one OData allows there (ODataExpression.j)
ODataIncrementalStoreErrorHTTP = 1000;
ODataIncrementalStoreErrorOptimisticLocking = 1570;

// A service's error: the code is the HTTP status to answer with, and the
// userInfo carries the message and, optionally, ODataErrorCodeKey,
// ODataErrorTargetKey and ODataErrorDetailsKey, as the client reads them
// back. ODataService answers any other error a handler gives it with 500.
ODataServiceErrorDomain = @"org.gnu.ois.ODataService";

// What a service said about a failed request (JSON Format section 21,
// Part 1 section 9.4), in the userInfo of an ODataIncrementalStoreErrorHTTP
// + status error. Its message is the error's localizedDescription.
ODataErrorHTTPStatusKey = @"ODataErrorHTTPStatus";      // a number
ODataErrorCodeKey = @"ODataErrorCode";                  // the service's error code
ODataErrorTargetKey = @"ODataErrorTarget";              // the property or entity it concerns
ODataErrorDetailsKey = @"ODataErrorDetails";            // CPArray of { code, message, target }
ODataErrorResponseBodyKey = @"ODataErrorResponseBody";  // the body, as text
// The OAuth scopes a 401 or 403 says the request needs (CPArray): those of
// the WWW-Authenticate challenge's scope (RFC 6750 section 3), as a client
// reads them back; in a service's error, answered with that challenge,
// error="insufficient_scope" for a 403. The message says whether one of
// them is enough or all are needed.
ODataErrorScopesKey = @"ODataErrorScopes";

var OISString = function(value)
{
    return [value isKindOfClass:[CPString class]] && [value length] ? value : nil;
};

// The text of the first <m:NAME> (or <NAME>) element, for the XML error a
// service sends when XML was asked for, as $metadata is.
var OISXMLElement = function(/* CPString */ xml, /* CPString */ name)
{
    var opens = [@"<m:" + name + @">", @"<" + name + @">"];

    for (var i = 0; i < opens.length; i++)
    {
        var start = xml.indexOf(opens[i]);

        if (start < 0)
            continue;

        var from = start + opens[i].length,
            end = xml.indexOf(@"</", from);

        if (end >= 0)
            return OISString(xml.substring(from, end));
    }

    return nil;
};

// CAPPUCCINO: CPHTTPURLResponse has no +localizedStringForStatusCode:.
// What Foundation answers for the statuses a service sends, and for any
// other, what it answers for the status's class.
var OISLocalizedStringForStatusCode = function(/* int */ status)
{
    var strings = {
            200: @"no error", 201: @"created", 202: @"accepted", 204: @"no content",
            301: @"moved permanently", 302: @"found", 303: @"see other", 304: @"not modified",
            307: @"temporary redirect", 308: @"permanent redirect",
            400: @"bad request", 401: @"unauthorized", 402: @"payment required", 403: @"forbidden",
            404: @"not found", 405: @"method not allowed", 406: @"unacceptable",
            407: @"proxy authentication required", 408: @"request timed out", 409: @"conflict",
            410: @"no longer exists", 411: @"length required", 412: @"precondition failed",
            413: @"request too large", 414: @"requested URL too long", 415: @"unsupported media type",
            416: @"requested range not satisfiable", 417: @"expectation failed",
            428: @"precondition required", 429: @"too many requests",
            500: @"internal server error", 501: @"unimplemented", 502: @"bad gateway",
            503: @"service unavailable", 504: @"gateway timed out", 505: @"unsupported version"
        },
        string = strings[status];

    if (string)
        return string;

    if (status >= 500)
        return @"server error";

    if (status >= 400)
        return @"client error";

    if (status >= 300)
        return @"redirected";

    if (status >= 200)
        return @"success";

    return @"informational";
};

/* The body is a CPData, or the text a CPURLConnection gave: both read.
   Its JSON is read as JavaScript's own objects here, which is all the
   error's members need. */
function OISHTTPError(/* ODataIncrementalStoreErrorCode */ code, /* int */ status, /* CPURL */ url, /* CPData */ body)
{
    var info = [CPMutableDictionary dictionary];

    [info setObject:status forKey:ODataErrorHTTPStatusKey];

    if (url)
        [info setObject:url forKey:CPURLErrorFailingURLErrorKey];

    var text = [body length] ? ([body isKindOfClass:[CPString class]] ? body : [body rawString]) : nil;

    if (text)
        [info setObject:text forKey:ODataErrorResponseBodyKey];

    var message = nil,
        json = nil;

    if (text)
    {
        try
        {
            json = JSON.parse(text);
        }
        catch (e)
        {
            json = nil;
        }
    }

    var isObject = function(value)
    {
        return value !== null && value !== undefined && typeof value === "object" && !Array.isArray(value);
    };

    var error = isObject(json) ? json["error"] : nil;

    if (isObject(error))
    {
        message = OISString(error["message"]);

        if (OISString(error["code"]))
            [info setObject:error["code"] forKey:ODataErrorCodeKey];

        if (OISString(error["target"]))
            [info setObject:error["target"] forKey:ODataErrorTargetKey];

        var details = [CPMutableArray array],
            given = Array.isArray(error["details"]) ? error["details"] : [],
            keys = [@"code", @"message", @"target"];

        for (var i = 0; i < given.length; i++)
        {
            var detail = given[i];

            if (!isObject(detail))
                continue;

            var d = [CPMutableDictionary dictionary];

            for (var k = 0; k < keys.length; k++)
            {
                if (OISString(detail[keys[k]]))
                    [d setObject:detail[keys[k]] forKey:keys[k]];
            }

            if ([d count])
                [details addObject:d];
        }

        if ([details count])
            [info setObject:details forKey:ODataErrorDetailsKey];
    }
    else if (text && text.indexOf(@"error") >= 0 && [text hasPrefix:@"<"])
    {
        message = OISXMLElement(text, @"message");

        if (OISXMLElement(text, @"code"))
            [info setObject:OISXMLElement(text, @"code") forKey:ODataErrorCodeKey];
    }

    if (!message)
    {
        message = [text length] && [text length] <= 300 && ![text hasPrefix:@"<"]
            ? text : OISLocalizedStringForStatusCode(status);
    }

    [info setObject:message forKey:CPLocalizedDescriptionKey];
    [info setObject:@"HTTP " + status + @" at " + ([url absoluteString] || @"?") forKey:CPLocalizedFailureReasonErrorKey];

    return [CPError errorWithDomain:ODataIncrementalStoreErrorDomain code:code userInfo:info];
}

// A challenge's auth-params, by lowercased name: name="value" (\" escapes)
// or name=token, after the scheme.
var OISChallengeParameters = function(/* CPString */ challenge)
{
    var parameters = [CPMutableDictionary dictionary],
        scanner = [CPScanner scannerWithString:challenge];

    [scanner setCharactersToBeSkipped:nil];

    var space = [CPCharacterSet whitespaceCharacterSet],
        nameEnd = [CPCharacterSet characterSetWithCharactersInString:@"=, \t"];

    // The scheme, Bearer.
    [scanner scanUpToCharactersFromSet:space];

    while (![scanner isAtEnd])
    {
        [scanner scanCharactersFromSet:[CPCharacterSet characterSetWithCharactersInString:@", \t"]];

        var name = [scanner scanUpToCharactersFromSet:nameEnd];

        if (name === nil)
            break;

        [scanner scanCharactersFromSet:space];

        if ([scanner scanString:@"="] === nil)
            continue;

        [scanner scanCharactersFromSet:space];

        var value = @"";

        if ([scanner scanString:@"\""] !== nil)
        {
            while (![scanner isAtEnd])
            {
                var run = [scanner scanUpToCharactersFromSet:[CPCharacterSet characterSetWithCharactersInString:@"\"\\"]];

                if (run !== nil)
                    value += run;

                if ([scanner scanString:@"\""] !== nil)
                    break;

                if ([scanner scanString:@"\\"] !== nil && ![scanner isAtEnd])
                {
                    value += challenge.charAt([scanner scanLocation]);
                    [scanner setScanLocation:[scanner scanLocation] + 1];
                }
            }
        }
        else
        {
            var token = [scanner scanUpToCharactersFromSet:[CPCharacterSet characterSetWithCharactersInString:@", \t"]];

            if (token !== nil)
                value += token;
        }

        [parameters setObject:value forKey:[name lowercaseString]];
    }

    return parameters;
};

// The error of a 401 or 403 with what its WWW-Authenticate challenge says:
// the scopes it names (ODataErrorScopesKey), and for insufficient_scope a
// recovery suggestion naming them. Any other error, or no challenge: the
// error as it is.
function OISHTTPErrorWithChallenge(/* CPError */ error, /* CPString */ challenge)
{
    var status = [[error userInfo] objectForKey:ODataErrorHTTPStatusKey];

    if ((status != 401 && status != 403) || ![challenge length])
        return error;

    var parameters = OISChallengeParameters(challenge),
        scopes = [CPMutableArray array],
        // The whitespace character set's: a space or a tab.
        named = ([parameters objectForKey:@"scope"] || @"").split(/[ \t]/);

    for (var i = 0; i < named.length; i++)
    {
        if (named[i].length)
            [scopes addObject:named[i]];
    }

    var insufficient = [parameters objectForKey:@"error"] === @"insufficient_scope";

    if (![scopes count] && !insufficient)
        return error;

    var info = [CPMutableDictionary dictionaryWithDictionary:[error userInfo]];

    if ([scopes count])
        [info setObject:scopes forKey:ODataErrorScopesKey];

    if (insufficient)
    {
        [info setObject:([scopes count]
                ? @"The access token's scopes do not allow this: sign in again, asking the identity " +
                  @"provider for the scopes the service names (" + [scopes componentsJoinedByString:@", "] + @")"
                : @"The access token's scopes do not allow this: sign in again, asking the identity provider for more")
                 forKey:CPLocalizedRecoverySuggestionErrorKey];
    }

    return [CPError errorWithDomain:[error domain] code:[error code] userInfo:info];
}

function OISError(/* ODataIncrementalStoreErrorCode */ code, /* CPString */ message)
{
    return [CPError errorWithDomain:ODataIncrementalStoreErrorDomain
                               code:code
                           userInfo:@{ CPLocalizedDescriptionKey: message || @"" }];
}

function ODataServiceErrorWithTarget(/* int */ status, /* CPString */ message, /* CPString */ target)
{
    var info = [CPMutableDictionary dictionary];

    [info setObject:message || OISLocalizedStringForStatusCode(status) forKey:CPLocalizedDescriptionKey];

    if (target)
        [info setObject:target forKey:ODataErrorTargetKey];

    return [CPError errorWithDomain:ODataServiceErrorDomain code:status userInfo:info];
}

function ODataServiceError(/* int */ status, /* CPString */ message)
{
    return ODataServiceErrorWithTarget(status, message, nil);
}
