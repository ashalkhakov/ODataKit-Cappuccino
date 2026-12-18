/*
 * ODataSignedTransportTest.j
 * ODataKit for Cappuccino
 *
 * The signed transport over a service the test answers for. Not a
 * translation: ODataSignedTransport is the port's (docs/DESIGN.md).
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>

@import "../ODataKit/ODataSignedTransport.j"

// A service that is whatever the test says: each request kept, and
// answered by the function, [status, body], or nil for no answer at all
// (the transport's error).
@implementation OISSignedTestService : CPObject
{
    CPArray  _requests @accessors(property=requests);
    Function _answer   @accessors(property=answer);
}

- (void)startExchange:(ODataExchange)exchange
{
    if (!_requests)
        _requests = [];

    _requests.push([exchange request]);

    var answer = _answer([exchange request], _requests.length);

    if (!answer)
        [exchange setError:[CPError errorWithDomain:@"OISSignedTestService" code:1 userInfo:@{ CPLocalizedDescriptionKey: @"The connection was lost" }]];
    else
    {
        [exchange setData:answer[1]];
        [exchange setURLResponse:[[ODataURLResponse alloc] initWithURL:[[exchange request] URL] statusCode:answer[0] HTTPVersion:@"HTTP/1.1"
                                                          headerFields:@{ @"Content-Type": @"application/json" }]];
    }

    [exchange finish];
}

- (CPString)authorizationOf:(int)index
{
    return [_requests[index] valueForHTTPHeaderField:@"Authorization"];
}

@end

// Gives the token it holds, a fresh one when asked to refresh; keeps what
// it was asked.
@implementation OISSignedTestProvider : CPObject
{
    CPString _token      @accessors(property=token);
    CPString _freshToken @accessors(property=freshToken);
    CPArray  _asked      @accessors(property=asked);
}

- (CPString)accessTokenForAuthorization:(id)authorization refresh:(BOOL)refresh
{
    if (!_asked)
        _asked = [];

    _asked.push(!!refresh);

    return refresh ? _freshToken : _token;
}

@end

var OISRefusal = @"{\"error\":{\"code\":\"401\",\"message\":\"Sign in.\"}}";

@implementation ODataSignedTransportTest : OJTestCase
{
    OISSignedTestService  _service;
    OISSignedTestProvider _provider;
    ODataSignedTransport  _transport;
    CPArray               _finished;
}

- (void)setUp
{
    var root = [CPURL URLWithString:@"https://odata.test/svc/"],
        options = @{ ODataIncrementalStoreCredentialProviderOption: [[OISSignedTestProvider alloc] init] };

    _service = [[OISSignedTestService alloc] init];
    _provider = [options objectForKey:ODataIncrementalStoreCredentialProviderOption];
    _transport = [[ODataSignedTransport alloc] initWithConfiguration:[[ODataConfiguration alloc] initWithURL:root options:options]
                                                           transport:_service];
    _finished = [];

    [_provider setToken:@"stale"];
    [_provider setFreshToken:@"fresh"];
}

- (void)exchangeDidFinish:(ODataExchange)exchange
{
    _finished.push(exchange);
}

// A request of the caller's own, as ORMFormService sends one.
- (ODataExchange)send:(CPString)path
{
    var request = [CPURLRequest requestWithURL:[CPURL URLWithString:@"https://odata.test/svc/" + path]],
        exchange = [[ODataExchange alloc] initWithRequest:request target:self action:@selector(exchangeDidFinish:)];

    [exchange setContext:@"mine"];
    [_transport startExchange:exchange];

    return exchange;
}

- (void)testARefusedRequestIsSentAgainWithAFreshToken
{
    [_service setAnswer:function(request)
    {
        return [request valueForHTTPHeaderField:@"Authorization"] === @"Bearer fresh" ? [200, @"{\"ok\":true}"] : [401, OISRefusal];
    }];

    // Nothing to sign with yet: sent bare; refused, the provider is asked
    // for a token, refused too, and that refusal is the answer.
    var exchange = [self send:@"Items"];

    [self assert:2 equals:[_service requests].length];
    [self assertNull:[_service authorizationOf:0]];
    [self assert:@"Bearer stale" equals:[_service authorizationOf:1]];
    [self assert:[exchange] equals:_finished message:@"the caller's exchange, finished once"];
    [self assert:401 equals:[[exchange URLResponse] statusCode]];
    [self assert:OISRefusal equals:[exchange data] message:@"a refusal's body, as it came"];
    [self assertNull:[exchange error]];

    // The token it gave is refused: once more, with a fresh one.
    [_service setRequests:[]];
    exchange = [self send:@"Items"];
    [self assert:[@"Bearer stale", @"Bearer fresh"] equals:[[_service authorizationOf:0], [_service authorizationOf:1]]];
    [self assert:200 equals:[[exchange URLResponse] statusCode]];
    [self assert:@"{\"ok\":true}" equals:[exchange data]];
    [self assert:@"mine" equals:[exchange context]];
    [self assert:[NO, YES] equals:[_provider asked]];

    // The fresh token from then on.
    [_service setRequests:[]];
    [self send:@"Items"];
    [self assert:1 equals:[_service requests].length];
    [self assert:@"Bearer fresh" equals:[_service authorizationOf:0]];
}

- (void)testARefusalWithNoFreshTokenStands
{
    [_service setAnswer:function(request)
    {
        return [401, OISRefusal];
    }];
    [_provider setFreshToken:nil];
    [self send:@"Items"];
    [_service setRequests:[]];

    // The token it gave is refused, and the provider has none fresher:
    // sent once, refused.
    var exchange = [self send:@"Items"];

    [self assert:1 equals:[_service requests].length];
    [self assert:401 equals:[[exchange URLResponse] statusCode]];
}

- (void)testOtherAnswersComeBackAsTheyCame
{
    [_service setAnswer:function(request, count)
    {
        return count == 1 ? [403, @"{\"error\":{\"code\":\"Forbidden\"}}"] : nil;
    }];

    var forbidden = [self send:@"Items"];

    [self assert:1 equals:[_service requests].length message:@"not sent again"];
    [self assert:403 equals:[[forbidden URLResponse] statusCode]];
    [self assert:@"{\"error\":{\"code\":\"Forbidden\"}}" equals:[forbidden data]];

    var lost = [self send:@"Items"];

    [self assert:2 equals:[_service requests].length];
    [self assert:@"The connection was lost" equals:[[lost error] localizedDescription]];
    [self assertNull:[lost URLResponse]];
}

- (void)testTheCallersRequestIsSignedAfreshAndLeftAsItIs
{
    [_service setAnswer:function(request)
    {
        return [request valueForHTTPHeaderField:@"Authorization"] === @"Bearer fresh" ? [200, @"{}"] : [401, OISRefusal];
    }];
    [self send:@"Items"];
    [self send:@"Items"];
    [_service setRequests:[]];

    var request = [CPURLRequest requestWithURL:[CPURL URLWithString:@"https://odata.test/svc/Items"]],
        exchange = [[ODataExchange alloc] initWithRequest:request target:self action:@selector(exchangeDidFinish:)];

    [request setValue:@"Bearer someone-else" forHTTPHeaderField:@"Authorization"];
    [_transport startExchange:exchange];

    [self assert:@"Bearer fresh" equals:[_service authorizationOf:0]];
    [self assert:@"Bearer someone-else" equals:[request valueForHTTPHeaderField:@"Authorization"]];
    [self assert:200 equals:[[exchange URLResponse] statusCode]];
}

- (void)testASignInsTransportSendsOnTheDefaultTransport
{
    var signIn = [[OISSignedTestProvider alloc] init],
        transport = [[ODataSignedTransport alloc] initWithServiceRoot:[CPURL URLWithString:@"https://odata.test/svc"] signIn:signIn];

    [self assert:signIn same:[[transport configuration] provider]];
    [self assert:@"https://odata.test/svc/" equals:[[[transport configuration] serviceRoot] absoluteString]];
    [self assertNull:[transport transport]];
}

@end
