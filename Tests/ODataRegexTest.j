/*
 * ODataRegexTest.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Tests/ODataRegexTests.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Regular expressions as trees: read in one dialect, written in another,
// exactly or not at all.
//
// PORT: MATCHES is CPPredicate's here, a RegExp with the flag s, where
// ODataKit's is ICU's (ODataRegex.j). What a test expects of a pattern
// written for MATCHES, or read as one, is that dialect's; what a pattern
// finds is the same, and is asked of CPPredicate as ODataKit asks
// NSPredicate.

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>

@import "../ODataKit/ODataError.j"
@import "../ODataKit/ODataRegex.j"

@implementation ODataRegexTest : OJTestCase

- (CPString)write:(CPString)pattern from:(int)from to:(int)to
{
    var error = nil,
        r = [ODataRegex regexWithString:pattern dialect:from error:@ref(error)];

    [self assertNotNull:r message:pattern + @": " + error];

    var written = [r stringInDialect:to error:@ref(error)];

    [self assertNotNull:written message:pattern + @": " + error];

    return written;
}

- (CPError)refusalOf:(CPString)pattern from:(int)from to:(int)to
{
    var error = nil,
        r = [ODataRegex regexWithString:pattern dialect:from error:@ref(error)];

    if (!r)
        return error;

    [self assertNull:[r stringInDialect:to error:@ref(error)] message:pattern];

    return error;
}

// ECMAScript as MATCHES reads it: each difference spelled out.
// PORT: the one difference is ".", and that a / needs no backslash.
- (void)testECMAScriptAsICU
{
    var expected = [
            [@"^ab$", @"^ab$"],
            [@"a.b", @"a[^\\n\\r\\u2028\\u2029]b"],
            [@"\\d+", @"\\d+"],
            [@"\\W", @"\\W"],
            [@"[\\d_]", @"[\\d_]"],
            [@"[^\\d]", @"[^\\d]"],
            [@"a{2,}?", @"a{2,}?"],
            [@"(?:ab|cd)*", @"(?:ab|cd)*"],
            [@"(a)(?=b)(?!c)(?<=a)(?<!d)", @"(a)(?=b)(?!c)(?<=a)(?<!d)"],
            [@"\\x41\\u00e9\\n", @"Aé\\n"],
            [@"a{", @"a\\{"],
            [@"[]", @"(?!)"],
            [@"[^]", @"."],
            [@"\\.\\*\\/", @"\\.\\*/"],
            [@"\\bx", @"\\bx"]
        ];

    for (var i = 0; i < expected.length; i++)
        [self assert:expected[i][1] equals:[self write:expected[i][0] from:ODataRegexECMAScript to:ODataRegexMatches] message:expected[i][0]];
}

// What an ECMAScript pattern finds, as MATCHES then finds it: the answers
// are ECMAScript's (RegExp.prototype.test, no flags).
- (void)testECMAScriptPatternsFindWhatECMAScriptFinds
{
    var cases = [
            [@"b", @"abc", YES], [@"^b", @"abc", NO], [@"^a", @"abc", YES],
            [@"a.c", @"a\nc", NO], [@"a.c", @"abc", YES], [@"a.c", @"a c", NO],
            [@"^b$", @"a\nb", NO], [@"c$", @"abc\n", NO], [@"c$", @"abc", YES],
            [@"\\d", @"٣", NO], [@"\\d", @"x7", YES], [@"\\w", @"é", NO],
            [@"\\s", @" ", YES], [@"\\s", @"﻿", YES],
            [@"\\bfoo\\b", @"a foo b", YES], [@"\\bfoo\\b", @"afoob", NO], [@"\\bfoo\\b", @"éfooé", YES],
            [@"x{2,3}", @"axxb", YES], [@"x{2,3}", @"axb", NO],
            [@"\\n", @"a\r\nb", YES], [@"^$", @"", YES], [@"a|^b", @"cb", NO]
        ];

    for (var i = 0; i < cases.length; i++)
    {
        var c = cases[i],
            error = nil,
            r = [ODataRegex regexWithString:c[0] dialect:ODataRegexECMAScript error:@ref(error)],
            matches = [[r anywhere] stringInDialect:ODataRegexMatches error:@ref(error)];

        [self assertNotNull:matches message:c[0] + @": " + error];

        var found = [[CPPredicate predicateWithFormat:@"SELF MATCHES %@", matches] evaluateWithObject:c[1]],
            message = @"/" + c[0] + @"/.test(" + JSON.stringify(c[1]) + @"), as " + matches;

        [self assert:c[2] equals:!!found message:message];
        // PORT: and here ECMAScript itself can be asked.
        [self assert:new RegExp(c[0]).test(c[1]) equals:!!found message:message];
    }
}

