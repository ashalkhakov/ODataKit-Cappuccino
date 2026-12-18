/*
 * ODataSignedTransport.j
 * ODataKit for Cappuccino
 *
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// PORT: no file of ODataKit's. A transport whose requests carry a
// configuration's credentials, for what sends its own requests rather than
// through the store or the client (ORMKit's ORMFormService, a page's own
// exchanges): each request is signed as the client signs its own
// (-[ODataConfiguration signRequest:]), and one refused (401) is sent once
// more with a fresh token from the credential provider, as the client does.
// Any other answer, a refusal's body too, goes back as it came, for its
// sender to read. It is a transport like any (-startExchange:), and sends
// on the one it is given, ODataDefaultTransport() where none is.
//
//   var transport = [[ODataSignedTransport alloc] initWithServiceRoot:root signIn:signIn];
//   var forms = [[ORMFormService alloc] initWithServiceRoot:root model:model transport:transport];

@import <Foundation/Foundation.j>

@import "ODataTransport.j"
@import "ODataConfiguration.j"

@implementation ODataSignedTransport : CPObject
{
    ODataConfiguration _configuration @accessors(readonly, getter=configuration);
    id                 _transport     @accessors(readonly, getter=transport);
}

// Signs with the configuration's credentials and sends on transport (nil:
// ODataDefaultTransport(), asked at each request).
- (id)initWithConfiguration:(ODataConfiguration)configuration transport:(id)transport
{
    if (self = [super init])
    {
        _configuration = configuration;
        _transport = transport;
    }

    return self;
}

// Signs with the sign-in's tokens (or any credential provider's), on the
// browser's transport.
- (id)initWithServiceRoot:(CPURL)serviceRoot signIn:(id)signIn
{
    var options = [CPDictionary dictionaryWithObject:signIn forKey:ODataIncrementalStoreCredentialProviderOption];

    return [self initWithConfiguration:[[ODataConfiguration alloc] initWithURL:serviceRoot options:options] transport:nil];
}

- (void)startExchange:(ODataExchange)exchange
{
    [self send:exchange refreshed:NO];
}

// The exchange's request, signed afresh (an Authorization it carries is
// replaced), on the transport; the exchange's own request is left as it
// is. Its answer comes to -wireDidFinish:.
- (void)send:(ODataExchange)exchange refreshed:(BOOL)refreshed
{
    var request = [[exchange request] copy],
        transport = _transport || ODataDefaultTransport();

    [request setValue:nil forHTTPHeaderField:@"Authorization"];
    [_configuration signRequest:request];

    var wire = [[ODataExchange alloc] initWithRequest:request target:self action:@selector(wireDidFinish:)];

    [wire setContext:{ exchange: exchange, refreshed: refreshed }];
    [transport startExchange:wire];
}

// Refused, the first time, and the provider has a fresh token: sent once
// more. Else the answer is the exchange's.
- (void)wireDidFinish:(ODataExchange)wire
{
    var context = [wire context],
        exchange = context.exchange,
        response = [wire URLResponse],
        refused = ![wire error] && [response respondsToSelector:@selector(statusCode)] && [response statusCode] == 401;

    if (refused && !context.refreshed && [_configuration refreshCredentials])
        return [self send:exchange refreshed:YES];

    [exchange setURLResponse:response];
    [exchange setData:[wire data]];
    [exchange setError:[wire error]];
    [exchange finish];
}

@end
