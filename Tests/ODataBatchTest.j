/*
 * ODataBatchTest.j
 * ODataKit for Cappuccino
 *
 * ODataBatch.j's bodies and parts. Not a translation: ODataKit tests its
 * batches through its service (ODataServiceTests.m), which is not
 * translated.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>

@import "../ODataKit/ODataBatch.j"

@implementation ODataBatchTest : OJTestCase

- (CPArray)requests
{
    var patch = [CPURLRequest requestWithURL:[CPURL URLWithString:@"https://odata.test/svc/Products(4)"]],
        remove = [CPURLRequest requestWithURL:[CPURL URLWithString:@"https://odata.test/svc/Products(6)"]];

    // A CPURLRequest is made with headers of Cappuccino's own (Cache-Control,
    // If-Modified-Since, X-Requested-With), which a batch carries as any
    // other: none here, so that every header is the test's.
    [[patch allHTTPHeaderFields] removeAllObjects];
    [[remove allHTTPHeaderFields] removeAllObjects];

    [patch setHTTPMethod:@"PATCH"];
    [patch setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [patch setValue:@"W/\"1\"" forHTTPHeaderField:@"If-Match"];
    [patch setValue:@"Bearer t0ken" forHTTPHeaderField:@"Authorization"];
    [patch setValue:@"tests" forHTTPHeaderField:@"User-Agent"];
    [patch setHTTPBody:@"{\"UnitPrice\":12345678901234567890.25,\"ProductName\":\"Thé\\r\\n--b\"}"];
    [remove setHTTPMethod:@"DELETE"];

    return [patch, remove];
}

- (void)testAChangeSetBodyIsOneChangeSetOfHTTPMessages
{
    var body = ODataChangeSetBody([self requests], @"b"),
        changeSet = /boundary=(changeset_[0-9A-Fa-f-]+)\r\n/.exec(body)[1];

    [self assert:@"--b\r\nContent-Type: multipart/mixed; boundary=" + changeSet + @"\r\n\r\n" +
                 @"--" + changeSet + @"\r\nContent-Type: application/http\r\nContent-Transfer-Encoding: binary\r\nContent-ID: 1\r\n\r\n" +
                 @"PATCH https://odata.test/svc/Products(4) HTTP/1.1\r\n" +
                 @"Content-Type: application/json\r\nIf-Match: W/\"1\"\r\n\r\n" +
                 @"{\"UnitPrice\":12345678901234567890.25,\"ProductName\":\"Thé\\r\\n--b\"}\r\n" +
                 @"--" + changeSet + @"\r\nContent-Type: application/http\r\nContent-Transfer-Encoding: binary\r\nContent-ID: 2\r\n\r\n" +
                 @"DELETE https://odata.test/svc/Products(6) HTTP/1.1\r\n\r\n\r\n" +
                 @"--" + changeSet + @"--\r\n--b--\r\n"
          equals:body];
}

- (void)testTheBoundaryOfAContentType
{
    [self assert:@"batch_1" equals:ODataMultipartBoundary(@"multipart/mixed; boundary=batch_1")];
    [self assert:@"batch 1" equals:ODataMultipartBoundary(@"multipart/mixed;charset=utf-8 ; Boundary=\"batch 1\"")];
    [self assertNull:ODataMultipartBoundary(@"multipart/mixed")];
    [self assertNull:ODataMultipartBoundary(@"multipart/mixed; boundary=")];
    [self assertNull:ODataMultipartBoundary(@"application/json")];
}

- (void)testAChangeSetBodyIsReadBackAsItsRequests
{
    var parts = ODataBatchParts(ODataChangeSetBody([self requests], @"b"), @"b");

    [self assert:2 equals:parts.length];
    [self assert:@"PATCH" equals:[parts[0] method]];
    [self assert:@"https://odata.test/svc/Products(4)" equals:[parts[0] URLString]];
    [self assert:0 equals:[parts[0] status]];
    [self assert:@"1" equals:[parts[0] contentID]];
    [self assertTrue:[parts[0] changeSet].indexOf(@"changeset_") === 0];
    [self assert:@"W/\"1\"" equals:[parts[0] valueForHeader:@"if-match"]];
    [self assert:2 equals:[[parts[0] headers] count]];
    [self assertNull:[parts[0] valueForHeader:@"Authorization"]];
    [self assert:@"{\"UnitPrice\":12345678901234567890.25,\"ProductName\":\"Thé\\r\\n--b\"}" equals:[parts[0] body]];
    [self assert:@"DELETE" equals:[parts[1] method]];
    [self assert:@"2" equals:[parts[1] contentID]];
    [self assert:@"" equals:[parts[1] body]];
    [self assert:[parts[0] changeSet] equals:[parts[1] changeSet]];
}

- (void)testABatchResponseIsReadAsItsResponses
{
    // Line feeds alone, a part of the batch itself after its change set.
    var body = @"preamble\n--r\nContent-Type: multipart/mixed; boundary=\"c\"\n\n" +
               @"--c\nContent-Type: application/http\nContent-ID: 1\n\nHTTP/1.1 201 Created\nETag: W/\"2\"\nContent-Type: application/json\n\n{\"ProductID\":4}\n" +
               @"--c\nContent-Type: application/http\nContent-ID: 2\n\nHTTP/1.1 204 No Content\n\n\n" +
               @"--c--\n" +
               @"--r\nContent-Type: application/http\n\nHTTP/1.1 404 Not Found\n\n\n--r--\n",
        parts = ODataBatchParts(body, @"r");

    [self assert:3 equals:parts.length];
    [self assert:201 equals:[parts[0] status]];
    [self assertNull:[parts[0] method]];
    [self assert:@"W/\"2\"" equals:[parts[0] valueForHeader:@"etag"]];
    [self assert:@"{\"ProductID\":4}" equals:[parts[0] body]];
    [self assert:@"c" equals:[parts[0] changeSet]];
    [self assert:204 equals:[parts[1] status]];
    [self assert:@"2" equals:[parts[1] contentID]];
    [self assert:@"" equals:[parts[1] body]];
    [self assert:404 equals:[parts[2] status]];
    [self assertNull:[parts[2] changeSet]];
    [self assertNull:[parts[2] contentID]];

    // Not a multipart body of that boundary, one that does not end, and a
    // part that is no HTTP message.
    [self assertNull:ODataBatchParts(body, @"other")];
    [self assertNull:ODataBatchParts(@"--r\nContent-Type: application/http\n\nHTTP/1.1 200 OK\n\n", @"r")];
    [self assertNull:ODataBatchParts(@"--r\nContent-Type: application/http\n\nnonsense\n--r--\n", @"r")];
    [self assert:[] equals:ODataBatchParts(@"--r--\n", @"r")];
}

- (void)testAJSONBatchBodyHasTheRequestsInOneAtomicityGroup
{
    var text = ODataJSONBatchBody([self requests]),
        requests = JSON.parse(text)["requests"];

    [self assert:2 equals:requests.length];
    [self assert:@"1" equals:requests[0]["id"]];
    [self assert:@"g1" equals:requests[0]["atomicityGroup"]];
    [self assert:@"PATCH" equals:requests[0]["method"]];
    [self assert:@"https://odata.test/svc/Products(4)" equals:requests[0]["url"]];
    [self assert:@"application/json" equals:requests[0]["headers"]["content-type"]];
    [self assert:@"W/\"1\"" equals:requests[0]["headers"]["if-match"]];
    [self assert:2 equals:Object.keys(requests[0]["headers"]).length];
    [self assert:@"Thé\r\n--b" equals:requests[0]["body"]["ProductName"]];
    // A JSON body goes in as its own text: every digit of a decimal.
    [self assertTrue:text.indexOf(@"\"body\":{\"UnitPrice\":12345678901234567890.25,") !== -1 message:text];
    [self assert:@"2" equals:requests[1]["id"]];
    [self assert:@"DELETE" equals:requests[1]["method"]];
    [self assertFalse:requests[1].hasOwnProperty("headers")];
    [self assertFalse:requests[1].hasOwnProperty("body")];

    // A body that is not JSON is a string.
    var post = [CPURLRequest requestWithURL:[CPURL URLWithString:@"https://odata.test/svc/Notes"]];

    [post setHTTPMethod:@"POST"];
    [post setHTTPBody:@"plain \"text\""];
    [self assert:@"plain \"text\"" equals:JSON.parse(ODataJSONBatchBody([post]))["requests"][0]["body"]];
}

- (void)testAJSONBatchResponseIsReadAsItsResponses
{
    var parts = ODataJSONBatchParts(@"{\"responses\":[" +
        @"{\"id\":\"1\",\"status\":201,\"headers\":{\"etag\":\"W/\\\"2\\\"\",\"x-count\":3},\"body\":{\"ProductID\":4,\"Category\":null,\"Tags\":[null,\"a\"]}}," +
        @"{\"id\":2,\"status\":204}," +
        @"{\"id\":\"3\",\"status\":200,\"headers\":{\"Content-Type\":\"text/plain\"},\"body\":\"plain\"}," +
        @"{\"id\":\"4\",\"status\":200,\"headers\":{\"Content-Type\":\"application/json\"},\"body\":\"a string\"}," +
        @"{\"id\":\"5\",\"status\":200,\"body\":17}]}");

    [self assert:5 equals:parts.length];
    [self assert:201 equals:[parts[0] status]];
    [self assert:@"1" equals:[parts[0] contentID]];
    [self assert:@"W/\"2\"" equals:[parts[0] valueForHeader:@"ETag"]];
    [self assert:@"3" equals:[parts[0] valueForHeader:@"X-Count"]];
    [self assert:@"application/json" equals:[parts[0] valueForHeader:@"content-type"]];
    [self assert:@"{\"ProductID\":4,\"Category\":null,\"Tags\":[null,\"a\"]}" equals:[parts[0] body]];
    [self assert:204 equals:[parts[1] status]];
    [self assert:@"2" equals:[parts[1] contentID]];
    [self assert:@"" equals:[parts[1] body]];
    [self assert:0 equals:[[parts[1] headers] count]];
    [self assert:@"plain" equals:[parts[2] body]];
    [self assert:@"\"a string\"" equals:[parts[3] body]];
    [self assert:@"17" equals:[parts[4] body]];

    [self assertNull:ODataJSONBatchParts(@"")];
    [self assertNull:ODataJSONBatchParts(@"<html>")];
    [self assertNull:ODataJSONBatchParts(@"[]")];
    [self assertNull:ODataJSONBatchParts(@"{\"value\":[]}")];
    [self assertNull:ODataJSONBatchParts(@"{\"responses\":[1]}")];
    [self assert:[] equals:ODataJSONBatchParts(@"{\"responses\":[]}")];
}

- (void)testAnHTTPMessageIsWrittenAndRead
{
    var text = ODataHTTPResponseMessage(201, @{ @"ETag": @"W/\"2\"", @"Content-Type": @"application/json", @"content-length": @"15" }, @"{\"ProductID\":4}");

    [self assert:@"HTTP/1.1 201 Created\r\nContent-Type: application/json\r\nETag: W/\"2\"\r\n\r\n{\"ProductID\":4}" equals:text];
    [self assert:@"HTTP/1.1 204 No Content\r\n\r\n" equals:ODataHTTPResponseMessage(204, @{}, nil)];
    [self assert:@"Status" equals:ODataHTTPReasonPhrase(299)];
    [self assert:@"Failed Dependency" equals:ODataHTTPReasonPhrase(424)];

    var response = ODataHTTPMessage(text);

    [self assert:201 equals:[response status]];
    [self assert:@"W/\"2\"" equals:[response valueForHeader:@"etag"]];
    [self assert:@"{\"ProductID\":4}" equals:[response body]];
    [self assertNull:[response contentID]];

    var request = ODataHTTPMessage(@"PATCH /svc/Products(4) HTTP/1.1\nIf-Match: *\n\n{}");

    [self assert:@"PATCH" equals:[request method]];
    [self assert:@"/svc/Products(4)" equals:[request URLString]];
    [self assert:0 equals:[request status]];
    [self assert:@"*" equals:[request valueForHeader:@"If-Match"]];
    [self assert:@"{}" equals:[request body]];

    [self assertNull:ODataHTTPMessage(nil)];
    [self assertNull:ODataHTTPMessage(@"nonsense")];
    [self assertNull:ODataHTTPMessage(@"HTTP/1.1")];
}

@end