// MATCHES as ECMAScript: what reads alike, and what does not.
// PORT: all of it reads alike but ".", and ICU's own syntax is not read.
- (void)testICUAsECMAScript
{
    [self assert:@"a[\\s\\S]b" equals:[self write:@"a.b" from:ODataRegexMatches to:ODataRegexECMAScript]];
    [self assert:@"^ab$" equals:[self write:@"^ab$" from:ODataRegexMatches to:ODataRegexECMAScript]];
    [self assert:@"[0-9]{3}" equals:[self write:@"[0-9]{3}" from:ODataRegexMatches to:ODataRegexECMAScript]];
    [self assert:@"a☺" equals:[self write:@"a\\u263A" from:ODataRegexMatches to:ODataRegexECMAScript]];

    var whole = [[[ODataRegex regexWithString:@"ab|c" dialect:ODataRegexMatches error:nil] whole] stringInDialect:ODataRegexECMAScript error:nil];

    [self assert:@"^(?:ab|c)$" equals:whole message:@"whole, grouped"];
    // A RegExp's \d and \b are ASCII, as OData's are.
    [self assert:@"\\d" equals:[self write:@"\\d" from:ODataRegexMatches to:ODataRegexECMAScript]];
    [self assert:@"\\bx" equals:[self write:@"\\bx" from:ODataRegexMatches to:ODataRegexECMAScript]];
    // Built, the Unicode ones are refused by both.
    var digits = [ODataRegex set:[[ODataRegexMember classOf:ODataRegexDigits unicode:YES negated:NO]] negated:NO],
        boundary = [ODataRegex anchor:ODataRegexWordBoundary unicode:YES],
        error = nil;

    [self assertNull:[digits stringInDialect:ODataRegexECMAScript error:@ref(error)]];
    [self assert:ODataIncrementalStoreErrorUnsupportedExpression equals:[error code] message:@"Unicode \\d"];
    error = nil;
    [self assertNull:[boundary stringInDialect:ODataRegexMatches error:@ref(error)]];
    [self assert:ODataIncrementalStoreErrorUnsupportedExpression equals:[error code]];

    [self assertFalse:[ODataRegex matchesAnchorsMatchLines] message:@"a RegExp with no flag m"];
    [self assert:@"^a" equals:[self write:@"^a" from:ODataRegexMatches to:ODataRegexECMAScript]];
    error = nil;
    [self assertNull:[[ODataRegex anchor:ODataRegexStartOfLine unicode:NO] stringInDialect:ODataRegexMatches error:@ref(error)] message:@"^ at each line"];
    [self assert:ODataIncrementalStoreErrorUnsupportedExpression equals:[error code]];

    var endOrLine = [ODataRegex sequence:[[ODataRegex literal:0x61], [ODataRegex anchor:ODataRegexEndOfTextOrLine unicode:NO]]];

    [self assert:@"a(?=(?:\\r\\n|[\\n\\x0B\\f\\r\\x85\\u2028\\u2029])?$)" equals:[endOrLine stringInDialect:ODataRegexECMAScript error:nil]];
}

- (void)testLike
{
    // A wildcard is any character, and \r\n as one (NSPredicate's LIKE).
    var any = @"(?:\\r\\n|\\r(?!\\n)|[^\\r])";

    [self assert:@"a" + any + @"*b" + any equals:[self write:@"a*b?" from:ODataRegexLike to:ODataRegexMatches]];
    [self assert:@"a\\.b\\+\\(c\\)" equals:[self write:@"a.b+(c)" from:ODataRegexLike to:ODataRegexMatches]];
    [self assert:@"a\\*b" equals:[self write:@"a\\*b" from:ODataRegexLike to:ODataRegexMatches]];
    [self assert:@"a*b?" equals:[self write:@"a*b?" from:ODataRegexLike to:ODataRegexLike]];
    [self assert:@"a\\*" equals:[self write:@"a\\*" from:ODataRegexLike to:ODataRegexLike]];
    [self assert:@"a" + any equals:[self write:@"a?" from:ODataRegexLike to:ODataRegexECMAScript]];
    [self assert:ODataIncrementalStoreErrorUnsupportedExpression equals:[[self refusalOf:@"a+" from:ODataRegexMatches to:ODataRegexLike] code]];
}

