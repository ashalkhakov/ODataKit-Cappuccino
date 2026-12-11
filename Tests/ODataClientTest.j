/*
 * ODataClientTest.j
 * ODataKit for Cappuccino
 *
 * The asynchronous client over the snapshot transport. Not a translation:
 * ODataKit tests its client through the store, which waits.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>

@import "../ODataKit/ODataClient.j"
@import "../ODataKit/ODataError.j"
@import "ODataSnapshotTransport.j"

@implementation ODataClientTest : OJTestCase
{
    ODataSnapshotTransport _transport;
    ODataClient            _client;
    CPArray                _finished;
}

- (void)setUp
{
    var root = [CPURL URLWithString:@"https://odata.test/V4/Northwind.svc"],
        error = nil;

    _transport = [[ODataSnapshotTransport alloc] initWithDirectory:ODataSnapshotDirectory() serviceRoot:root error:@ref(error)];
    [self assertNotNull:_transport message:[error localizedDescription]];

    _client = [[ODataClient alloc] initWithConfiguration:[[ODataConfiguration alloc] initWithURL:root options:nil]];
    [_client setTransport:_transport];
    _finished = [];
}

- (void)exchangeDidFinish:(ODataExchange)exchange
{
    _finished.push(exchange);
}

- (CPURL)URL:(CPString)rest
{
    return [CPURL URLWithString:[[[_client configuration] serviceRoot] absoluteString] + rest];
}

- (CPURL)productURL
{
    return [self URL:@"Products(4)?$select=Discontinued,ProductID,ProductName,UnitPrice&$expand=Category($select=CategoryID)"];
}

- (void)testTheServiceRootEndsInASlash
{
    [self assert:@"https://odata.test/V4/Northwind.svc/" equals:[[[_client configuration] serviceRoot] absoluteString]];
}

- (void)testAGetIsAnsweredOnceDelivered
{
    var request = [CPURLRequest requestWithURL:[self productURL]],
        exchange = [_client sendRequest:request target:self action:@selector(exchangeDidFinish:)];

    [exchange setContext:@"mine"];

    // Nothing has come back when the request has only been sent.
    [self assertFalse:[exchange isFinished]];
    [self assert:0 equals:_finished.length];
    [self assertNull:[exchange response]];

    [self assert:1 equals:[_transport deliver]];
    [self assert:0 equals:[_transport deliver]];

    [self assertTrue:[exchange isFinished]];
    [self assert:1 equals:_finished.length];
    [self assertTrue:_finished[0] === exchange];
    [self assert:@"mine" equals:[exchange context]];
    [self assertNull:[exchange error]];
    [self assert:[@"product-by-key.json"] equals:[_transport hits]];
    [self assert:[] equals:[_transport refusals]];

    var response = [exchange response],
        error = nil,
        json = [response JSONWithError:@ref(error)];

    [self assert:200 equals:[response status]];
    [self assert:@"W/\"1\"" equals:[response etag]];
    [self assert:@"4.0" equals:[response valueForHeader:@"odata-version"]];
    [self assertNull:error];
    // JSON is JavaScript's own.
    [self assertFalse:!!json.isa];
    [self assert:4 equals:json["ProductID"]];
    [self assert:@"Chef Anton's Cajun Seasoning" equals:json["ProductName"]];
    [self assert:2 equals:json["Category"]["CategoryID"]];
    [self assert:200 equals:[[exchange URLResponse] statusCode]];
    [self assertTrue:[exchange data].length > 0];

    // The request went out with the configuration's headers; the caller's
    // own request was left as it was.
    [self assert:@"4.01" equals:[[exchange request] valueForHTTPHeaderField:@"OData-MaxVersion"]];
    [self assert:@"application/json;odata.metadata=minimal;IEEE754Compatible=true" equals:[[exchange request] valueForHTTPHeaderField:@"Accept"]];
    [self assertNull:[request valueForHTTPHeaderField:@"OData-MaxVersion"]];
}

- (void)testATransportThatDeliversAtOnceFinishesWhileSending
{
    [_transport setDeliversAtOnce:YES];

    var exchange = [_client sendRequest:[CPURLRequest requestWithURL:[self productURL]] target:self action:@selector(exchangeDidFinish:)];

    [self assertTrue:[exchange isFinished]];
    [self assert:1 equals:_finished.length];
    [self assert:200 equals:[[exchange response] status]];
    [self assert:0 equals:[_transport deliver]];
}

- (void)testA41PayloadsControlInformationIsSpelledWithItsPrefix
{
    var response = [[ODataHTTPResponse alloc] init];

    [response setHeaders:@{ @"OData-Version": @"4.01" }];
    [response setData:@"{\"@context\":\"c\",\"value\":[{\"@etag\":\"e\",\"Orders@count\":2,\"Name@Some.Note\":\"n\"}]}"];

    var json = [response JSONWithError:nil];

    [self assert:@"c" equals:json["@odata.context"]];
    [self assertTrue:Array.isArray(json["value"])];
    [self assert:@"e" equals:json["value"][0]["@odata.etag"]];
    [self assert:2 equals:json["value"][0]["Orders@odata.count"]];
    [self assert:@"n" equals:json["value"][0]["Name@Some.Note"]];

    // A payload that says it is 4.0 is taken as it is.
    [response setHeaders:@{ @"odata-version": @"4.0" }];
    [self assert:@"c" equals:[response JSONWithError:nil]["@context"]];

    var error = nil;

    [response setData:@"<html>"];
    [self assertNull:[response JSONWithError:@ref(error)]];
    [self assertNotNull:error];
}

- (void)testARequestTheServiceWouldRefuseIsARefusal
{
    // XML asked of a resource that is JSON: 406, as a service answers.
    var request = [CPURLRequest requestWithURL:[self productURL]];

    [request setValue:@"application/xml" forHTTPHeaderField:@"Accept"];

    var exchange = [_client sendRequest:request target:self action:@selector(exchangeDidFinish:)];

    [_transport deliver];

    [self assert:1 equals:_finished.length];
    [self assert:[] equals:[_transport hits]];
    [self assert:[@"Accept application/xml does not admit application/json"] equals:[_transport refusals]];
    [self assertNull:[exchange response]];
    [self assert:ODataIncrementalStoreErrorDomain equals:[[exchange error] domain]];
    [self assert:ODataIncrementalStoreErrorHTTP + 406 equals:[[exchange error] code]];
    [self assert:406 equals:[[[exchange error] userInfo] objectForKey:ODataErrorHTTPStatusKey]];
}

- (void)testARequestSentWithoutTheClientIsRefusedForItsHeaders
{
    // Straight to the transport, with no version headers.
    var wire = [[ODataExchange alloc] initWithRequest:[CPURLRequest requestWithURL:[self productURL]] target:self action:@selector(exchangeDidFinish:)];

    [_transport startExchange:wire];
    [self assert:1 equals:[_transport deliver]];
    [self assert:400 equals:[[wire URLResponse] statusCode]];
    [self assert:[@"OData-MaxVersion is required (Part 1 section 13.3)"] equals:[_transport refusals]];
}

- (void)testARecordedErrorResponseIsTheExchangesError
{
    var url = [self URL:@"Products?$select=Discontinued,ProductID,ProductName,UnitPrice&$filter=UnitPrice%20gt%205000&$expand=Category($select=CategoryID)"],
        exchange = [_client sendRequest:[CPURLRequest requestWithURL:url] target:self action:@selector(exchangeDidFinish:)];

    [_transport deliver];

    var error = [exchange error];

    [self assert:[@"products-service-error.json"] equals:[_transport hits]];
    [self assertTrue:[exchange isFinished]];
    [self assertNull:[exchange response]];
    [self assert:ODataIncrementalStoreErrorDomain equals:[error domain]];
    [self assert:ODataIncrementalStoreErrorHTTP + 400 equals:[error code]];
    [self assert:@"The filter is not valid." equals:[error localizedDescription]];
    [self assert:400 equals:[[error userInfo] objectForKey:ODataErrorHTTPStatusKey]];
    [self assert:@"InvalidFilter" equals:[[error userInfo] objectForKey:ODataErrorCodeKey]];
    [self assert:@"$filter" equals:[[error userInfo] objectForKey:ODataErrorTargetKey]];
    // What came over the wire is there to be read all the same.
    [self assert:400 equals:[[exchange URLResponse] statusCode]];
}

- (void)testARequestWithNoSnapshotIsATransportError
{
    var exchange = [_client sendRequest:[CPURLRequest requestWithURL:[self URL:@"Nothing(1)"]] target:self action:@selector(exchangeDidFinish:)];

    [_transport deliver];

    [self assertNull:[exchange response]];
    [self assert:ODataIncrementalStoreErrorTransport equals:[[exchange error] code]];
    [self assert:@"No snapshot for GET https://odata.test/V4/Northwind.svc/Nothing(1)" equals:[[exchange error] localizedDescription]];
}

- (void)testAnETagIsSentAsIfMatch
{
    var error = nil,
        request = [_client requestWithMethod:@"PATCH" URL:[self URL:@"Products(4)"] body:{ "UnitPrice": "23" } etag:@"W/\"1\"" error:@ref(error)];

    [self assertNull:error];
    [self assert:@"PATCH" equals:[request HTTPMethod]];
    [self assert:@"W/\"1\"" equals:[request valueForHTTPHeaderField:@"If-Match"]];
    [self assert:@"{\"UnitPrice\":\"23\"}" equals:[request HTTPBody]];
    [self assert:@"return=representation" equals:[request valueForHTTPHeaderField:@"Prefer"]];
    [self assert:@"application/json;odata.metadata=minimal;IEEE754Compatible=true" equals:[request valueForHTTPHeaderField:@"Content-Type"]];
    [self assert:@"4.0" equals:[request valueForHTTPHeaderField:@"OData-Version"]];

    // The service has it recorded with that If-Match: 204 and a new ETag.
    var exchange = [_client sendRequest:request target:self action:@selector(exchangeDidFinish:)];

    [_transport deliver];
    [self assertNull:[exchange error] message:[[exchange error] localizedDescription]];
    [self assert:[@"product-patch.json"] equals:[_transport hits]];
    [self assert:204 equals:[[exchange response] status]];
    [self assert:@"W/\"2\"" equals:[[exchange response] etag]];
    [self assert:@"" equals:[[exchange response] data]];

    // No ETag, no If-Match; and no entity asked back of a $ref or a DELETE.
    var plain = [_client requestWithMethod:@"DELETE" URL:[self URL:@"Products(4)"] body:nil etag:nil error:nil];

    [self assertNull:[plain valueForHTTPHeaderField:@"If-Match"]];
    [self assertNull:[plain valueForHTTPHeaderField:@"Prefer"]];
    [self assert:@"" equals:[plain HTTPBody]];

    var ref = [_client requestWithMethod:@"POST" URL:[self URL:@"Products(4)/Suppliers/$ref"] body:{ "@odata.id": "Suppliers(1)" } etag:nil error:nil];

    [self assertNull:[ref valueForHTTPHeaderField:@"Prefer"]];
}

- (void)testAStaleETagIsAnOptimisticLockingError
{
    var request = [_client requestWithMethod:@"PATCH" URL:[self URL:@"Products(4)"] body:{ "UnitPrice": 1 } etag:@"W/\"stale\"" error:nil],
        exchange = [_client sendRequest:request target:self action:@selector(exchangeDidFinish:)];

    [_transport deliver];

    [self assert:[@"product-precondition.json"] equals:[_transport hits]];
    [self assertNull:[exchange response]];
    [self assert:ODataIncrementalStoreErrorOptimisticLocking equals:[[exchange error] code]];
    [self assert:412 equals:[[[exchange error] userInfo] objectForKey:ODataErrorHTTPStatusKey]];
    [self assert:@"The ETag in the request header does not match the current ETag." equals:[[exchange error] localizedDescription]];
}

- (void)testAnExchangeStartedFromATargetIsDeliveredToo
{
    // What a store does: the answer to one request sends the next.
    var chain = [[ODataClientTestChain alloc] init];

    [chain setClient:_client];
    [chain setNext:[CPURLRequest requestWithURL:[self productURL]]];
    [_client sendRequest:[CPURLRequest requestWithURL:[self productURL]] target:chain action:@selector(firstDidFinish:)];

    [self assert:2 equals:[_transport deliver]];
    [self assert:200 equals:[[[chain last] response] status]];
    [self assert:2 equals:[_transport hits].length];
}

- (void)testSigningAndVersions
{
    var root = [CPURL URLWithString:@"https://odata.test/V4/Northwind.svc/"],
        basic = [[ODataConfiguration alloc] initWithURL:root options:@{ ODataIncrementalStoreUsernameOption: @"anna", ODataIncrementalStorePasswordOption: @"s3cret",
                                                                        ODataIncrementalStoreIEEE754CompatibleOption: NO, ODataIncrementalStoreTimeoutOption: 5 }],
        request = [CPURLRequest requestWithURL:root];

    [basic applyToRequest:request];
    [self assert:@"Basic YW5uYTpzM2NyZXQ=" equals:[request valueForHTTPHeaderField:@"Authorization"]];
    [self assert:@"application/json;odata.metadata=minimal" equals:[request valueForHTTPHeaderField:@"Accept"]];
    [self assert:5 equals:[request timeoutInterval]];
    [self assertFalse:[basic IEEE754Compatible]];
    [self assertTrue:[basic batchSaves]];

    var bearer = [[ODataConfiguration alloc] initWithURL:root options:@{ ODataIncrementalStoreAccessTokenOption: @"t0ken", ODataIncrementalStoreMaxVersionOption: @"4.0" }];

    request = [CPURLRequest requestWithURL:root];
    [bearer applyToRequest:request];
    [self assert:@"Bearer t0ken" equals:[request valueForHTTPHeaderField:@"Authorization"]];
    [self assert:@"4.0" equals:[request valueForHTTPHeaderField:@"OData-MaxVersion"]];
    [self assert:@"4.0" equals:[bearer versionForService:@"4.01"]];
    [self assert:@"4.01" equals:[basic versionForService:@"4.01"]];
    [self assert:@"4.0" equals:[basic versionForService:@"4.0"]];

    // A request that changes something, to a service that takes repeats.
    [basic setRepeatable:YES];
    request = [CPURLRequest requestWithURL:root];
    [request setHTTPMethod:@"POST"];
    [basic applyToRequest:request];
    [self assert:36 equals:[request valueForHTTPHeaderField:@"Repeatability-Request-ID"].length];
    [self assertTrue:/^[A-Z][a-z]{2}, \d\d [A-Z][a-z]{2} \d{4} \d\d:\d\d:\d\d GMT$/.test([request valueForHTTPHeaderField:@"Repeatability-First-Sent"])];
}

@end

@implementation ODataClientTestChain : CPObject
{
    ODataClient   _client @accessors(property=client);
    CPURLRequest  _next   @accessors(property=next);
    ODataExchange _last   @accessors(property=last);
}

- (void)firstDidFinish:(ODataExchange)exchange
{
    [_client sendRequest:_next target:self action:@selector(secondDidFinish:)];
}

- (void)secondDidFinish:(ODataExchange)exchange
{
    _last = exchange;
}

@end
