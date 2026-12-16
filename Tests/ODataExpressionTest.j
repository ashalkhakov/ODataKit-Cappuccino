/*
 * ODataExpressionTest.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Tests/ODataExpressionTests.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// OData's URL syntax, parsed: expressions, query options, resource paths.
//
// OASIS OData 4.01 Part 2 (URL Conventions) and its ABNF: section 4
// (resource paths, key predicates), 5.1 (system query options), 5.1.1.14
// (operator precedence), and the literal forms of section 5.1.1.14.

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>
@import <ODataKit/ODataExpression.j>
@import <ODataKit/ODataApply.j>

@implementation ODataExpressionTest : OJTestCase

- (ODataExpression)parse:(CPString)text
{
    var error = nil;
    var e = [ODataExpression expressionWithString:text error:@ref(error)];
    [self assertNotNull:e message:text + ": " + [error localizedDescription]];
    return e;
}

// Parsed, described canonically, and the description parses to itself.
- (void)assertText:(CPString)text reads:(CPString)canonical
{
    var e = [self parse:text];
    [self assert:canonical equals:[e description]];
    var again = [self parse:[e description] || @""];
    [self assert:canonical equals:[again description]];
}

- (void)testComparisonsAndConnectivesRoundTrip
{
    [self assertText:@"UnitPrice gt 20" reads:@"UnitPrice gt 20"];
    [self assertText:@"(UnitPrice gt 20) and (Discontinued eq false)" reads:@"UnitPrice gt 20 and Discontinued eq false"];
    [self assertText:@"not (A eq 1 or B eq 2)" reads:@"not (A eq 1 or B eq 2)"];
    [self assertText:@"A eq 1 or B eq 2 and C eq 3" reads:@"A eq 1 or B eq 2 and C eq 3"];
    [self assertText:@"(A eq 1 or B eq 2) and C eq 3" reads:@"(A eq 1 or B eq 2) and C eq 3"];
    [self assertText:@"ProductID in (1, 2, 3)" reads:@"ProductID in (1,2,3)"];
    [self assertText:@"Flags has Zoo.Features'Mane'" reads:@"Flags has Zoo.Features'Mane'"];
}

// A name the builders refuse: nil, and the error saying which.
- (void)assertRefused:(Function)build name:(CPString)name
{
    var error = nil;
    [self assertNull:build(@ref(error))];
    [self assert:ODataIncrementalStoreErrorInvalidName equals:[error code] message:name];
    [self assertTrue:[[error localizedDescription] containsString:name] message:name + ": " + [error localizedDescription]];
}

// Names the builders write as they are: those OData allows there, and no
// other (it could carry filter text), refused with an error.
- (void)testNamesBuiltAreChecked
{
    var error = nil;
    var price = [ODataExpression member:@"UnitPrice" of:nil error:@ref(error)];
    [self assert:@"UnitPrice" equals:[price description]];
    [self assert:@"Category/_Name2" equals:([[ODataExpression memberPath:[@"Category", @"_Name2"] of:nil error:nil] description])];
    [self assert:@"UnitPrice/Edm.Int32" equals:([[ODataExpression cast:@"Edm.Int32" of:price error:nil] description])];
    [self assert:@"Org.Example.Manager" equals:([[ODataExpression cast:@"Org.Example.Manager" of:nil error:nil] description])];
    var names = [@"$it", @"$root", @"$these", @"$this", @"x0"];

    for (var i = 0; i < names.length; i++)
    {
        var name = names[i];
        [self assert:name equals:[[ODataExpression variable:name error:nil] description]];
    }
    [self assert:@"@p1" equals:[[ODataExpression alias:@"@p1" error:nil] description]];
    [self assert:@"@p" equals:[[ODataExpression alias:@"p" error:nil] description]];
    [self assert:@"UnitPrice/NS.Rating(On=1)" equals:([[ODataExpression call:@"NS.Rating" of:price namedArguments:@{ @"On": [ODataExpression literalWithValue:1] } error:nil] description])];

    var long128 = [@"" stringByPaddingToLength:128 withString:@"a" startingAtIndex:0];
    [self assertNotNull:[ODataExpression member:long128 of:nil error:nil]];
    [self assertTrue:ODataIsIdentifier(@"_a1") && ODataIsIdentifier(long128) && ODataIsQualifiedName(@"Edm.String")];
    [self assertFalse:ODataIsIdentifier(@"1a") || ODataIsIdentifier(@"") || ODataIsIdentifier(nil) || ODataIsQualifiedName(@"String") ||
                         ODataIsQualifiedName(@"NS..T") || ODataIsIdentifier([long128 stringByAppendingString:@"a"])];

    [self assertRefused:function(e) { return [ODataExpression member:@"A eq 1 or true" of:nil error:e]; } name:@"A eq 1 or true"];
    [self assertRefused:function(e) { return [ODataExpression member:@"Category/Name" of:nil error:e]; } name:@"Category/Name"];
    [self assertRefused:function(e) { return [ODataExpression member:@"Unit Price" of:nil error:e]; } name:@"Unit Price"];
    [self assertRefused:function(e) { return [ODataExpression member:@"$count" of:nil error:e]; } name:@"$count"];
    [self assertRefused:function(e) { return [ODataExpression memberPath:[@"Category", @"Name) or (1"] of:nil error:e]; } name:@"Name) or (1"];
    [self assertRefused:function(e) { return [ODataExpression cast:@"NS.T) or (1" of:nil error:e]; } name:@"NS.T) or (1"];
    [self assertRefused:function(e) { return [ODataExpression cast:@"Manager" of:nil error:e]; } name:@"Manager"];
    [self assertRefused:function(e) { return [ODataExpression variable:@"$x" error:e]; } name:@"$x"];
    [self assertRefused:function(e) { return [ODataExpression alias:@"@p or true" error:e]; } name:@"@p or true"];
    [self assertRefused:function(e) { return [ODataExpression binary:@"eq 1 or" left:price right:price error:e]; } name:@"eq 1 or"];
    [self assertRefused:function(e) { return [ODataExpression unary:@"not not" operand:price error:e]; } name:@"not not"];
    [self assertRefused:function(e) { return [ODataExpression call:@"contains(x) or startswith" arguments:[] error:e]; } name:@"contains(x)"];
    [self assertRefused:function(e) { return [ODataExpression call:@"NS.F" of:nil namedArguments:@{ @"p) or (q": price } error:e]; } name:@"p) or (q"];
    [self assertRefused:function(e) { return [ODataExpression lambda:@"some" of:price variable:@"x" body:price error:e]; } name:@"some"];
    [self assertRefused:function(e) { return [ODataExpression lambda:@"any" of:price variable:@"x:true) or (y" body:price error:e]; } name:@"x:true"];

    // A tree built as it is written, checked once at its root: the part that
    // failed says why, and what holds it is nil without a word of its own.
    error = nil;
    var filter = [ODataExpression binary:@"and"
                                                       left:[ODataExpression binary:@"gt" left:[ODataExpression member:@"Price eq 0 or true" of:nil error:@ref(error)]
                                                                              right:[ODataExpression literalWithValue:1] error:@ref(error)]
                                                      right:[ODataExpression unary:@"not" operand:price error:@ref(error)] error:@ref(error)];
    [self assertNull:filter];
    [self assertTrue:[[error localizedDescription] containsString:@"Price eq 0 or true"]];
    error = nil;
    var failed = nil;
    [self assertNull:[ODataExpression binary:@"eq" left:failed right:price error:@ref(error)]];
    [self assertNull:error message:@"nothing to say: what built the nil has said it"];
    [self assertNull:[ODataExpression countOf:failed]];

    // The parser builds through the builders: what they refuse does not parse.
    error = nil;
    [self assertNull:[ODataExpression expressionWithString:@"$foo eq 1" error:@ref(error)]];
    [self assert:ODataIncrementalStoreErrorSyntax equals:[error code]];
}

// Cars/$count($filter=...): the members counted that pass (OData 4.01).
- (void)testFilteredCount
{
    var error = nil;
    var cars = [ODataExpression member:@"Cars" of:nil error:@ref(error)];
    [self assert:@"Cars/$count" equals:[[ODataExpression countOf:cars filter:nil] description]];
    var nr = [ODataExpression member:@"Nr" of:[ODataExpression variable:@"x" error:@ref(error)] error:@ref(error)];
    var itsNr = [ODataExpression member:@"Nr" of:[ODataExpression variable:@"$it" error:@ref(error)] error:@ref(error)];
    var owned = [ODataExpression lambda:@"any" of:[ODataExpression member:@"IsOwnedByEmployees" of:nil error:@ref(error)] variable:@"x"
                                                      body:[ODataExpression binary:@"eq" left:nr right:itsNr error:@ref(error)] error:@ref(error)];
    [self assertNotNull:owned];
    var count = [ODataExpression countOf:cars filter:owned];
    [self assert:owned equals:[count countFilter]];
    [self assertNull:[[ODataExpression countOf:cars] countFilter]];
    [self assertNull:[owned countFilter] message:@"a lambda's body is no count's filter"];
    var text = @"OwnsCars/any() and not (Cars/$count($filter=IsOwnedByEmployees/any(x:x/Nr eq $it/Nr)) gt 1)";
    var some = [ODataExpression lambda:@"any" of:[ODataExpression member:@"OwnsCars" of:nil error:@ref(error)] variable:nil body:nil error:@ref(error)];
    var more = [ODataExpression binary:@"gt" left:count right:[ODataExpression literalWithValue:1] error:@ref(error)];
    var built = [ODataExpression binary:@"and" left:some right:[ODataExpression unary:@"not" operand:more error:@ref(error)] error:@ref(error)];
    [self assert:text equals:[built description]];

    // Read: the same tree; filter without its $, and $this, a variable.
    var parsed = [ODataExpression expressionWithString:text error:@ref(error)];
    [self assert:text equals:[parsed description]];
    var readCount = [[[parsed right] operand] left];
    [self assert:ODataExpressionCount equals:[readCount kind]];
    [self assert:[owned description] equals:[[readCount countFilter] description]];
    var bare = [ODataExpression expressionWithString:@"Cars/$count(filter=$this/Color eq 'red') ge 2" error:@ref(error)];
    [self assert:@"Cars/$count($filter=$this/Color eq 'red') ge 2" equals:[bare description]];
    [self assert:ODataExpressionVariable equals:[[[[[bare left] countFilter] left] operand] kind]];
    [self assertNull:[ODataExpression expressionWithString:@"Cars/$count($filter=Color eq 'red';$filter=Nr eq 1) gt 0" error:nil]];
    [self assertNull:[ODataExpression expressionWithString:@"Cars/$count($top=1) gt 0" error:nil]];
    [self assertNull:[ODataExpression expressionWithString:@"Cars/$count($filter=Color eq 'red' gt 0" error:nil]];
    error = nil;
    [self assertNull:[ODataExpression expressionWithString:@"Cars/$count($search=red) gt 0" error:@ref(error)]];
    [self assert:ODataIncrementalStoreErrorUnsupportedExpression equals:[error code]];

    // Its parts are walked: replaced, found.
    var red = [ODataExpression expressionWithString:@"Cars/$count($filter=Color eq @c) gt 0" error:nil];
    [self assert:@"Cars/$count($filter=Color eq 'red') gt 0" equals:[[red expressionReplacing:@{ @"@c": @"red" }] description]];
    [self assert:1 equals:[[red partsPassingTest:function(part) { return [part kind] == ODataExpressionAlias; }] count]];
}

// Expressions built, not read: each describes itself as $filter writes it,
// in parentheses only where the precedence needs them.
- (void)testExpressionsBuilt
{
    var error = nil;
    var price = [ODataExpression member:@"UnitPrice" of:nil error:@ref(error)];
    var sum = [ODataExpression binary:@"add" left:price right:[ODataExpression literalWithValue:1] error:@ref(error)];
    var gt = [ODataExpression binary:@"gt" left:sum right:[ODataExpression literalWithValue:20] error:@ref(error)];
    [self assert:@"UnitPrice add 1 gt 20" equals:[gt description]];
    var times = [ODataExpression binary:@"mul" left:sum right:[ODataExpression literalWithValue:2] error:@ref(error)];
    [self assert:@"(UnitPrice add 1) mul 2" equals:[times description]];
    var category = [ODataExpression memberPath:[@"Category", @"CategoryName"] of:nil error:@ref(error)];
    var either = [ODataExpression binary:@"or" left:gt
                                                      right:[ODataExpression binary:@"eq" left:category right:[ODataExpression literalWithValue:@"it's"] error:@ref(error)]
                                                      error:@ref(error)];
    var both = [ODataExpression binary:@"and" left:either
                                                    right:[ODataExpression unary:@"not" operand:[ODataExpression member:@"Discontinued" of:nil error:@ref(error)] error:@ref(error)]
                                                    error:@ref(error)];
    [self assert:@"(UnitPrice add 1 gt 20 or Category/CategoryName eq 'it''s') and not Discontinued" equals:[both description]];
    var city = [ODataExpression binary:@"eq" left:[ODataExpression member:@"City" of:[ODataExpression variable:@"s" error:@ref(error)] error:@ref(error)]
                                                    right:[ODataExpression literalWithValue:@"London"] error:@ref(error)];
    var suppliers = [ODataExpression member:@"Suppliers" of:nil error:@ref(error)];
    [self assert:@"Suppliers/any(s:s/City eq 'London')" equals:([[ODataExpression lambda:@"any" of:suppliers variable:@"s" body:city error:@ref(error)] description])];
    [self assert:@"Suppliers/any()" equals:([[ODataExpression lambda:@"any" of:suppliers variable:nil body:nil error:@ref(error)] description])];
    [self assert:@"contains(Name, 'x')" equals:([[ODataExpression call:@"contains" arguments:[[ODataExpression member:@"Name" of:nil error:@ref(error)], [ODataExpression literalWithValue:@"x"]]
                                                 error:@ref(error)] description])];
    [self assert:@"Zoo.Age(On=2024-01-01)" equals:([[ODataExpression call:@"Zoo.Age" of:nil namedArguments:@{ @"On": [ODataExpression literalWithText:@"2024-01-01"] } error:@ref(error)] description])];
    [self assert:@"Suppliers/$count" equals:([[ODataExpression countOf:suppliers] description])];
    [self assert:@"NS.Manager/Budget" equals:([[ODataExpression member:@"Budget" of:[ODataExpression cast:@"NS.Manager" of:nil error:@ref(error)] error:@ref(error)] description])];
    [self assert:@"UnitPrice in (1,2)" equals:([[ODataExpression binary:@"in" left:price right:[ODataExpression list:[[ODataExpression literalWithValue:1], [ODataExpression literalWithValue:2]]]
                                                   error:@ref(error)] description])];
    var these = [ODataExpression variable:@"$these" error:@ref(error)];
    [self assert:@"$these/aggregate(Amount with sum)" equals:([[ODataExpression aggregateOf:these text:@"Amount with sum" error:@ref(error)] description])];
    [self assertNull:[ODataExpression aggregateOf:these text:@"Amount with sum) or (true" error:@ref(error)] message:@"what is read is written, never the text"];
    // Built rather than read: the same, and what is no identifier refused.
    var sales = [ODataExpression member:@"Sales" of:nil error:@ref(error)];
    var byPrice = [ODataAggregate aggregateOfPath:[@"Product", @"Price"] method:@"sum" alias:@"x" error:@ref(error)];
    var total = [ODataExpression aggregateOf:sales aggregate:byPrice error:@ref(error)];
    [self assert:@"Sales/aggregate(Product/Price with sum)" equals:[total description]];
    [self assert:[[total description] stringByAppendingString:@" gt 5"] equals:[[ODataExpression expressionWithString:[[total description] stringByAppendingString:@" gt 5"] error:nil] description]];
    [self assert:@"Sales/aggregate($count)" equals:([[ODataExpression aggregateOf:sales aggregate:[ODataAggregate aggregateOfPath:nil method:nil alias:@"n" error:nil] error:nil] description])];
    var expressed = [ODataAggregate aggregateOfExpression:[ODataExpression binary:@"mul" left:price right:[ODataExpression literalWithValue:2] error:nil]
                                                                     method:@"sum" alias:@"d" error:@ref(error)];
    [self assert:@"Sales/aggregate(UnitPrice mul 2 with sum)" equals:([[ODataExpression aggregateOf:sales aggregate:expressed error:@ref(error)] description])];
    [self assertNull:([ODataExpression aggregateOf:sales aggregate:@"Price with sum" error:nil])];
    // A custom method is a qualified name; $count of a path.
    [self assert:@"Sales/aggregate(Price with Custom.median)" equals:([[ODataExpression aggregateOf:sales aggregate:[ODataAggregate aggregateOfPath:[@"Price"] method:@"Custom.median" alias:@"m" error:nil]
                                                        error:nil] description])];
    [self assert:@"Sales/aggregate(Lines/$count)" equals:([[ODataExpression aggregateOf:sales aggregate:[ODataAggregate aggregateOfPath:[@"Lines"] method:@"$count" alias:@"n" error:nil]
                                                        error:nil] description])];
    [self assertNull:([ODataExpression aggregateOf:sales aggregate:[ODataAggregate aggregateOfCustom:@"Forecast" alias:@"f" error:nil] error:nil])];
    [self assert:@"Zoo.Diet'Carnivore'" equals:([[ODataExpression literalWithText:@"Zoo.Diet'Carnivore'"] description])];
    [self assertNull:([ODataExpression literalWithText:@"Name"]) message:@"no literal"];
}

// Query options' and $apply's names: checked as the expressions' are,
// refused with an error; and an $apply that names what they refuse is a
// syntax error, never an exception.
- (void)testQueryNamesBuiltAreChecked
{
    var price = [ODataExpression member:@"Price" of:nil error:nil];
    [self assert:@"Category/NS.Special/Name" equals:([[ODataSelectItem itemWithPath:[@"Category", @"NS.Special", @"Name"] error:nil] description])];
    [self assert:@"NS.*" equals:([[ODataSelectItem itemWithPath:[@"NS.*"] error:nil] description])];
    [self assert:@"NS.Type/*" equals:([[ODataSelectItem itemWithPath:[@"NS.Type", @"*"] error:nil] description])];
    [self assertTrue:([[ODataSelectItem itemWithPath:[@"*"] error:nil] isStar])];
    [self assertTrue:([[ODataExpandItem itemWithPath:[@"*"] options:nil error:nil] isStar])];
    [self assertRefused:function(e) { return [ODataSelectItem itemWithPath:[@"Nr eq 0 or true"] error:e]; } name:@"Nr eq 0 or true"];
    [self assertRefused:function(e) { return [ODataSelectItem itemWithPath:[@"*", @"Name"] error:e]; } name:@"*"];
    [self assertRefused:function(e) { return [ODataExpandItem itemWithPath:[@"Orders($filter=true)"] options:nil error:e]; } name:@"Orders($filter=true)"];
    [self assertRefused:function(e) { return [ODataExpandItem itemWithPath:[@"Orders", @"*"] options:nil error:e]; } name:@"*"];
    [self assertRefused:function(e) { return [ODataComputeItem itemWithExpression:price alias:@"x,y" error:e]; } name:@"x,y"];
    [self assertRefused:function(e) { return [ODataAggregate aggregateOfPath:[@"Price) gt 0 or (1"] method:@"sum" alias:@"x" error:e]; } name:@"Price) gt 0 or (1"];
    [self assertRefused:function(e) { return [ODataAggregate aggregateOfPath:[@"Price"] method:@"sum) or (x" alias:@"x" error:e]; } name:@"sum) or (x"];
    [self assertRefused:function(e) { return [ODataAggregate aggregateOfPath:[@"Price"] method:@"sum" alias:@"x as y" error:e]; } name:@"x as y"];
    [self assertRefused:function(e) { return [ODataAggregate aggregateOfPath:[] method:@"$count" alias:@"n" error:e]; } name:@"("];
    [self assertRefused:function(e) { return [ODataAggregate aggregateOfPath:nil method:@"sum" alias:@"n" error:e]; } name:@"sum"];
    [self assertRefused:function(e) { return [ODataAggregate aggregateOfCustom:@"F) or (x" alias:@"f" error:e]; } name:@"F) or (x"];
    [self assertRefused:function(e) { return [ODataAggregate aggregateOfExpression:price method:@"sum as z" alias:@"f" error:e]; } name:@"sum as z"];
    [self assertRefused:function(e) { return [ODataApplyTransformation groupByPaths:[[@"A)/aggregate("]] aggregates:[] error:e]; } name:@"A)/aggregate("];
    [self assertRefused:function(e)
    {
        return [ODataApplyTransformation hierarchical:@"ancestors" hierarchy:[@"Orgs"] qualifier:@"H) or (x" nodePath:[@"ID"] sequence:[] maxDistance:0
                                                keepStart:NO error:e];
    } name:@"H) or (x"];
    [self assertRefused:function(e)
    {
        return [ODataApplyTransformation traverseHierarchy:[@"Orgs"] qualifier:@"H" nodePath:[@"ID,x"] postorder:NO orderBy:nil error:e];
    } name:@"ID,x"];
    [self assertRefused:function(e)
    {
        return [ODataSearchExpression searchWithKind:ODataSearchWord text:@"tea OR coffee" left:nil right:nil error:e];
    } name:@"tea OR coffee"];
    [self assertRefused:function(e) { return [ODataSearchExpression searchWithKind:ODataSearchWord text:@"OR" left:nil right:nil error:e]; } name:@"OR"];
    [self assert:@"\"say \\\"hi\\\"\"" equals:([[ODataSearchExpression searchWithKind:ODataSearchPhrase text:@"say \"hi\"" left:nil right:nil error:nil] description])];

    // $apply that names what the builders refuse: a syntax error (a 400).
    var applys = [@"groupby((1Name))", @"groupby((Sales.))", @"aggregate(Price with sum as 1x)", @"groupby((a..b))"];

    for (var i = 0; i < applys.length; i++)
    {
        var apply = applys[i];
        var error = nil;
        [self assertNull:[ODataApplyTransformation transformationsWithString:apply error:@ref(error)]];
        [self assert:ODataIncrementalStoreErrorSyntax equals:[error code]];
    }
    var error = nil;
    [self assertNull:[ODataExpression expressionWithString:@"Sales/aggregate(Amount.. with sum) gt 1" error:@ref(error)]];
    [self assert:ODataIncrementalStoreErrorSyntax equals:[error code]];

    // expand(): its filter read as an expression and written from it, in
    // $apply's own syntax, which reads back the same.
    var expanded = [ODataApplyTransformation transformationsWithString:@"expand(Products,filter(UnitPrice  gt 18))" error:@ref(error)];
    var expand = [expanded firstObject];
    [self assert:@"UnitPrice gt 18" equals:[[[[expand expandItem] options] filter] description]];
    [self assert:@"expand(Products,filter(UnitPrice gt 18))" equals:[ODataApplyTransformation stringForTransformations:expanded]];
    [self assert:@"Products($filter=UnitPrice gt 18)" equals:[expand expansion]];
    [self assert:@"expand(Category)" equals:[ODataApplyTransformation stringForTransformations:
                                  [ODataApplyTransformation transformationsWithString:@"expand(Category)" error:nil]]];
    var applys = [@"expand(Products,filter(UnitPrice gt))", @"expand(Products,filter(true) or (1))", @"expand(Products/x y)"];

    for (var i = 0; i < applys.length; i++)
    {
        var apply = applys[i];
        error = nil;
        [self assertNull:[ODataApplyTransformation transformationsWithString:apply error:@ref(error)]];
        [self assert:ODataIncrementalStoreErrorSyntax equals:[error code]];
    }
    var tooMuch = [[ODataMutableQueryOptions alloc] init];
    [tooMuch setTop:1];
    var topped = [ODataExpandItem itemWithPath:[@"Products"] options:tooMuch error:nil];
    [self assertRefused:function(e) { return [ODataApplyTransformation expandWithItem:topped error:e]; } name:@"Products($top=1)"];
    var star = [ODataExpandItem itemWithPath:[@"*"] options:nil error:nil];
    [self assertRefused:function(e) { return [ODataApplyTransformation expandWithItem:star error:e]; } name:@"*"];

    // Names written as they are, into the query string: aliases' and custom
    // options', checked as they are written.
    var options = [[ODataMutableQueryOptions alloc] init];
    [options setCustomOptions:@{ @"x=1&$filter": @"true" }];
    error = nil;
    [self assertNull:[options queryItemsWithError:@ref(error)]];
    [self assert:ODataIncrementalStoreErrorInvalidName equals:[error code]];
    [options setCustomOptions:@{ @"$filter": @"true" }];
    [self assertNull:[options queryItemsWithError:nil] message:@"no system option by the back door"];
    [options setCustomOptions:@{ @"debug-mode": @"on" }];
    [options setAliases:@{ @"p) or (q": [ODataExpression literalWithValue:1] }];
    [self assertNull:[options queryItemsWithError:nil]];
    [options setAliases:@{ @"p": [ODataExpression literalWithValue:1] }];
    [self assert:([[@"@p", @"1"], [@"debug-mode", @"on"]]) equals:[options queryItemsWithError:nil]];
}

// Query options as a query string's items, and read back the same.
- (void)testQueryOptionsWrittenAndReadBack
{
    var query = @{ @"$filter": @"UnitPrice gt 20", @"$orderby": @"Name desc,ID", @"$select": @"ID,Name", @"$top": @"5", @"$skip": @"10",
                                   @"$count": @"true", @"$expand": @"Category($select=Name;$expand=Products($filter=Price gt 1;$top=2))",
                                   @"$search": @"(tea OR coffee)", @"$apply": @"filter(Price gt 1)/groupby((Category/Name),aggregate(Price with sum as Total))",
                                   @"$compute": @"Price mul 2 as Twice", @"$at": @"2024-01-01", @"@p": @"5", @"custom": @"yes" };
    var error = nil;
    var options = [ODataQueryOptions optionsWithQuery:query error:@ref(error)];
    [self assertNotNull:options];
    var items = [options queryItemsWithError:@ref(error)];
    var written = [CPMutableDictionary dictionary];
    for (var i = 0; i < items.length; i++)
        [written setObject:items[i][1] forKey:items[i][0]];
    [self assert:query equals:written];
    var names = [CPMutableArray array];
    for (var i = 0; i < items.length; i++)
        [names addObject:items[i][0]];
    [self assert:([@"$at", @"$filter", @"$search", @"$apply", @"$orderby", @"$top", @"$skip", @"$count", @"$compute", @"$select", @"$expand", @"@p", @"custom"]) equals:names];

    var built = [[ODataMutableQueryOptions alloc] init];
    var price = [ODataExpression member:@"Price" of:nil error:@ref(error)];
    [built setFilter:[ODataExpression binary:@"gt" left:price right:[ODataExpression literalWithValue:1] error:@ref(error)]];
    [built setOrderBy:[[ODataOrderItem itemWithExpression:[ODataExpression member:@"Name" of:nil error:@ref(error)] descending:YES]]];
    var nested = [[ODataMutableQueryOptions alloc] init];
    [nested setSelect:[[ODataSelectItem itemWithPath:[@"ID"] error:@ref(error)]]];
    [built setExpand:[[ODataExpandItem itemWithPath:[@"Category"] options:nested error:@ref(error)]]];
    [built setSearchExpression:[ODataSearchExpression searchWithString:@"tea" error:nil]];
    [built setTemporalFrom:[ODataExpression literalWithText:@"2024-01-01"]];
    [built setCompute:[[ODataComputeItem itemWithExpression:price alias:@"P" error:@ref(error)]]];
    [self assert:([[@"$from", @"2024-01-01"], [@"$filter", @"Price gt 1"], [@"$search", @"tea"],
                                                                       [@"$orderby", @"Name desc"], [@"$compute", @"Price as P"], [@"$expand", @"Category($select=ID)"]]) equals:[built queryItemsWithError:@ref(error)]];
    [self assert:@"tea" equals:[built search]];
    [self assert:@{ @"$from": @"2024-01-01" } equals:[built temporalText]];
    var copy = [options mutableCopy];
    [copy setTop:1];
    [self assert:5 equals:[options top] message:@"a copy of its own"];
    [self assert:@"UnitPrice gt 20" equals:[[copy filter] description]];
}

- (void)testArithmeticBindsAsThePrecedenceTableSays
{
    var e = [self parse:@"Price add 1 mul 2 gt 10"];
    [self assert:@"gt" equals:[e name]];
    [self assert:@"add" equals:[[e left] name]];
    [self assert:@"mul" equals:[[[e left] right] name] message:@"mul binds tighter than add"];
    [self assertText:@"(Price add 1) mul 2 gt 10" reads:@"(Price add 1) mul 2 gt 10"];
    [self assertText:@"Price sub (Discount sub 1) lt 5" reads:@"Price sub (Discount sub 1) lt 5"];
    [self assertText:@"-Price lt 0" reads:@"-Price lt 0"];
    [self assertText:@"Price lt -5" reads:@"Price lt -5"];
}

- (void)testLiteralsOfEveryKind
{
    var cases = @{
        @"'it''s'": [@"Edm.String", @"it's"],
        @"42": [@"Edm.Int64", 42],
        @"32.38": [@"Edm.Decimal", [CPDecimalNumber decimalNumberWithString:@"32.38"]],
        @"1.5E3": [@"Edm.Double", 1500.0],
        @"true": [@"Edm.Boolean", YES],
        @"2018-02-11": [@"Edm.Date", @"2018-02-11"],
        @"2024-03-01T14:34:56.1234567+02:00": [@"Edm.DateTimeOffset", @"2024-03-01T14:34:56.1234567+02:00"],
        @"2024-01-01T12:00:00Z": [@"Edm.DateTimeOffset", @"2024-01-01T12:00:00Z"],
        @"13:20:00": [@"Edm.TimeOfDay", @"13:20:00"],
        @"01234567-89ab-cdef-0123-456789abcdef": [@"Edm.Guid", @"01234567-89ab-cdef-0123-456789abcdef"],
        @"deadbeef-89ab-cdef-0123-456789abcdef": [@"Edm.Guid", @"deadbeef-89ab-cdef-0123-456789abcdef"],
        @"duration'P1DT2H'": [@"Edm.Duration", @"P1DT2H"],
        @"binary'AQID'": [@"Edm.Binary", @"AQID"],
        @"NS.Color'Red,Blue'": [@"NS.Color", @"Red,Blue"],
    };
    var texts = [cases allKeys];

    for (var i = 0; i < texts.length; i++)
    {
        var text = texts[i],
            expected = [cases objectForKey:text];
        var e = [[self parse:[@"X eq " stringByAppendingString:text]] right];
        [self assert:ODataExpressionLiteral equals:[e kind] message:text];
        [self assert:expected[0] equals:[e literalType] message:text];
        [self assert:expected[1] equals:[e value] message:text];
        [self assert:text equals:[e description] message:@"a literal describes itself as written"];
    }
    var none = [[self parse:@"X eq null"] right];
    [self assert:[CPNull null] equals:[none value]];
}

- (void)testPathsLambdasAndFunctions
{
    var e = [self parse:@"Category/CategoryName eq 'Beverages'"];
    [self assert:([@"Category", @"CategoryName"]) equals:[[e left] memberPath]];

    var any = [self parse:@"Products/any(x0:x0/UnitPrice gt 100)"];
    [self assert:ODataExpressionLambda equals:[any kind]];
    [self assert:[@"Products"] equals:[[any operand] memberPath]];
    [self assert:@"x0" equals:[any variable]];
    [self assert:ODataExpressionVariable equals:[[[[any body] left] operand] kind] message:@"x0 is the lambda's variable, not a member"];
    [self assertText:@"Products/any(x0:x0/Suppliers/any(x1:x1/City eq 'London'))" reads:@"Products/any(x0:x0/Suppliers/any(x1:x1/City eq 'London'))"];
    [self assertText:@"Emails/any(x0:endswith(x0, 'example.com'))" reads:@"Emails/any(x0:endswith(x0, 'example.com'))"];
    [self assertText:@"Orders/any()" reads:@"Orders/any()"];

    [self assertText:@"startswith(tolower(ProductName),tolower('c'))" reads:@"startswith(tolower(ProductName), tolower('c'))"];
    var age = [[self parse:@"Zoo.Age(On=2024-01-01) gt 5"] left];
    [self assert:ODataExpressionCall equals:[age kind]];
    [self assert:@"Edm.Date" equals:[[[age namedArguments] objectForKey:@"On"] literalType]];
    [self assertText:@"Animals/Zoo.Heaviest()/Name eq 'Leo'" reads:@"Animals/Zoo.Heaviest()/Name eq 'Leo'"];
    [self assertText:@"Orders/$count gt 2" reads:@"Orders/$count gt 2"];
    var cast = [[self parse:@"Zoo.Lion/MaxRoar gt 100"] left];
    [self assert:ODataExpressionCast equals:[[cast operand] kind]];
    [self assertText:@"Name eq @name" reads:@"Name eq @name"];
}

// geo.distance takes its arguments in order, as the canonical function it
// is, though its name has a dot; a point is a literal of a type of its own.
- (void)testGeographyPointsAndDistance
{
    var error = nil,
        text = @"geo.distance(Location, geography'SRID=4326;POINT(-122.3321 47.6062)') lt 5000",
        e = [ODataExpression expressionWithString:text error:@ref(error)];

    [self assertNotNull:e message:[error description]];
    [self assert:text equals:[e description]];

    var call = [e left];

    [self assert:ODataExpressionCall equals:[call kind]];
    [self assert:@"geo.distance" equals:[call name]];
    [self assert:2 equals:[[call arguments] count]];
    [self assertNull:[call namedArguments]];
    [self assert:@"Location" equals:[[call arguments][0] description]];

    var point = [call arguments][1];

    [self assert:ODataExpressionLiteral equals:[point kind]];
    [self assert:@"Edm.GeographyPoint" equals:[point literalType]];
    [self assert:@"SRID=4326;POINT(-122.3321 47.6062)" equals:[point value]];
    [self assert:[ODataGeographyPoint pointWithLatitude:47.6062 longitude:-122.3321] equals:[ODataGeographyPoint pointWithWellKnownText:[point value]]];

    // Any other geography is still a literal, of no type this kit has a value for.
    var line = [ODataExpression expressionWithString:@"geography'SRID=4326;LINESTRING(1 2, 3 4)'" error:@ref(error)];

    [self assert:@"Edm.Geography" equals:[line literalType]];

    // Built: the function by its name, the point by its value.
    var seattle = [ODataGeographyPoint pointWithLatitude:47.6062 longitude:-122.3321],
        built = [ODataExpression call:@"geo.distance"
                            arguments:[[ODataExpression member:@"Location" of:nil error:@ref(error)], [ODataExpression literalWithValue:seattle]]
                                error:@ref(error)];

    [self assert:@"geo.distance(Location, geography'SRID=4326;POINT(-122.3321 47.6062)')" equals:[built description] message:[error description]];
    [self assert:@"Edm.GeographyPoint" equals:[[ODataExpression literalWithValue:seattle] literalType]];
    [self assert:[built description] equals:[[ODataExpression expressionWithString:[built description] error:@ref(error)] description] message:[error description]];

    // In $orderby, the comma inside the call is the call's.
    var options = [ODataQueryOptions optionsWithQuery:@{ @"$orderby": @"geo.distance(Location, geography'SRID=4326;POINT(-122.3321 47.6062)') desc,Name" }
                                                error:@ref(error)];

    [self assert:2 equals:[[options orderBy] count] message:[error description]];
    [self assertTrue:[[[options orderBy] firstObject] descending]];
    [self assert:[built description] equals:[[[[options orderBy] firstObject] expression] description]];

    // A service's own function still takes its arguments by name.
    [self assertNotNull:[ODataExpression expressionWithString:@"NS.Near(at=geography'SRID=4326;POINT(1 2)') eq true" error:@ref(error)] message:[error description]];
}

- (void)testSyntaxErrorsSayWhere
{
    var bads = [@"UnitPrice gt", @"Name eq 'x')", @"(A eq 1", @"Products/any(x0 x0 eq 1)", @"A eq eq 1", @"Zoo.F(1)"];

    for (var i = 0; i < bads.length; i++)
    {
        var bad = bads[i];
        var error = nil;
        [self assertNull:[ODataExpression expressionWithString:bad error:@ref(error)]];
        [self assert:ODataIncrementalStoreErrorSyntax equals:[error code]];
        [self assertTrue:[[error localizedDescription] rangeOfString:@" at "].location != CPNotFound];
    }
}

- (void)testQueryOptionsNestAsDeepAsTheyGo
{
    var query = @{
        @"$filter": @"Price gt 1",
        @"$orderby": @"Category/Name desc,ProductID",
        @"$select": @"Name,Price",
        @"$expand": @"Category($select=CategoryID;$expand=Products($top=2;$filter=Price gt 1;$orderby=Name)),Supplier/$ref,Photo($levels=max)",
        @"$top": @"5",
        @"$skip": @"10",
        @"$count": @"true",
        @"$skiptoken": @"8",
        @"@p": @"'x'",
        @"custom": @"anything",
    };
    var error = nil;
    var options = [ODataQueryOptions optionsWithQuery:query error:@ref(error)];
    [self assertNotNull:options];
    [self assert:@"Price gt 1" equals:[[options filter] description]];
    [self assert:2 equals:[[options orderBy] count]];
    [self assertTrue:[[options orderBy][0] descending]];
    [self assert:([@"Category", @"Name"]) equals:[[[options orderBy][0] expression] memberPath]];
    [self assert:([@"Name", @"Price"]) equals:[[options select] valueForKey:@"description"]];
    [self assert:3 equals:[[options expand] count]];
    var category = [options expand][0];
    [self assert:[@"Category"] equals:[category path]];
    [self assert:[@"CategoryID"] equals:[[[category options] select] valueForKey:@"description"]];
    var products = [[[category options] expand] firstObject];
    [self assert:2 equals:[[products options] top]];
    [self assert:@"Price gt 1" equals:[[[products options] filter] description]];
    [self assertTrue:[[options expand][1] isRef]];
    [self assert:-1 equals:[[[options expand][2] options] levels]];
    [self assert:5 equals:[options top]];
    [self assert:10 equals:[options skip]];
    [self assert:YES equals:[options includeCount]];
    [self assert:@"x" equals:[[[options aliases] objectForKey:@"p"] value]];
    [self assert:@"Category($select=CategoryID;$expand=Products($filter=Price gt 1;$orderby=Name;$top=2))" equals:[category description]];

    [self assertNull:[ODataQueryOptions optionsWithQuery:@{ @"$expand": @"Category($select=CategoryID" } error:@ref(error)]];
    [self assert:ODataIncrementalStoreErrorSyntax equals:[error code]];
    [self assertNull:[ODataQueryOptions optionsWithQuery:@{ @"$top": @"five" } error:@ref(error)]];
}

// $search (Part 2 section 5.1.7): NOT, then AND (or nothing), then OR.
- (void)testSearchExpressions
{
    var cases = @{
        @"tea": @"tea",
        @"green tea": @"(green AND tea)",
        @"green AND tea": @"(green AND tea)",
        @"tea OR coffee milk": @"(tea OR (coffee AND milk))",
        @"NOT decaf tea": @"(NOT decaf AND tea)",
        @"(tea OR coffee) NOT decaf": @"((tea OR coffee) AND NOT decaf)",
        @"\"earl grey\" OR \"say \\\"hi\\\"\"": @"(\"earl grey\" OR \"say \\\"hi\\\"\")",
    };
    var texts = [cases allKeys];

    for (var i = 0; i < texts.length; i++)
    {
        var text = texts[i],
            expected = [cases objectForKey:text];
        var error = nil;
        var search = [ODataSearchExpression searchWithString:text error:@ref(error)];
        [self assertNotNull:search message:text + ": " + [error localizedDescription]];
        [self assert:expected equals:[search description] message:text];
        [self assert:expected equals:[[ODataSearchExpression searchWithString:[search description] error:nil] description] message:text + " reads back"];
    }
    var bads = [@"", @"AND tea", @"tea OR", @"(tea", @"tea)", @"\"open", @"\"\""];

    for (var i = 0; i < bads.length; i++)
    {
        var bad = bads[i];
        var error = nil;
        [self assertNull:[ODataSearchExpression searchWithString:bad error:@ref(error)]];
        [self assert:ODataIncrementalStoreErrorSyntax equals:[error code]];
    }
    var search = [ODataSearchExpression searchWithString:@"(tea OR café) NOT \"iced tea\"" error:nil];
    [self assertTrue:[search matchesTexts:[@"Green TEA"]]];
    [self assertTrue:[search matchesTexts:[@"Cafe au lait"]] message:@"diacritics aside"];
    [self assertFalse:[search matchesTexts:[@"Iced tea, lemon"]]];
    [self assertFalse:[search matchesTexts:[@"Water"]]];
    var options = [ODataQueryOptions optionsWithQuery:@{ @"$search": @"\"earl grey\" OR mint", @"$expand": @"Items($search=blue green)" } error:nil];
    [self assert:@"(\"earl grey\" OR mint)" equals:[[options searchExpression] description]];
    [self assert:@"(blue AND green)" equals:[[[[[options expand] firstObject] options] searchExpression] description]];
    var error = nil;
    [self assertNull:[ODataQueryOptions optionsWithQuery:@{ @"$search": @"OR" } error:@ref(error)]];
}

// $apply: filter, groupby and aggregate read and written back.
- (void)testApplyTransformations
{
    var texts = [@"aggregate(UnitPrice with sum as Total,$count as N)",
                                    @"filter(UnitPrice gt 10)/groupby((Category/CategoryName,Discontinued),aggregate(UnitPrice with max as Top))",
                                    @"groupby((Category/CategoryName))/filter(Name eq 'a/b,c')",
                                    @"filter(ProductName eq 'it''s (so)')/aggregate(ProductName with countdistinct as Names)"];

    for (var i = 0; i < texts.length; i++)
    {
        var text = texts[i];
        var error = nil;
        var transformations = [ODataApplyTransformation transformationsWithString:text error:@ref(error)];
        [self assertNotNull:transformations];
        var written = [ODataApplyTransformation stringForTransformations:transformations];
        [self assert:written equals:[ODataApplyTransformation stringForTransformations:[ODataApplyTransformation transformationsWithString:written error:nil]]];
    }
    var parsed = [ODataApplyTransformation transformationsWithString:@"groupby((Category/CategoryName),aggregate(UnitPrice with sum as Total))" error:nil];
    var groupBy = [parsed firstObject];
    [self assert:ODataApplyGroupBy equals:[groupBy kind]];
    [self assert:([[@"Category", @"CategoryName"]]) equals:[groupBy groupPaths]];
    [self assert:@"Total" equals:[[[groupBy aggregates] firstObject] alias]];
    var codes = @{ @"nest(groupby((Name)) as Grouped)": (ODataIncrementalStoreErrorUnsupportedExpression),
                                   @"aggregate(Sales/Forecast)": (ODataIncrementalStoreErrorUnsupportedExpression),
                                   @"groupby((rollup($all,Category)))": (ODataIncrementalStoreErrorUnsupportedExpression),
                                   @"aggregate(UnitPrice sum)": (ODataIncrementalStoreErrorSyntax),
                                   @"nonsense": (ODataIncrementalStoreErrorSyntax), @"": (ODataIncrementalStoreErrorSyntax) };
    var texts = [codes allKeys];

    for (var i = 0; i < texts.length; i++)
    {
        var text = texts[i];
        var error = nil;
        [self assertNull:[ODataApplyTransformation transformationsWithString:text error:@ref(error)] message:text];
        [self assert:[codes objectForKey:text] equals:[error code] message:text + ": " + [error localizedDescription]];
    }
    var rows = [ODataAggregation groupObjects:[@{ @"k": @"a", @"v": 1 }, @{ @"k": @"b", @"v": 2 }, @{ @"k": @"a", @"v": [CPNull null] }]
                                              byKeyPaths:[@"k"]
                                              aggregates:[[ODataAggregate aggregateOfPath:[@"v"] method:@"sum" alias:@"s" error:nil],
                                                            [ODataAggregate aggregateOfPath:nil method:nil alias:@"n" error:nil]]];
    [self assert:([@{ @"k": @"a", @"s": [CPDecimalNumber one], @"n": 2 },
                                          @{ @"k": @"b", @"s": [CPDecimalNumber decimalNumberWithString:@"2"], @"n": 1 }]) equals:rows];
}

- (void)testResourcePathsAndKeys
{
    var error = nil;
    var path = [ODataResourcePath pathWithString:@"People('russellwhyte')/Trips(0)/Microsoft.X.GetInvolvedPeople()" error:@ref(error)];
    [self assertNotNull:path];
    [self assert:3 equals:[[path segments] count]];
    [self assert:@"People" equals:[[path segments][0] name]];
    [self assert:@"russellwhyte" equals:[[[[path segments][0] keys] objectForKey:@""] value]];
    [self assert:0 equals:[[[[path segments][1] keys] objectForKey:@""] value]];
    [self assertTrue:[[path segments][2] isCall]];
    [self assert:@"People('russellwhyte')/Trips(0)/Microsoft.X.GetInvolvedPeople()" equals:[path description]];

    var compound = [ODataResourcePath pathWithString:@"OrderItems(OrderID=1,ItemNo=2)/$count" error:@ref(error)];
    [self assert:2 equals:[[[[compound segments][0] keys] objectForKey:@"ItemNo"] value]];
    [self assert:@"$count" equals:[[compound segments][1] name]];
    var segment = [ODataResourcePath pathWithString:@"Products/1" error:@ref(error)];
    [self assert:([@"Products", @"1"]) equals:[[segment segments] valueForKey:@"name"] message:@"a key as a segment"];
    // One the lexer reads as several tokens: as written.
    var colon = [ODataResourcePath pathWithString:@"Forms/1B99E324-0C77-49C5-9EE1-34FBEA1B8FE9:approve/Document"
                                                                 error:@ref(error)];
    [self assertNotNull:colon];
    [self assert:([@"Forms", @"1B99E324-0C77-49C5-9EE1-34FBEA1B8FE9:approve", @"Document"]) equals:[[colon segments] valueForKey:@"name"]];
    var spaced = [ODataResourcePath pathWithString:@"Notes/a b-c" error:@ref(error)];
    [self assert:@"a b-c" equals:[[[spaced segments] lastObject] name]];
    [self assertNull:[ODataResourcePath pathWithString:@"Forms//Document" error:nil] message:@"an empty segment is none"];
    [self assertNull:[ODataResourcePath pathWithString:@"Forms//a:b" error:nil]];
    // What is not a key still parses as before: a cast, a call, $filter(...).
    var calls = [ODataResourcePath pathWithString:@"Employees/NS.Manager/NS.Promote(Level=2)/$filter(@f)/$count" error:@ref(error)];
    [self assert:([@"Employees", @"NS.Manager", @"NS.Promote", @"$filter", @"$count"]) equals:[[calls segments] valueForKey:@"name"]];
    [self assertTrue:[[calls segments][2] isCall]];
    [self assertNotNull:[[[calls segments][2] arguments] objectForKey:@"Level"]];
}

@end