- (void)testWhatIsNotAPatternAndWhatIsNotReadHere
{
    var patterns = [@"(", @"a)", @"[a", @"a{3,2}", @"*a", @"a**", @"\\", @"[z-a]", @"\\x4"];

    for (var i = 0; i < patterns.length; i++)
    {
        var error = nil;

        [self assertNull:[ODataRegex regexWithString:patterns[i] dialect:ODataRegexECMAScript error:@ref(error)] message:patterns[i]];
        [self assert:ODataIncrementalStoreErrorSyntax equals:[error code] message:patterns[i] + @": " + error];
    }

    // PORT: ICU's own syntax is no RegExp ((?i)a, a++, (?>a)) or one that
    // says something else (\A is an A, [a[b]] a set and a ]), and what a
    // RegExp has that the tree has not is refused.
    patterns = [@"(a)\\1", @"\\p{L}", @"\\A", @"\\z", @"(?<n>a)\\k<n>", @"[\\A]"];

    for (var i = 0; i < patterns.length; i++)
    {
        var error = nil;

        [self assertNull:[ODataRegex regexWithString:patterns[i] dialect:ODataRegexMatches error:@ref(error)] message:patterns[i]];
        [self assert:ODataIncrementalStoreErrorUnsupportedExpression equals:[error code] message:patterns[i] + @": " + error];
    }

    patterns = [@"a++", @"(?i)a", @"(?>a)"];

    for (var i = 0; i < patterns.length; i++)
    {
        var error = nil;

        [self assertNull:[ODataRegex regexWithString:patterns[i] dialect:ODataRegexMatches error:@ref(error)] message:patterns[i]];
        [self assert:ODataIncrementalStoreErrorSyntax equals:[error code] message:patterns[i] + @": " + error];
    }
}

// Built rather than read: what the service's string functions compare.
- (void)testBuilt
{
    var three = [ODataRegex repeat:[ODataRegex any:ODataRegexAnyCodePoint] minimum:3 maximum:3 lazy:NO];

    [self assert:@".{3}" equals:[three stringInDialect:ODataRegexMatches error:nil]];

    var needle = [ODataRegex literalString:@"a.b"],
        before = [ODataRegex repeat:[ODataRegex sequence:[[ODataRegex look:needle behind:NO negated:YES], [ODataRegex any:ODataRegexAnyCodePoint]]]
                            minimum:2 maximum:2 lazy:NO],
        found = [[ODataRegex sequence:[before, needle]] stringInDialect:ODataRegexMatches error:nil];

    [self assert:@"(?:(?!a\\.b).){2}a\\.b" equals:found];

    var matches = [CPPredicate predicateWithFormat:@"SELF MATCHES %@", found];

    [self assertTrue:[matches evaluateWithObject:@"\r\na.b"] message:@"one character at a time: \\r\\n is two"];
    [self assert:@"😀" equals:[[ODataRegex literalString:@"😀"] stringInDialect:ODataRegexECMAScript error:nil]];
}

// PORT only: a pattern read as MATCHES reads it and written as one again
// matches what the RegExp itself does.
- (void)testAMatchesPatternIsTheRegExpItIs
{
    var cases = [
            [@"a.c", @"a\nc"], [@"a.c", @"ac"], [@"\\d+", @"٣"], [@"\\d+", @"12"], [@"[^a-c]x", @"dx"],
            [@"(?:ab|c){2}", @"abc"], [@"^a$", @"a"], [@"\\bfoo\\b", @"foo"], [@"a{2}", @"aaa"]
        ];

    for (var i = 0; i < cases.length; i++)
    {
        var c = cases[i],
            written = [self write:c[0] from:ODataRegexMatches to:ODataRegexMatches],
            asked = [[CPPredicate predicateWithFormat:@"SELF MATCHES %@", c[0]] evaluateWithObject:c[1]],
            found = [[CPPredicate predicateWithFormat:@"SELF MATCHES %@", written] evaluateWithObject:c[1]],
            ecma = [[[ODataRegex regexWithString:c[0] dialect:ODataRegexMatches error:nil] whole] stringInDialect:ODataRegexECMAScript error:nil];

        [self assert:!!asked equals:!!found message:c[0] + @" as " + written];
        [self assert:!!asked equals:new RegExp(ecma).test(c[1]) message:c[0] + @" as OData's " + ecma];
    }
}

@end
