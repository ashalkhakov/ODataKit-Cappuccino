/*
 * ODataLexer.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataKit/ODataLexer.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// ODataIncrementalStore — the tokens of OData's URL syntax.
//
// Private to the library: ODataExpression.j is its parser.

@import <Foundation/Foundation.j>

@import "OISNames.j"

// OISTokenKind
OISTokenEnd = 0;
OISTokenName = 1;        // Name, NS.Qualified.Name, $filter, $it
OISTokenAlias = 2;       // @p (text without the @)
OISTokenString = 3;      // 'text' (text unescaped)
OISTokenNumber = 4;      // 1, -1, 1.5, 1e10 (text as written)
OISTokenTyped = 5;       // type: Edm.Date, Edm.DateTimeOffset, Edm.TimeOfDay, Edm.Guid for an unquoted literal,
                         // else the prefix of a quoted one: duration, binary, NS.Color; text: the literal
OISTokenLParen = 6;
OISTokenRParen = 7;
OISTokenLBracket = 8;
OISTokenRBracket = 9;
OISTokenComma = 10;
OISTokenSlash = 11;
OISTokenColon = 12;
OISTokenEquals = 13;
OISTokenSemicolon = 14;
OISTokenStar = 15;
OISTokenMinus = 16;

@implementation OISToken : CPObject
{
    int      _kind @accessors(property=kind);
    CPString _text @accessors(property=text);
    CPString _type @accessors(property=type);    // OISTokenTyped
    CPRange  _range @accessors(property=range);  // in the source, for errors
}

- (CPString)description
{
    return _kind == OISTokenEnd ? @"the end" : "'" + _text + "'";
}

@end

// A character here is a string of one, and the empty string past the end
// (ODataKit's unichar 0).
var OISIsDigit = function(c)
{
    return c >= "0" && c <= "9";
};

var OISIsHex = function(c)
{
    return OISIsDigit(c) || (c >= "a" && c <= "f") || (c >= "A" && c <= "F");
};

var OISIsNameStart = function(c)
{
    return (c >= "A" && c <= "Z") || (c >= "a" && c <= "z") || c === "_" || c >= "\u0080";
};

var OISIsNameChar = function(c)
{
    return OISIsNameStart(c) || OISIsDigit(c);
};

@implementation OISLexer : CPObject
{
    CPString _s;
    int      _i;
    int      _n;
}

- (id)initWithString:(CPString)string
{
    self = [super init];

    if (!self)
        return nil;

    _s = string != nil ? string : @"";
    _i = 0;
    _n = _s.length;

    return self;
}

- (CPString)string
{
    return _s;
}

- (CPString)at:(int)i
{
    return i < _n ? _s.charAt(i) : "";
}

// How many characters from i match a pattern: 'd' a digit, 'x' a hex
// digit, anything else itself; 0 when they do not.
- (int)match:(CPString)pattern at:(int)i
{
    var k = 0;

    for (; k < pattern.length; k++)
    {
        var c = [self at:i + k],
            p = pattern.charAt(k),
            ok = p === "d" ? OISIsDigit(c) : p === "x" ? OISIsHex(c) : c === p;

        if (!ok)
            return 0;
    }

    return k;
}

- (OISToken)token:(int)kind from:(int)start text:(CPString)text
{
    var t = [[OISToken alloc] init];

    [t setKind:kind];
    [t setText:text != nil ? text : _s.substring(start, _i)];
    [t setRange:CPMakeRange(start, _i - start)];

    return t;
}

// hh:mm, then :ss and .fraction if there.
- (int)timeLengthAt:(int)i
{
    var n = [self match:"dd:dd" at:i];

    if (!n)
        return 0;

    if ([self match:":dd" at:i + n])
    {
        n += 3;

        if ([self at:i + n] === "." && OISIsDigit([self at:i + n + 1]))
        {
            n++;

            while (OISIsDigit([self at:i + n]))
                n++;
        }
    }

    return n;
}

// An unquoted literal of its own shape: a GUID, a date, a date and time
// with its offset, a time of day. 0 when there is none at i.
- (int)unquotedLiteralAt:(int)i type:(@ref)type
{
    var n = [self match:"xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx" at:i];

    if (n && !OISIsNameChar([self at:i + n]))
    {
        @deref(type) = @"Edm.Guid";
        return n;
    }

    n = [self match:"dddd-dd-dd" at:i];

    if (n)
    {
        if ([self at:i + n] !== "T")
        {
            @deref(type) = @"Edm.Date";
            return n;
        }

        var t = [self timeLengthAt:i + n + 1];

        if (!t)
            return 0;

        n += 1 + t;

        var z = [self at:i + n];

        if (z === "Z")
            n++;
        else if ((z === "+" || z === "-") && [self match:"dd:dd" at:i + n + 1])
            n += 6;

        @deref(type) = @"Edm.DateTimeOffset";
        return n;
    }

    n = [self timeLengthAt:i];

    if (n && !OISIsDigit([self at:i + n]))
    {
        @deref(type) = @"Edm.TimeOfDay";
        return n;
    }

    return 0;
}

- (OISToken)next
{
    while (_i < _n && OISIsSpace([self at:_i]))
        _i++;

    var start = _i;

    if (_i >= _n)
        return [self token:OISTokenEnd from:start text:@""];

    var c = [self at:_i];

    if (c === "'")
    {
        var text = [self quotedAt:@ref(_i)];

        return [self token:OISTokenString from:start text:text];
    }

    if (c === "@" && OISIsNameStart([self at:_i + 1]))
    {
        _i++;

        while (_i < _n && OISIsNameChar([self at:_i]))
            _i++;

        return [self token:OISTokenAlias from:start text:_s.substring(start + 1, _i)];
    }

    var type = nil,
        literal = [self unquotedLiteralAt:_i type:@ref(type)];

    if (literal)
    {
        _i += literal;

        var t = [self token:OISTokenTyped from:start text:nil];

        [t setType:type];

        return t;
    }

    if (OISIsDigit(c) || (c === "-" && OISIsDigit([self at:_i + 1])))
    {
        if (c === "-")
            _i++;

        while (OISIsDigit([self at:_i]))
            _i++;

        if ([self at:_i] === "." && OISIsDigit([self at:_i + 1]))
        {
            _i++;

            while (OISIsDigit([self at:_i]))
                _i++;
        }

        var e = [self at:_i];

        if ((e === "e" || e === "E") && (OISIsDigit([self at:_i + 1]) ||
                                         (([self at:_i + 1] === "+" || [self at:_i + 1] === "-") && OISIsDigit([self at:_i + 2]))))
        {
            _i += 2;

            while (OISIsDigit([self at:_i]))
                _i++;
        }

        return [self token:OISTokenNumber from:start text:nil];
    }

    if (OISIsNameStart(c) || (c === "$" && OISIsNameStart([self at:_i + 1])))
    {
        _i++;

        while (_i < _n)
        {
            var d = [self at:_i];

            // A dot joins the parts of a qualified name: Microsoft.OData.Person.
            if (OISIsNameChar(d) || (d === "." && OISIsNameStart([self at:_i + 1])))
            {
                _i++;
                continue;
            }

            break;
        }

        var name = _s.substring(start, _i);

        if ([self at:_i] === "'")
        {
            // A prefixed literal: duration'P1D', binary'AQ', NS.Color'Red'.
            var quoted = [self quotedAt:@ref(_i)],
                typed = [self token:OISTokenTyped from:start text:quoted];

            [typed setType:name];

            return typed;
        }

        return [self token:OISTokenName from:start text:name];
    }

    _i++;

    switch (c)
    {
        case "(": return [self token:OISTokenLParen from:start text:@"("];
        case ")": return [self token:OISTokenRParen from:start text:@")"];
        case "[": return [self token:OISTokenLBracket from:start text:@"["];
        case "]": return [self token:OISTokenRBracket from:start text:@"]"];
        case ",": return [self token:OISTokenComma from:start text:@","];
        case "/": return [self token:OISTokenSlash from:start text:@"/"];
        case ":": return [self token:OISTokenColon from:start text:@":"];
        case "=": return [self token:OISTokenEquals from:start text:@"="];
        case ";": return [self token:OISTokenSemicolon from:start text:@";"];
        case "*": return [self token:OISTokenStar from:start text:@"*"];
        case "-": return [self token:OISTokenMinus from:start text:@"-"];
        default: break;
    }

    // Anything else is a token of its own, which the parser will refuse.
    return [self token:OISTokenName from:start text:nil];
}

// 'it''s': the text between the quotes, a doubled quote as one. An
// unclosed one runs to the end, and the parser sees what follows.
- (CPString)quotedAt:(@ref)i
{
    var text = "",
        j = @deref(i) + 1;

    while (j < _n)
    {
        var d = [self at:j];

        if (d === "'")
        {
            if ([self at:j + 1] === "'")
            {
                text += "'";
                j += 2;
                continue;
            }

            j++;
            break;
        }

        text += d;
        j++;
    }

    @deref(i) = j;

    return text;
}

@end
