/*
 * ODataTransportTest.j
 * ODataKit for Cappuccino
 *
 * Port only: ODataKit has no XMLHttpRequest transport.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>

@import "../ODataKit/ODataTransport.j"

/* An XMLHttpRequest that is answered when the test says so. */
var OISLastFakeRequest = nil;

function OISFakeXMLHttpRequest()
{
    this.readyState = 0;
    this.status = 0;
    this.responseText = @"";
    this.sent = {};
    OISLastFakeRequest = this;
}

OISFakeXMLHttpRequest.prototype.open = function(method, url) { this.method = method; this.url = url; };
OISFakeXMLHttpRequest.prototype.setRequestHeader = function(name, value) { this.sent[name] = value; };
OISFakeXMLHttpRequest.prototype.getAllResponseHeaders = function() { return @"Content-Type: application/json\r\n"; };
OISFakeXMLHttpRequest.prototype.send = function(body) { this.body = body; };
OISFakeXMLHttpRequest.prototype.answer = function(status, text)
{
    this.readyState = 4;
    this.status = status;
    this.responseText = text;
    this.onreadystatechange();
};

@implementation ODataTransportTest : OJTestCase
{
    ODataExchange _finished;
    BOOL          _performed;
}

/* What an exchange's target does with an answer: leaves work on the run
   loop, as a context does its pending changes and a view its layout. */
- (void)exchangeDidFinish:(ODataExchange)exchange
{
    _finished = exchange;
    [[CPRunLoop currentRunLoop] performSelector:@selector(performedOnTheRunLoop) target:self argument:nil order:0 modes:[CPDefaultRunLoopMode]];
}

- (void)performedOnTheRunLoop
{
    _performed = YES;
}

// An answer comes from the network, not from an event of the user's: no
// one else turns the run loop for it. What its target leaves there is
// done before the answer's callback returns, not at the user's next click.
- (void)testAnAnswerTurnsTheRunLoop
{
    var real = XMLHttpRequest;

    XMLHttpRequest = OISFakeXMLHttpRequest;

    try
    {
        var request = [CPURLRequest requestWithURL:[CPURL URLWithString:@"http://services.example/odata/Products"]],
            exchange = [[ODataExchange alloc] initWithRequest:request target:self action:@selector(exchangeDidFinish:)];

        _finished = nil;
        _performed = NO;
        [[[ODataXHRTransport alloc] init] startExchange:exchange];

        [self assertTrue:_finished == nil message:@"not answered yet"];
        OISLastFakeRequest.answer(200, @"{\"value\":[]}");

        [self assertTrue:_finished === exchange message:@"the target is told"];
        [self assert:200 equals:[[exchange URLResponse] statusCode]];
        [self assertTrue:_performed message:@"the run loop was turned"];
    }
    finally
    {
        XMLHttpRequest = real;
    }
}

// A browser leaves these out of a request and writes an error in its
// console for each: the transport does not set them there.
- (void)testBrowserKeepsItsOwnHeaders
{
    [self assertTrue:[ODataXHRTransport browserKeepsHeader:@"User-Agent"]];
    [self assertTrue:[ODataXHRTransport browserKeepsHeader:@"cookie"]];
    [self assertTrue:[ODataXHRTransport browserKeepsHeader:@"Content-Length"]];
    [self assertTrue:[ODataXHRTransport browserKeepsHeader:@"Sec-Fetch-Mode"]];
    [self assertTrue:[ODataXHRTransport browserKeepsHeader:@"Proxy-Authorization"]];
}

- (void)testBrowserSendsWhatODataNeeds
{
    var names = [@"Accept", @"Content-Type", @"OData-Version", @"OData-MaxVersion", @"If-Match", @"If-None-Match",
                 @"Prefer", @"Authorization", @"Content-ID", @"Repeatability-Request-ID"];

    for (var index = 0; index < names.length; index++)
        [self assertFalse:[ODataXHRTransport browserKeepsHeader:names[index]] message:names[index]];
}

// Under Node the transport's XMLHttpRequest is a package's, which sends
// every header: the tests and Scripts/live-check.sh run there.
- (void)testNodeIsNoBrowser
{
    [self assertFalse:[ODataXHRTransport isInBrowser]];
}

@end
