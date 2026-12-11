/*
 * ODataResourceIdentifierTest.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Tests/ODataResourceIdentifierTests.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Resource path keys - OData ABNF keyPredicate / simpleKey / compoundKey.

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>

@import "../ODataKit/ODataResourceIdentifier.j"

@implementation ODataResourceIdentifierTest : OJTestCase

- (void)testSimpleNumericKey
{
    var id1 =
      [[ODataResourceIdentifier alloc] initWithEntitySet:@"Products" keys:@{ @"ProductID": 1 }];
    [self assert:@"Products(1)" equals:[id1 path]];
}

- (void)testSimpleStringKeyQuotes
{
    var id1 =
      [[ODataResourceIdentifier alloc] initWithEntitySet:@"Categories" keys:@{ @"CategoryName": @"Beverages" }];
    [self assert:@"Categories('Beverages')" equals:[id1 path]];
}

- (void)testCompoundKeyNamed
{
    var id1 =
      [[ODataResourceIdentifier alloc] initWithEntitySet:@"Order_Details"
                                                    keys:@{ @"OrderID": 10248, @"ProductID": 11 }];
    [self assert:@"Order_Details(OrderID=10248,ProductID=11)" equals:[id1 path]];
}

- (void)testKeyAsSegment
{
    // Part 2 section 4.3.6: the key's value, bare, as a segment of its own.
    var product = [[ODataResourceIdentifier alloc] initWithEntitySet:@"Products" keys:@{ @"ProductID": 1 }];
    [self assert:@"Products/1" equals:[product pathWithKeyAsSegment:YES]];
    [self assert:@"Products(1)" equals:[product pathWithKeyAsSegment:NO]];
    var person = [[ODataResourceIdentifier alloc] initWithEntitySet:@"People" keys:@{ @"UserName": @"o'neil x y" }];
    [self assert:@"People/o'neil%20x%20y" equals:[person pathWithKeyAsSegment:YES] message:@"unquoted, and escaped"];
    // Where a segment could read as something else (#47): in parentheses.
    var ambiguous = @{ @"anna@example.org": @"Users('anna@example.org')", @"a/b": @"Users('a%2Fb')", @"$count": @"Users('$count')",
                               @"f(x)": @"Users('f(x)')", @"": @"Users('')" },
        keys = [ambiguous allKeys];

    [self assert:5 equals:keys.length];

    for (var i = 0; i < keys.length; i++)
    {
        var user = [[ODataResourceIdentifier alloc] initWithEntitySet:@"Users" keys:@{ @"Email": keys[i] }];

        [self assert:[ambiguous objectForKey:keys[i]] equals:[user pathWithKeyAsSegment:YES]];
    }
    var price = [[ODataResourceIdentifier alloc] initWithEntitySet:@"Prices" keys:@{ @"Amount": 1.5 }];
    [self assert:@"Prices(1.5)" equals:[price pathWithKeyAsSegment:YES] message:@"a decimal's '.'"];
    var line = [[ODataResourceIdentifier alloc] initWithEntitySet:@"Order_Details"
                                                                                keys:@{ @"OrderID": 10248, @"ProductID": 11 }];
    [self assert:@"Order_Details(OrderID=10248,ProductID=11)" equals:[line pathWithKeyAsSegment:YES] message:@"a compound key keeps parentheses"];
}

- (void)testRoundTripThroughJSONData
{
    var id1 =
      [[ODataResourceIdentifier alloc] initWithEntitySet:@"Products" keys:@{ @"ProductID": 42 }];
    var id2 = [ODataResourceIdentifier identifierFromReference:[id1 data]];
    // The reference is a string here: the JSON, its keys in order.
    [self assert:@"{\"keys\":{\"ProductID\":42},\"set\":\"Products\"}" equals:[id1 data]];
    [self assert:[id1 path] equals:[id2 path]];
    [self assert:@"Products" equals:[id2 entitySet]];
}

- (void)testStringKeyEscapesQuote
{
    var id1 =
      [[ODataResourceIdentifier alloc] initWithEntitySet:@"Employees" keys:@{ @"LastName": @"O'Brien" }];
    [self assert:@"Employees('O''Brien')" equals:[id1 path]];
}

- (void)testKeyIsPercentEncodedInThePath
{
    // RFC 3986: a space, '/', '#', '?' and UTF-8 bytes are escaped; the
    // quotes and parentheses of OData's key syntax are not.
    var identifier =
      [[ODataResourceIdentifier alloc] initWithEntitySet:@"Customers" keys:@{ @"Name": @"Smith & Co/2 #1? \u00fc" }];
    [self assert:@"Customers('Smith%20%26%20Co%2F2%20%231%3F%20%C3%BC')" equals:[identifier path]];
    [self assertNotNull:[CPURL URLWithString:[@"https://odata.test/" stringByAppendingString:[identifier path]]]];
}

@end
