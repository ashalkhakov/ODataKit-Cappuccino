/*
 * ODataClientTest.j
 * ODataKit for Cappuccino
 *
 * The asynchronous client over the snapshot transport. Not a translation:
 * ODataKit tests its client through the store, which waits, and its
 * retries against its own service (ODataServiceTests.m), which is not
 * here: a scripted transport answers as that service does.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>

@import "../ODataKit/ODataClient.j"
@import "../ODataKit/ODataError.j"
@import "../ODataKit/ODataBatch.j"
@import "ODataSnapshotTransport.j"

// The retries: a service that is whatever the test says. Each request is
// kept, and answered by the function: [status, body], or nil for no answer
// at all (the transport's error).
@implementation OISScriptedTransport : CPObject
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
        [exchange setError:[CPError errorWithDomain:@"OISScriptedTransport" code:1 userInfo:@{ CPLocalizedDescriptionKey: @"The connection was lost" }]];
    else
    {
        [exchange setData:answer[1]];
        [exchange setURLResponse:[[ODataURLResponse alloc] initWithURL:[[exchange request] URL] statusCode:answer[0] HTTPVersion:@"HTTP/1.1"
                                                          headerFields:@{ @"Content-Type": @"application/json" }]];
    }

    [exchange finish];
}

@end

// Gives the tokens it holds, a fresh one when asked to refresh; keeps what
// it was asked (ODataServiceTests.m's).
@implementation OISTokenProvider : CPObject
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

// MARK: - Change sets

// Two PATCHes the service has recorded: product-patch and product-6-patch.
- (CPArray)twoPatches
{
    return [[_client requestWithMethod:@"PATCH" URL:[self URL:@"Products(4)"] body:{ "UnitPrice": "23" } etag:@"W/\"1\"" error:nil],
            [_client requestWithMethod:@"PATCH" URL:[self URL:@"Products(6)"] body:{ "UnitPrice": "26" } etag:@"W/\"1\"" error:nil]];
}

- (void)testAChangeSetOfTwoRequestsIsOneBatch
{
    var requests = [self twoPatches],
        exchange = [_client sendChangeSet:requests target:self action:@selector(exchangeDidFinish:)];

    // One POST to $batch, multipart, with the configuration's headers.
    var batch = [exchange request],
        type = [batch valueForHTTPHeaderField:@"Content-Type"];

    [self assert:@"POST" equals:[batch HTTPMethod]];
    [self assert:@"https://odata.test/V4/Northwind.svc/$batch" equals:[[batch URL] absoluteString]];
    [self assertTrue:type.indexOf(@"multipart/mixed; boundary=batch_") === 0 message:type];
    [self assert:@"multipart/mixed" equals:[batch valueForHTTPHeaderField:@"Accept"]];
    [self assert:@"4.01" equals:[batch valueForHTTPHeaderField:@"OData-MaxVersion"]];

    var sent = ODataBatchParts([batch HTTPBody], ODataMultipartBoundary(type));

    [self assert:2 equals:sent.length];
    [self assert:@"PATCH" equals:[sent[0] method]];
    [self assert:@"https://odata.test/V4/Northwind.svc/Products(6)" equals:[sent[1] URLString]];
    [self assert:@"2" equals:[sent[1] contentID]];
    [self assert:@"W/\"1\"" equals:[sent[1] valueForHeader:@"if-match"]];
    [self assert:@"{\"UnitPrice\":\"26\"}" equals:[sent[1] body]];

    // Nothing has come back when the change set has only been sent, and
    // the exchange's context is its caller's.
    [exchange setContext:@"mine"];
    [self assertFalse:[exchange isFinished]];
    [self assert:0 equals:_finished.length];
    [self assertNull:[exchange responses]];

    [self assert:1 equals:[_transport deliver]];

    [self assertTrue:[exchange isFinished]];
    [self assert:1 equals:_finished.length];
    [self assertTrue:_finished[0] === exchange];
    [self assert:@"mine" equals:[exchange context]];
    [self assertNull:[exchange error] message:[[exchange error] localizedDescription]];
    [self assert:[2] equals:[_transport batches]];
    [self assert:[@"product-patch.json", @"product-6-patch.json"] equals:[_transport hits]];
    [self assert:[] equals:[_transport refusals]];

    // One response a request, in order.
    var responses = [exchange responses];

    [self assert:2 equals:responses.length];
    [self assert:204 equals:[responses[0] status]];
    [self assert:@"W/\"2\"" equals:[responses[0] etag]];
    [self assert:@"" equals:[responses[0] data]];
    [self assert:@"https://odata.test/V4/Northwind.svc/Products(4)" equals:[[responses[0] URL] absoluteString]];
    [self assert:204 equals:[responses[1] status]];
    [self assert:@"4.0" equals:[responses[1] valueForHeader:@"odata-version"]];
    [self assert:@"https://odata.test/V4/Northwind.svc/Products(6)" equals:[[responses[1] URL] absoluteString]];
    // What came over the wire is there to be read all the same.
    [self assert:200 equals:[[exchange URLResponse] statusCode]];
    [self assertTrue:[exchange data].indexOf(@"--batchresponse_1") === 0];
}

- (void)testAChangeSetIsAnsweredWhileSendingByATransportThatDeliversAtOnce
{
    [_transport setDeliversAtOnce:YES];

    var exchange = [_client sendChangeSet:[self twoPatches] target:self action:@selector(exchangeDidFinish:)];

    [self assertTrue:[exchange isFinished]];
    [self assert:1 equals:_finished.length];
    [self assert:2 equals:[exchange responses].length];
    [self assert:0 equals:[_transport deliver]];
}

- (void)testAChangeSetWithARequestTheServiceHasNotFailsWhole
{
    // No service would accept the second: there is no snapshot for it.
    var requests = [[self twoPatches][0],
                    [_client requestWithMethod:@"PATCH" URL:[self URL:@"Products(6)"] body:{ "UnitPrice": "99" } etag:@"W/\"1\"" error:nil]],
        exchange = [_client sendChangeSet:requests target:self action:@selector(exchangeDidFinish:)];

    [_transport deliver];

    var error = [exchange error];

    [self assert:1 equals:_finished.length];
    [self assert:[2] equals:[_transport batches]];
    [self assertNull:[exchange responses]];
    [self assertNull:[exchange response]];
    // The error is the failed request's, not the batch's.
    [self assert:ODataIncrementalStoreErrorDomain equals:[error domain]];
    [self assert:ODataIncrementalStoreErrorHTTP + 404 equals:[error code]];
    [self assert:404 equals:[[error userInfo] objectForKey:ODataErrorHTTPStatusKey]];
    [self assert:@"https://odata.test/V4/Northwind.svc/Products(6)" equals:[[[error userInfo] objectForKey:CPURLErrorFailingURLErrorKey] absoluteString]];
    [self assertTrue:[error localizedDescription].indexOf(@"No snapshot for PATCH https://odata.test/V4/Northwind.svc/Products(6)") === 0 message:[error localizedDescription]];
    // The $batch itself was answered.
    [self assert:200 equals:[[exchange URLResponse] statusCode]];
}

- (void)testAStaleETagInAChangeSetIsAnOptimisticLockingError
{
    var requests = [[self twoPatches][1],
                    [_client requestWithMethod:@"PATCH" URL:[self URL:@"Products(4)"] body:{ "UnitPrice": 1 } etag:@"W/\"stale\"" error:nil]],
        exchange = [_client sendChangeSet:requests target:self action:@selector(exchangeDidFinish:)];

    [_transport deliver];

    [self assertNull:[exchange responses]];
    [self assert:ODataIncrementalStoreErrorOptimisticLocking equals:[[exchange error] code]];
    [self assert:412 equals:[[[exchange error] userInfo] objectForKey:ODataErrorHTTPStatusKey]];
    [self assert:@"https://odata.test/V4/Northwind.svc/Products(4)" equals:[[[[exchange error] userInfo] objectForKey:CPURLErrorFailingURLErrorKey] absoluteString]];
    [self assert:@"The ETag in the request header does not match the current ETag." equals:[[exchange error] localizedDescription]];
}

- (void)testAServiceWithoutBatchRefusesTheChangeSet
{
    [_transport setRefusesBatches:YES];

    var exchange = [_client sendChangeSet:[self twoPatches] target:self action:@selector(exchangeDidFinish:)];

    [_transport deliver];

    var error = [exchange error];

    [self assert:1 equals:_finished.length];
    [self assert:[] equals:[_transport batches]];
    [self assert:[] equals:[_transport hits]];
    [self assertNull:[exchange responses]];
    [self assert:ODataIncrementalStoreErrorDomain equals:[error domain]];
    [self assert:ODataIncrementalStoreErrorHTTP + 404 equals:[error code]];
    [self assert:404 equals:[[error userInfo] objectForKey:ODataErrorHTTPStatusKey]];
    // The $batch's own URL: no request of the change set was tried.
    [self assert:@"https://odata.test/V4/Northwind.svc/$batch" equals:[[[error userInfo] objectForKey:CPURLErrorFailingURLErrorKey] absoluteString]];
    [self assert:@"Resource not found for the segment '$batch'." equals:[error localizedDescription]];
    [self assert:404 equals:[[exchange URLResponse] statusCode]];
}

// ODataKit's snapshot transport answers multipart batches only, as a 4.0
// service does: a JSON batch is a bad request.
- (void)testAJSONBatchIsRefusedByAServiceThatHasOnlyMultipart
{
    [[_client configuration] setJSONBatch:YES];

    var exchange = [_client sendChangeSet:[self twoPatches] target:self action:@selector(exchangeDidFinish:)];

    [self assert:@"application/json" equals:[[exchange request] valueForHTTPHeaderField:@"Content-Type"]];
    [self assert:@"application/json" equals:[[exchange request] valueForHTTPHeaderField:@"Accept"]];

    [_transport deliver];

    [self assertNull:[exchange responses]];
    [self assert:ODataIncrementalStoreErrorHTTP + 400 equals:[[exchange error] code]];
    [self assert:400 equals:[[[exchange error] userInfo] objectForKey:ODataErrorHTTPStatusKey]];
    [self assert:[] equals:[_transport batches]];
    [self assert:[@"$batch that is not a multipart request asking for a multipart response"] equals:[_transport refusals]];
}

// The JSON format, over a service of this test's own that speaks it.
- (void)testAJSONBatchIsAnsweredInJSON
{
    var service = [[ODataClientTestJSONBatches alloc] init];

    [_client setTransport:service];
    [[_client configuration] setJSONBatch:YES];

    var exchange = [_client sendChangeSet:[self twoPatches] target:self action:@selector(exchangeDidFinish:)],
        sent = JSON.parse([[exchange request] HTTPBody])["requests"];

    [self assert:2 equals:sent.length];
    [self assert:@"1" equals:sent[0]["id"]];
    [self assert:@"g1" equals:sent[1]["atomicityGroup"]];
    [self assert:@"PATCH" equals:sent[1]["method"]];
    [self assert:@"https://odata.test/V4/Northwind.svc/Products(6)" equals:sent[1]["url"]];
    [self assert:@"W/\"1\"" equals:sent[1]["headers"]["if-match"]];
    [self assert:@"26" equals:sent[1]["body"]["UnitPrice"]];

    [self assertTrue:[exchange isFinished]];
    [self assertNull:[exchange error] message:[[exchange error] localizedDescription]];

    var responses = [exchange responses];

    [self assert:2 equals:responses.length];
    [self assert:200 equals:[responses[0] status]];
    [self assert:@"application/json" equals:[responses[0] valueForHeader:@"content-type"]];
    [self assert:1 equals:[responses[0] JSONWithError:nil]["answered"]];
    [self assert:@"W/\"2\"" equals:[responses[0] etag]];
    [self assert:204 equals:[responses[1] status]];
    [self assert:@"" equals:[responses[1] data]];
    [self assert:@"https://odata.test/V4/Northwind.svc/Products(6)" equals:[[responses[1] URL] absoluteString]];

    // One request fails: the others are 424, and the error is the one's.
    [service setFails:2];
    exchange = [_client sendChangeSet:[self twoPatches] target:self action:@selector(exchangeDidFinish:)];

    [self assertNull:[exchange responses]];
    [self assert:ODataIncrementalStoreErrorHTTP + 409 equals:[[exchange error] code]];
    [self assert:@"Taken." equals:[[exchange error] localizedDescription]];
    [self assert:@"https://odata.test/V4/Northwind.svc/Products(6)" equals:[[[[exchange error] userInfo] objectForKey:CPURLErrorFailingURLErrorKey] absoluteString]];

    // An answer that is no batch response at all.
    [service setFails:-1];
    exchange = [_client sendChangeSet:[self twoPatches] target:self action:@selector(exchangeDidFinish:)];

    [self assertNull:[exchange responses]];
    [self assert:ODataIncrementalStoreErrorDecoding equals:[[exchange error] code]];
    [self assert:@"The $batch response is not a JSON batch response" equals:[[exchange error] localizedDescription]];
}

// Part 1 section 11.6: a change set the service accepted to answer later
// is answered at its status monitor, as application/http.
- (void)testAStatusMonitorsAnswerIsUnwrapped
{
    var monitor = [[OISStatusMonitor alloc] init],
        request = [CPURLRequest requestWithURL:[self productURL]],
        first = [[ODataExchange alloc] initWithRequest:request target:nil action:nil],
        caller = [[ODataExchange alloc] initWithRequest:request target:self action:@selector(exchangeDidFinish:)],
        wire = [[ODataExchange alloc] initWithRequest:request target:nil action:nil],
        answered = nil;

    [first setContext:caller];
    [monitor setExchange:first];
    [monitor setURL:[self URL:@"$async/1"]];
    [monitor setDeadline:[CPDate dateWithTimeIntervalSinceNow:60]];
    [monitor setFinish:function(answer) { answered = answer; }];

    [wire setContext:monitor];
    [wire setURLResponse:[[ODataURLResponse alloc] initWithURL:[monitor URL] statusCode:200 HTTPVersion:@"HTTP/1.1"
                                                  headerFields:@{ @"Content-Type": @"application/http", @"AsyncResult": @"201" }]];
    [wire setData:ODataHTTPResponseMessage(201, @{ @"ETag": @"W/\"7\"", @"Content-Type": @"application/json" }, @"{\"ProductID\":4}")];

    [_client monitorDidAnswer:wire];

    [self assertTrue:[answered context] === caller];
    [self assert:201 equals:[[answered URLResponse] statusCode]];
    [self assert:@"W/\"7\"" equals:[[[answered URLResponse] allHeaderFields] objectForKey:@"ETag"]];
    [self assert:[[self productURL] absoluteString] equals:[[[answered URLResponse] URL] absoluteString]];
    [self assert:@"{\"ProductID\":4}" equals:[answered data]];

    // Anything else stands as it is.
    [wire setURLResponse:[[ODataURLResponse alloc] initWithURL:[monitor URL] statusCode:200 HTTPVersion:@"HTTP/1.1"
                                                  headerFields:@{ @"Content-Type": @"application/json" }]];
    [wire setData:@"{\"ProductID\":5}"];
    [_client monitorDidAnswer:wire];
    [self assert:200 equals:[[answered URLResponse] statusCode]];
    [self assert:@"{\"ProductID\":5}" equals:[answered data]];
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

#pragma mark - Retries (ODataKit's -sendRequest:error:)

- (ODataClient)clientOf:(OISScriptedTransport)service options:(CPDictionary)options
{
    var client = [[ODataClient alloc] initWithConfiguration:[[ODataConfiguration alloc] initWithURL:[CPURL URLWithString:@"https://odata.test/svc/"] options:options]];

    [client setTransport:service];

    return client;
}

// A service that takes no $expand behind a type cast (ODataKit's before
// 0.3.11 answered 501) is asked again without, and not asked with again.
- (void)testAReadIsAskedAgainWithoutExpandCasts
{
    var statuses = [501, 400];

    for (var s = 0; s < statuses.length; s++)
    {
        var service = [[OISScriptedTransport alloc] init],
            client = [self clientOf:service options:nil],
            answers = [];

        [service setAnswer:function(request)
        {
            var query = decodeURIComponent([[request URL] absoluteString]);

            if (query.indexOf(@"Default.Reminder/") != -1)
                return [statuses[s], @"{\"error\":{\"code\":\"501\",\"message\":\"$expand=Default.Reminder/Event is not supported\"}}"];

            return [200, @"{\"value\":[]}"];
        }];

        var url = [CPURL URLWithString:@"https://odata.test/svc/Items?$select=Id&$expand=Owner($select=Id),Default.Reminder/Event($select=Id;$expand=Place)&$top=5"];

        [client JSONAtURL:url completionHandler:function(json, error)
        {
            answers.push([json, error]);
        }];

        [self assert:1 equals:answers.length];
        [self assertNull:answers[0][1] message:[answers[0][1] description]];
        [self assertTrue:Array.isArray(answers[0][0]["value"])];
        [self assert:2 equals:[service requests].length];
        [self assert:@"https://odata.test/svc/Items?$select=Id&$expand=Owner%28%24select%3DId%29&$top=5" equals:[[[service requests][1] URL] absoluteString]];

        // From then on the casts are left out before asking.
        [client JSONAtURL:url completionHandler:function(json, error)
        {
            answers.push([json, error]);
        }];
        [self assert:3 equals:[service requests].length message:@"asked once"];
        [self assertTrue:decodeURIComponent([[[service requests][2] URL] absoluteString]).indexOf(@"Default.Reminder") == -1];

        // An $expand of casts only goes altogether.
        [client JSONAtURL:[CPURL URLWithString:@"https://odata.test/svc/Items?$expand=Default.Reminder/Event"] completionHandler:function(json, error)
        {
        }];
        [self assert:@"https://odata.test/svc/Items" equals:[[[service requests][3] URL] absoluteString]];
    }
}

// What is refused for another reason stays refused, and a write is not
// asked again.
- (void)testARefusalThatIsNotOfCastsStands
{
    var service = [[OISScriptedTransport alloc] init],
        client = [self clientOf:service options:nil],
        failure = nil;

    [service setAnswer:function(request)
    {
        return [400, @"{\"error\":{\"code\":\"Bad\",\"message\":\"No.\"}}"];
    }];

    [client JSONAtURL:[CPURL URLWithString:@"https://odata.test/svc/Items?$expand=Owner"] completionHandler:function(json, error)
    {
        failure = error;
    }];
    [self assert:1 equals:[service requests].length];
    [self assert:ODataIncrementalStoreErrorHTTP + 400 equals:[failure code]];
    [self assert:@"No." equals:[failure localizedDescription]];

    failure = nil;
    [client sendJSONMethod:@"POST" URL:[CPURL URLWithString:@"https://odata.test/svc/Items?$expand=Default.Reminder/Event"] body:{ "Id": 1 } etag:nil
         completionHandler:function(response, error)
    {
        failure = error;
    }];
    [self assert:2 equals:[service requests].length message:@"a POST is not a read"];
    [self assertNotNull:failure];
}

// A repeatable request that gets no answer at all is sent again, the same
// (OData Repeatable Requests), up to twice.
- (void)testARepeatableRequestWithNoAnswerIsSentAgain
{
    var service = [[OISScriptedTransport alloc] init],
        client = [self clientOf:service options:nil],
        lost = 1,
        answer = nil,
        failure = nil;

    [[client configuration] setRepeatable:YES];
    [service setAnswer:function(request, count)
    {
        return count <= lost ? nil : [201, @"{\"Id\":7}"];
    }];

    var post = function()
    {
        answer = nil;
        failure = nil;
        [client sendJSONMethod:@"POST" URL:[CPURL URLWithString:@"https://odata.test/svc/Items"] body:{ "Name": "x" } etag:nil
             completionHandler:function(response, error)
        {
            answer = response;
            failure = error;
        }];
    };

    post();
    [self assertNull:failure message:[failure description]];
    [self assert:201 equals:[answer status]];
    [self assert:2 equals:[service requests].length];

    var first = [[service requests][0] valueForHTTPHeaderField:@"Repeatability-Request-ID"];

    [self assertTrue:[first length] > 0];
    [self assert:first equals:[[service requests][1] valueForHTTPHeaderField:@"Repeatability-Request-ID"] message:@"the same request"];
    [self assert:[[service requests][0] valueForHTTPHeaderField:@"Repeatability-First-Sent"]
          equals:[[service requests][1] valueForHTTPHeaderField:@"Repeatability-First-Sent"]];

    // Three times in all, then the failure is the caller's.
    [service setRequests:[]];
    lost = 5;
    post();
    [self assertNull:answer];
    [self assert:ODataIncrementalStoreErrorTransport equals:[failure code]];
    [self assert:3 equals:[service requests].length];

    // A read has no repeatability, and neither has a service that does not say so.
    [service setRequests:[]];
    [client JSONAtURL:[CPURL URLWithString:@"https://odata.test/svc/Items"] completionHandler:function(json, error)
    {
    }];
    [self assert:1 equals:[service requests].length];
    [[client configuration] setRepeatable:NO];
    [service setRequests:[]];
    post();
    [self assert:1 equals:[service requests].length];

    // An answer that is an error is an answer.
    [[client configuration] setRepeatable:YES];
    [service setRequests:[]];
    [service setAnswer:function(request)
    {
        return [409, @"{\"error\":{\"code\":\"Taken\",\"message\":\"Taken.\"}}"];
    }];
    post();
    [self assert:1 equals:[service requests].length];
    [self assert:ODataIncrementalStoreErrorHTTP + 409 equals:[failure code]];
}

// Refused (401): once more, with a fresh token from the provider.
- (void)testARefusedRequestIsSentAgainWithRefreshedCredentials
{
    var service = [[OISScriptedTransport alloc] init],
        provider = [[OISTokenProvider alloc] init],
        client = [self clientOf:service options:@{ ODataIncrementalStoreCredentialProviderOption: provider }],
        answer = nil,
        failure = nil;

    [provider setToken:@"stale"];
    [provider setFreshToken:@"fresh"];
    [service setAnswer:function(request)
    {
        return [request valueForHTTPHeaderField:@"Authorization"] === @"Bearer fresh" ? [200, @"{\"ok\":true}"]
                                                                                      : [401, @"{\"error\":{\"code\":\"401\",\"message\":\"Sign in.\"}}"];
    }];

    var get = function()
    {
        answer = nil;
        failure = nil;
        [client JSONAtURL:[CPURL URLWithString:@"https://odata.test/svc/Items"] completionHandler:function(json, error)
        {
            answer = json;
            failure = error;
        }];
    };

    // $metadata has not said how the service signs in, so the first request
    // carries nothing; refused, the provider is asked for a token.
    get();
    [self assert:2 equals:[service requests].length];
    [self assertNull:[[service requests][0] valueForHTTPHeaderField:@"Authorization"]];
    [self assert:@"Bearer stale" equals:[[service requests][1] valueForHTTPHeaderField:@"Authorization"]];
    [self assert:ODataIncrementalStoreErrorHTTP + 401 equals:[failure code] message:@"refused still: once more only"];
    [self assert:[NO] equals:[provider asked]];

    // The token it gave is refused: a fresh one.
    [service setRequests:[]];
    get();
    [self assertNull:failure message:[failure description]];
    [self assert:true equals:answer["ok"]];
    [self assert:2 equals:[service requests].length];
    [self assert:@"Bearer stale" equals:[[service requests][0] valueForHTTPHeaderField:@"Authorization"]];
    [self assert:@"Bearer fresh" equals:[[service requests][1] valueForHTTPHeaderField:@"Authorization"]];
    [self assert:[NO, YES] equals:[provider asked]];

    // The fresh token is the one from then on.
    get();
    [self assert:3 equals:[service requests].length];
    [self assert:@"Bearer fresh" equals:[[service requests][2] valueForHTTPHeaderField:@"Authorization"]];

    // A provider with nothing new: the refusal stands, asked once.
    [service setRequests:[]];
    [service setAnswer:function(request)
    {
        return [401, @"{\"error\":{\"code\":\"401\",\"message\":\"Sign in.\"}}"];
    }];
    get();
    [self assertNull:answer];
    [self assert:ODataIncrementalStoreErrorHTTP + 401 equals:[failure code]];
    [self assert:1 equals:[service requests].length message:@"no token it has not tried"];

    // No provider: nothing to refresh.
    service = [[OISScriptedTransport alloc] init];
    [service setAnswer:function(request)
    {
        return [401, @"{}"];
    }];
    client = [self clientOf:service options:nil];
    get();
    [self assert:1 equals:[service requests].length];
    [self assert:ODataIncrementalStoreErrorHTTP + 401 equals:[failure code]];
}

- (void)testTextAndMetadataComeToAHandler
{
    var service = [[OISScriptedTransport alloc] init],
        client = [self clientOf:service options:nil],
        got = [];

    [service setAnswer:function(request)
    {
        return [200, [[[request URL] absoluteString] hasSuffix:@"$metadata"] ? @"<edmx/>" : @"42"];
    }];
    [client textAtURL:[CPURL URLWithString:@"https://odata.test/svc/Items/$count"] completionHandler:function(text, error)
    {
        got.push(text);
    }];
    [client metadataWithCompletionHandler:function(metadata, error)
    {
        got.push(metadata);
    }];
    [self assert:[@"42", @"<edmx/>"] equals:got];
    [self assert:@"text/plain" equals:[[service requests][0] valueForHTTPHeaderField:@"Accept"]];
    [self assert:@"https://odata.test/svc/$metadata" equals:[[[service requests][1] URL] absoluteString]];
    [self assert:@"application/xml" equals:[[service requests][1] valueForHTTPHeaderField:@"Accept"]];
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

// A service that answers a JSON batch (JSON Format section 19) in JSON,
// before -startExchange: returns: 200 with a body and an ETag to the
// first request, 204 to the others. fails is the id of a request it
// refuses (409, and 424 for the rest), or -1 for an answer that is no
// batch response.
@implementation ODataClientTestJSONBatches : CPObject
{
    int _fails @accessors(property=fails);
}

- (void)startExchange:(ODataExchange)exchange
{
    var requests = JSON.parse([[exchange request] HTTPBody])["requests"],
        responses = [];

    for (var i = 0; i < requests.length; i++)
    {
        var id = requests[i]["id"];

        if (_fails > 0)
            responses.push(id === String(_fails)
                ? { "id": id, "status": 409, "headers": { "content-type": "application/json" }, "body": { "error": { "code": "Taken", "message": "Taken." } } }
                : { "id": id, "status": 424 });
        else if (i === 0)
            responses.push({ "id": id, "status": 200, "headers": { "ETag": "W/\"2\"" }, "body": { "answered": 1 } });
        else
            responses.push({ "id": id, "status": 204 });
    }

    [exchange setData:JSON.stringify(_fails < 0 ? { "value": [] } : { "responses": responses })];
    [exchange setURLResponse:[[ODataURLResponse alloc] initWithURL:[[exchange request] URL] statusCode:200 HTTPVersion:@"HTTP/1.1"
                                                      headerFields:@{ @"Content-Type": @"application/json", @"OData-Version": @"4.01" }]];
    [exchange finish];
}

@end
