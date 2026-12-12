/*
 * ODataRegex.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataKit/ODataRegex.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Regular expressions as trees, read from and written in the dialects that
// meet in a request.
//
// A pattern passes between three dialects that look alike and differ in
// what they match: OData's matchesPattern and Validation.Pattern take
// ECMAScript's (Part 2 section 5.1.1.5.4), CPPredicate's MATCHES takes a
// RegExp's under its own flag, and LIKE has wildcards of its own. Each is
// read into one tree whose every node says exactly what it matches ("."
// is spelled out as which characters, ^ as the start of the text or of a
// line, \d as ASCII or Unicode digits), transformed as a tree, and
// written in another dialect, which refuses (with why) what it cannot say
// exactly rather than say something close:
//
//   var r = [ODataRegex regexWithString:@"^a.c$" dialect:ODataRegexECMAScript error:@ref(error)],
//       matches = [[r anywhere] stringInDialect:ODataRegexMatches error:@ref(error)];
//   // .*(?:^a[^\n\r\u2028\u2029]c$).*
//
// PORT: MATCHES is the platform's, and here the platform is Cappuccino,
// whose CPPredicate reads a MATCHES pattern as a JavaScript RegExp with
// the flag s, where NSPredicate's reads ICU's. So ODataRegexMatches is
// that dialect here: ECMAScript's syntax, with "." any one UTF-16 code
// unit, ^ and $ the ends of the text, \d \w \b ASCII. What ODataKit reads
// and writes of ICU's own (\A \z \Z \Q..\E, (?s), \x{..}, Unicode
// classes, possessive repeats) has no place in it, and is left out where
// it was a branch of its own. The tree keeps what it could say of ICU
// (ODataRegexAnyCharacter, ^ and $ at each line, the Unicode classes), as
// a builder may ask for them; neither dialect here writes the last three.

@import <Foundation/Foundation.j>
@import "ODataError.j"

// ODataRegexDialect
// ECMAScript, with no flags, as OData reads a pattern: ^ and $ the ends
// of the text, "." any character but \n \r \u2028 \u2029, \d and \w
// ASCII, \s ECMAScript's white space.
ODataRegexECMAScript = 0;
// A RegExp with the flag s, as CPPredicate's MATCHES reads it: of the
// whole string, "." any one character, and the rest as ECMAScript's.
ODataRegexMatches = 1;
// NSPredicate's LIKE: * any run of characters, ? any one, a backslash
// the next character itself, and every other character itself.
ODataRegexLike = 2;

// ODataRegexKind
ODataRegexSequence = 0;     // parts, one after another (none: the empty string)
ODataRegexAlternation = 1;  // parts, one of them
ODataRegexLiteral = 2;      // character
ODataRegexAny = 3;          // one character of those `any` says
ODataRegexSet = 4;          // one character in members (or, negated, not)
ODataRegexAnchor = 5;       // a position: anchor
ODataRegexGroup = 6;        // part, capturing or not
ODataRegexLook = 7;         // part: ahead or behind, found or (negated) not
ODataRegexRepeat = 8;       // part, minimum to maximum times (CPNotFound: no maximum), lazy or not

// ODataRegexAnyKind: which characters "." stands for.
ODataRegexAnyCharacter = 0;          // ICU's with DOTALL: any, a \r\n as one
ODataRegexAnyButLineTerminator = 1;  // ECMAScript's: any but \n \r \u2028 \u2029
ODataRegexAnyCodePoint = 2;          // any one, a \r of a \r\n on its own

// ODataRegexAnchorKind
ODataRegexStartOfText = 0;        // ^ in ECMAScript, \A
ODataRegexEndOfText = 1;          // $ in ECMAScript, \z
ODataRegexEndOfTextOrLine = 2;    // \Z: the end, or before a line terminator that ends the text
ODataRegexStartOfLine = 3;        // ^ at each line
ODataRegexEndOfLine = 4;          // $ at each line
ODataRegexWordBoundary = 5;       // \b (unicode: of Unicode word characters, else ASCII)
ODataRegexNotWordBoundary = 6;    // \B

// ODataRegexClassKind
ODataRegexDigits = 0;             // ASCII: 0-9; Unicode: \p{Nd}
ODataRegexWordCharacters = 1;     // ASCII: A-Za-z0-9_; Unicode: ICU's \w
ODataRegexSpaces = 2;             // ASCII: ECMAScript's white space and line terminators; Unicode: ICU's \s

// A member of a set: a range of characters (first to last), or a class.
@implementation ODataRegexMember : CPObject
{
    BOOL _isClass   @accessors(property=isClass);
    int  _first     @accessors(property=first);
    int  _last      @accessors(property=last);
    int  _classKind @accessors(property=classKind);
    BOOL _unicode   @accessors(property=unicode);
    BOOL _negated   @accessors(property=negated);
}

+ (id)rangeFrom:(int)first to:(int)last
{
    var m = [[self alloc] init];

    [m setIsClass:NO];
    [m setFirst:first];
    [m setLast:last];
    [m setClassKind:0];
    [m setUnicode:NO];
    [m setNegated:NO];

    return m;
}

+ (id)classOf:(int)kind unicode:(BOOL)unicode negated:(BOOL)negated
{
    var m = [[self alloc] init];

    [m setIsClass:YES];
    [m setFirst:0];
    [m setLast:0];
    [m setClassKind:kind];
    [m setUnicode:!!unicode];
    [m setNegated:!!negated];

    return m;
}

@end

var OISRegexSyntax = function(message)
{
    return OISError(ODataIncrementalStoreErrorSyntax, message);
};

var OISRegexUnsupported = function(message)
{
    return OISError(ODataIncrementalStoreErrorUnsupportedExpression, message);
};

var OISCharacterString = function(c)
{
    return String.fromCodePoint(c);
};

// A character's code, where ODataKit writes the character ('*').
var OISCode = function(character)
{
    return character.charCodeAt(0);
};

var OISHex = function(value, digits)
{
    var text = value.toString(16).toUpperCase();

    while (text.length < digits)
        text = @"0" + text;

    return text;
};

// A set or a group of a tree is asked for by a builder of the tree's own
// class before that class is implemented.
@class ODataRegex

// MARK: - Reading

// A pattern as code points, read left to right.
@implementation OISRegexReader : CPObject
{
    Array   _text;
    int     _length;
    int     _at;
    int     _dialect;
    BOOL    _lines;
    CPError _error;
}

- (id)initWithString:(CPString)pattern dialect:(int)dialect
{
    self = [super init];

    if (!self)
        return nil;

    _dialect = dialect;
    _lines = dialect == ODataRegexMatches && [ODataRegex matchesAnchorsMatchLines];
    _text = [];
    _at = 0;

    var n = pattern.length;

    for (var i = 0; i < n; i++)
    {
        var c = pattern.charCodeAt(i);

        if (c >= 0xD800 && c <= 0xDBFF && i + 1 < n)
        {
            var low = pattern.charCodeAt(i + 1);

            if (low >= 0xDC00 && low <= 0xDFFF)
            {
                c = 0x10000 + ((c - 0xD800) << 10) + (low - 0xDC00);
                i++;
            }
        }

        _text.push(c);
    }

    _length = _text.length;

    return self;
}

- (CPError)error
{
    return _error;
}

- (BOOL)atEnd
{
    return _at >= _length;
}

- (int)peek:(int)ahead
{
    var i = _at + ahead;

    return i < _length ? _text[i] : 0;
}

- (int)next
{
    return _text[_at++];
}

- (BOOL)accept:(CPString)character
{
    if ([self atEnd] || [self peek:0] != OISCode(character))
        return NO;

    _at++;

    return YES;
}

// Whether the character so far ahead is this one.
- (BOOL)is:(CPString)character at:(int)ahead
{
    return _at + ahead < _length && _text[_at + ahead] == OISCode(character);
}

- (id)fail:(CPError)error
{
    if (!_error)
        _error = error;

    return nil;
}

- (id)syntax:(CPString)message
{
    return [self fail:OISRegexSyntax([CPString stringWithFormat:@"%@, at %d", message, _at])];
}

- (id)unsupported:(CPString)message
{
    return [self fail:OISRegexUnsupported(message)];
}

- (BOOL)matches
{
    return _dialect == ODataRegexMatches;
}

// MARK: LIKE

- (ODataRegex)readLike
{
    var parts = [];

    while (![self atEnd])
    {
        var c = [self next];

        if (c == OISCode("*"))
            parts.push([ODataRegex repeat:[ODataRegex any:ODataRegexAnyCharacter] minimum:0 maximum:CPNotFound lazy:NO]);
        else if (c == OISCode("?"))
            parts.push([ODataRegex any:ODataRegexAnyCharacter]);
        else
        {
            if (c == OISCode("\\") && ![self atEnd])
                c = [self next];

            parts.push([ODataRegex literal:c]);
        }
    }

    return [ODataRegex sequence:parts];
}

// MARK: Regular expressions

- (ODataRegex)read
{
    var r = [self readAlternation];

    if (!r)
        return nil;

    if (![self atEnd])
        return [self syntax:@"an unbalanced )"];

    return r;
}

- (ODataRegex)readAlternation
{
    var parts = [];

    do
    {
        var sequence = [self readSequence];

        if (!sequence)
            return nil;

        parts.push(sequence);
    }
    while ([self accept:"|"]);

    return parts.length == 1 ? parts[0] : [ODataRegex alternation:parts];
}

- (ODataRegex)readSequence
{
    var parts = [];

    while (![self atEnd] && ![self is:"|" at:0] && ![self is:")" at:0])
    {
        var piece = [self readPiece];

        if (!piece)
            return nil;

        parts.push(piece);
    }

    return parts.length == 1 ? parts[0] : [ODataRegex sequence:parts];
}

// {n}, {n,}, {n,m}: the bounds read, [minimum, maximum]; nil, reading
// nothing, when what follows is not one.
- (Array)readBounds
{
    if (![self is:"{" at:0])
        return nil;

    var i = 1,
        low = 0,
        high = CPNotFound,
        digits = NO,
        c;

    while ((c = [self peek:i]) >= 0x30 && c <= 0x39 && _at + i < _length)
    {
        low = MIN(low * 10 + (c - 0x30), 1000000);
        digits = YES;
        i++;
    }

    if (!digits)
        return nil;

    if ([self is:"," at:i])
    {
        i++;

        var more = NO,
            h = 0;

        while ((c = [self peek:i]) >= 0x30 && c <= 0x39 && _at + i < _length)
        {
            h = MIN(h * 10 + (c - 0x30), 1000000);
            more = YES;
            i++;
        }

        if (more)
            high = h;
    }
    else
        high = low;

    if (![self is:"}" at:i])
        return nil;

    _at += i + 1;

    return [low, high];
}

- (ODataRegex)readPiece
{
    var atom = [self readAtom];

    if (!atom)
        return nil;

    var minimum = 0,
        maximum = CPNotFound;

    if ([self atEnd])
        return atom;

    if ([self is:"*" at:0])
        _at++;
    else if ([self is:"+" at:0])
    {
        _at++;
        minimum = 1;
    }
    else if ([self is:"?" at:0])
    {
        _at++;
        maximum = 1;
    }
    else
    {
        var bounds = [self readBounds];

        if (!bounds)
            return atom;

        minimum = bounds[0];
        maximum = bounds[1];
    }

    if (maximum != CPNotFound && maximum < minimum)
        return [self syntax:@"a repeat whose maximum is below its minimum"];

    if ([atom kind] == ODataRegexAnchor || ([atom kind] == ODataRegexSequence && ![[atom parts] count]))
        return [self syntax:@"nothing to repeat"];

    var lazy = [self accept:"?"];

    if ([self is:"*" at:0] || [self is:"+" at:0] || [self is:"?" at:0])
        return [self syntax:@"a repeat of a repeat"];

    return [ODataRegex repeat:atom minimum:minimum maximum:maximum lazy:lazy];
}

- (ODataRegex)readAtom
{
    var c = [self next];

    switch (OISCharacterString(c))
    {
        case "(":
            return [self readGroup];

        case "[":
            return [self readSet];

        case ".":
            // PORT: MATCHES has the flag s, so its "." is any one character.
            return [ODataRegex any:[self matches] ? ODataRegexAnyCodePoint : ODataRegexAnyButLineTerminator];

        case "^":
            return [ODataRegex anchor:_lines ? ODataRegexStartOfLine : ODataRegexStartOfText unicode:NO];

        case "$":
            return [ODataRegex anchor:_lines ? ODataRegexEndOfLine : ODataRegexEndOfText unicode:NO];

        case "\\":
            if ([self atEnd])
                return [self syntax:@"a pattern that ends in a backslash"];

            return [self readEscape];

        case "*":
        case "+":
        case "?":
            return [self syntax:@"nothing to repeat"];

        case "{":
            _at--;

            if ([self readBounds])
                return [self syntax:@"nothing to repeat"];

            _at++;

            // ECMAScript takes a { that starts no repeat as itself.
            return [ODataRegex literal:c];

        default:
            return [ODataRegex literal:c];
    }
}

- (ODataRegex)readGroup
{
    var capturing = YES,
        look = NO,
        behind = NO,
        negated = NO;

    if ([self accept:"?"])
    {
        capturing = NO;

        var c = [self atEnd] ? @"" : OISCharacterString([self next]);

        if (c == ":")
        {
        }
        else if (c == "=" || c == "!")
        {
            look = YES;
            negated = c == "!";
        }
        else if (c == "<" && ([self is:"=" at:0] || [self is:"!" at:0]))
        {
            look = YES;
            behind = YES;
            negated = [self next] == OISCode("!");
        }
        else if (c == "<")
        {
            // A named group: captured, its name aside.
            while (![self atEnd] && ![self is:">" at:0])
                _at++;

            if (![self accept:">"])
                return [self syntax:@"a group name with no >"];

            capturing = YES;
        }
        else
            return [self syntax:@"(? that starts no group"];
    }

    var inner = [self readAlternation];

    if (!inner)
        return nil;

    if (![self accept:")"])
        return [self syntax:@"a group with no )"];

    if (look)
        return [ODataRegex look:inner behind:behind negated:negated];

    return [ODataRegex group:inner capturing:capturing];
}

// A hexadecimal number of so many digits; -1 when there are not.
- (int)readHex:(int)digits
{
    var v = 0,
        count = 0;

    while (count < digits)
    {
        var c = [self atEnd] ? 0 : [self peek:0],
            d = (c >= 0x30 && c <= 0x39) ? c - 0x30 : (c >= 0x61 && c <= 0x66) ? c - 0x61 + 10 : (c >= 0x41 && c <= 0x46) ? c - 0x41 + 10 : -1;

        if (d < 0 || count >= 8)
            return -1;

        v = v * 16 + d;
        _at++;
        count++;
    }

    if (v > 0x10FFFF)
        return -1;

    return v;
}

// The character an escape stands for, where it is one; 0x110000 where it
// is not (a class, an anchor), with nothing read; 0x110001 where it is
// cut short.
- (int)readCharacterEscape:(int)c inSet:(BOOL)inSet
{
    switch (OISCharacterString(c))
    {
        case "n":
            return 0x0A;

        case "r":
            return 0x0D;

        case "t":
            return 0x09;

        case "f":
            return 0x0C;

        case "v":
            return 0x0B;

        case "a":
        case "e":
            return 0x110000;

        case "b":
            return inSet ? 0x08 : 0x110000;

        case "0":
            return ([self peek:0] >= 0x30 && [self peek:0] <= 0x39 && ![self atEnd]) ? 0x110000 : 0;

        case "x":
            var at = _at,
                v = [self readHex:2];

            if (v >= 0)
                return v;

            _at = at;

            return 0x110001;

        case "u":
            var at = _at,
                v = [self readHex:4];

            if (v < 0)
            {
                _at = at;

                return 0x110001;
            }

            // A surrogate pair written as two escapes is one character.
            if (v >= 0xD800 && v <= 0xDBFF && [self is:"\\" at:0] && [self is:"u" at:1])
            {
                var pairAt = _at;

                _at += 2;

                var low = [self readHex:4];

                if (low >= 0xDC00 && low <= 0xDFFF)
                    return 0x10000 + ((v - 0xD800) << 10) + (low - 0xDC00);

                _at = pairAt;
            }

            return v;

        case "U":
            return 0x110001;

        case "c":
            var letter = [self atEnd] ? 0 : [self peek:0];

            if ((letter >= 0x61 && letter <= 0x7A) || (letter >= 0x41 && letter <= 0x5A))
            {
                _at++;

                return letter % 32;
            }

            return 0x110001;

        default:
            break;
    }

    var alphanumeric = (c >= 0x61 && c <= 0x7A) || (c >= 0x41 && c <= 0x5A) || (c >= 0x30 && c <= 0x39);

    return alphanumeric ? 0x110000 : c;
}

- (ODataRegexMember)classEscape:(int)c
{
    // PORT: a RegExp's classes are ASCII in MATCHES as in OData.
    var unicode = NO;

    switch (OISCharacterString(c))
    {
        case "d":
            return [ODataRegexMember classOf:ODataRegexDigits unicode:unicode negated:NO];

        case "D":
            return [ODataRegexMember classOf:ODataRegexDigits unicode:unicode negated:YES];

        case "w":
            return [ODataRegexMember classOf:ODataRegexWordCharacters unicode:unicode negated:NO];

        case "W":
            return [ODataRegexMember classOf:ODataRegexWordCharacters unicode:unicode negated:YES];

        case "s":
            return [ODataRegexMember classOf:ODataRegexSpaces unicode:unicode negated:NO];

        case "S":
            return [ODataRegexMember classOf:ODataRegexSpaces unicode:unicode negated:YES];

        default:
            return nil;
    }
}

- (ODataRegex)readEscape
{
    var c = [self next],
        member = [self classEscape:c];

    if (member)
        return [ODataRegex set:[member] negated:NO];

    if (c == OISCode("b") || c == OISCode("B"))
        return [ODataRegex anchor:c == OISCode("b") ? ODataRegexWordBoundary : ODataRegexNotWordBoundary unicode:NO];

    if (c >= 0x31 && c <= 0x39)
        return [self unsupported:@"back references"];

    if (c == OISCode("k"))
        return [self unsupported:@"back references"];

    var value = [self readCharacterEscape:c inSet:NO];

    if (value == 0x110001)
        return [self syntax:[CPString stringWithFormat:@"\\%@ with no character after it", OISCharacterString(c)]];

    if (value == 0x110000)
        return [self unsupported:[CPString stringWithFormat:@"\\%@", OISCharacterString(c)]];

    return [ODataRegex literal:value];
}

- (ODataRegex)readSet
{
    var negated = [self accept:"^"],
        members = [];

    while (YES)
    {
        if ([self atEnd])
            return [self syntax:@"a [ with no ]"];

        var c = [self next];

        // ECMAScript's [] is empty.
        if (c == OISCode("]"))
            break;

        var low = [self readSetMember:c];

        if (!low)
            return nil;

        if (![low isClass] && [self is:"-" at:0] && ![self is:"]" at:1] && _at + 1 < _length)
        {
            _at++;

            var high = [self readSetMember:[self next]];

            if (!high)
                return nil;

            if ([high isClass])
                return [self unsupported:@"a range to a class"];

            if ([high first] < [low first])
                return [self syntax:@"a range whose end is before its start"];

            members.push([ODataRegexMember rangeFrom:[low first] to:[high first]]);

            continue;
        }

        members.push(low);
    }

    return [ODataRegex set:members negated:negated];
}

- (ODataRegexMember)readSetMember:(int)c
{
    if (c != OISCode("\\"))
        return [ODataRegexMember rangeFrom:c to:c];

    if ([self atEnd])
        return [self syntax:@"a set that ends in a backslash"];

    c = [self next];

    var member = [self classEscape:c];

    if (member)
        return member;

    var value = [self readCharacterEscape:c inSet:YES];

    if (value == 0x110001)
        return [self syntax:[CPString stringWithFormat:@"\\%@ with no character after it", OISCharacterString(c)]];

    if (value == 0x110000)
        return [self unsupported:[CPString stringWithFormat:@"\\%@ in a set", OISCharacterString(c)]];

    return [ODataRegexMember rangeFrom:value to:value];
}

@end

// MARK: - Writing

@implementation OISRegexWriter : CPObject
{
    int      _dialect;
    CPString _out;
    CPError  _error;
}

- (id)initWithDialect:(int)dialect
{
    self = [super init];

    if (self)
    {
        _dialect = dialect;
        _out = @"";
    }

    return self;
}

- (CPString)out
{
    return _out;
}

- (CPError)error
{
    return _error;
}

- (BOOL)fail:(CPString)message
{
    if (!_error)
        _error = OISRegexUnsupported(message);

    return NO;
}

- (BOOL)ecma
{
    return _dialect == ODataRegexECMAScript;
}

- (void)character:(int)c inSet:(BOOL)inSet
{
    var special = inSet ? @"\\]^-[" : ([self ecma] ? @"\\^$.|?*+()[]{}/" : @"\\^$.|?*+()[]{}");

    switch (c)
    {
        case 0x0A:
            _out += @"\\n";
            return;

        case 0x0D:
            _out += @"\\r";
            return;

        case 0x09:
            _out += @"\\t";
            return;

        case 0x0C:
            _out += @"\\f";
            return;

        default:
            break;
    }

    if (c < 0x20 || c == 0x7F)
    {
        _out += @"\\x" + OISHex(c, 2);
        return;
    }

    if (c == 0x2028 || c == 0x2029)
    {
        _out += @"\\u" + OISHex(c, 4);
        return;
    }

    if (c < 128 && special.indexOf(OISCharacterString(c)) != -1)
        _out += @"\\";

    _out += OISCharacterString(c);
}

- (BOOL)classMember:(ODataRegexMember)m standalone:(BOOL)standalone
{
    var letter = ["d", "w", "s"][[m classKind]];

    // PORT: both dialects' classes are ASCII, so neither spells them out.
    if ([m unicode])
        return [self fail:@"Unicode \\d, \\w and \\s: a RegExp's are ASCII"];

    _out += @"\\" + ([m negated] ? letter.toUpperCase() : letter);

    return YES;
}

- (BOOL)set:(ODataRegex)r
{
    var members = [r members];

    if (!members.length)
    {
        // [] matches nothing; [^] any one character.
        if ([r negated])
            return [self any:ODataRegexAnyCodePoint];

        _out += @"(?!)";

        return YES;
    }

    if (members.length == 1 && [members[0] isClass] && ![r negated])
        return [self classMember:members[0] standalone:YES];

    _out += [r negated] ? @"[^" : @"[";

    for (var i = 0; i < members.length; i++)
    {
        var m = members[i];

        if ([m isClass])
        {
            if (![self classMember:m standalone:NO])
                return NO;

            continue;
        }

        if ([m last] > 0xFFFF)
            return [self fail:@"a character beyond U+FFFF in a set: a RegExp's sets are of UTF-16 code units"];

        [self character:[m first] inSet:YES];

        if ([m last] != [m first])
        {
            _out += @"-";
            [self character:[m last] inSet:YES];
        }
    }

    _out += @"]";

    return YES;
}

- (BOOL)any:(int)kind
{
    switch (kind)
    {
        case ODataRegexAnyCharacter:
            _out += @"(?:\\r\\n|\\r(?!\\n)|[^\\r])";
            return YES;

        case ODataRegexAnyButLineTerminator:
            _out += [self ecma] ? @"." : @"[^\\n\\r\\u2028\\u2029]";
            return YES;

        case ODataRegexAnyCodePoint:
            _out += [self ecma] ? @"[\\s\\S]" : @".";
            return YES;
    }

    return NO;
}

- (BOOL)anchor:(ODataRegex)r
{
    switch ([r anchor])
    {
        case ODataRegexStartOfText:
            _out += @"^";
            return YES;

        case ODataRegexEndOfText:
            _out += @"$";
            return YES;

        case ODataRegexEndOfTextOrLine:
            _out += @"(?=(?:\\r\\n|[\\n\\x0B\\f\\r\\x85\\u2028\\u2029])?$)";
            return YES;

        case ODataRegexStartOfLine:
        case ODataRegexEndOfLine:
            return [self fail:[self ecma] ? @"^ and $ at each line: OData's ECMAScript patterns have them at the ends only" :
                                            @"^ and $ at each line: MATCHES has them at the ends only"];

        case ODataRegexWordBoundary:
        case ODataRegexNotWordBoundary:
            if ([r unicode])
                return [self fail:@"a Unicode word boundary: a RegExp's \\b is of ASCII word characters"];

            _out += [r anchor] == ODataRegexWordBoundary ? @"\\b" : @"\\B";

            return YES;
    }

    return NO;
}

// A part of a sequence or a repeat, grouped where it would otherwise not
// hold together.
- (BOOL)write:(ODataRegex)r groupedFor:(int)outer
{
    var group = NO;

    switch ([r kind])
    {
        case ODataRegexAlternation:
            group = YES;
            break;

        case ODataRegexSequence:
            group = outer == ODataRegexRepeat ? [[r parts] count] != 1 : NO;
            break;

        case ODataRegexRepeat:
        case ODataRegexAnchor:
            group = outer == ODataRegexRepeat;
            break;

        default:
            break;
    }

    if (group)
        _out += @"(?:";

    if (![self write:r])
        return NO;

    if (group)
        _out += @")";

    return YES;
}

- (BOOL)write:(ODataRegex)r
{
    switch ([r kind])
    {
        case ODataRegexSequence:
            var parts = [r parts];

            for (var i = 0; i < parts.length; i++)
                if (![self write:parts[i] groupedFor:ODataRegexSequence])
                    return NO;

            return YES;

        case ODataRegexAlternation:
            var parts = [r parts];

            if (!parts.length)
            {
                _out += @"(?!)";

                return YES;
            }

            for (var i = 0; i < parts.length; i++)
            {
                if (i)
                    _out += @"|";

                if (![self write:parts[i]])
                    return NO;
            }

            return YES;

        case ODataRegexLiteral:
            [self character:[r character] inSet:NO];
            return YES;

        case ODataRegexAny:
            return [self any:[r any]];

        case ODataRegexSet:
            return [self set:r];

        case ODataRegexAnchor:
            return [self anchor:r];

        case ODataRegexGroup:
            _out += [r capturing] ? @"(" : @"(?:";

            if (![self write:[r part]])
                return NO;

            _out += @")";

            return YES;

        case ODataRegexLook:
            _out += [r behind] ? ([r negated] ? @"(?<!" : @"(?<=") : ([r negated] ? @"(?!" : @"(?=");

            if (![self write:[r part]])
                return NO;

            _out += @")";

            return YES;

        case ODataRegexRepeat:
            if (![self write:[r part] groupedFor:ODataRegexRepeat])
                return NO;

            var lo = [r minimum],
                hi = [r maximum];

            if (lo == 0 && hi == CPNotFound)
                _out += @"*";
            else if (lo == 1 && hi == CPNotFound)
                _out += @"+";
            else if (lo == 0 && hi == 1)
                _out += @"?";
            else if (hi == CPNotFound)
                _out += @"{" + lo + @",}";
            else if (lo == hi)
                _out += @"{" + lo + @"}";
            else
                _out += @"{" + lo + @"," + hi + @"}";

            if ([r lazy])
                _out += @"?";

            return YES;
    }

    return NO;
}

// LIKE: literals, and any character, alone (?) or any run of them (*).
- (BOOL)writeLike:(ODataRegex)r
{
    if ([r kind] == ODataRegexSequence)
    {
        var parts = [r parts];

        for (var i = 0; i < parts.length; i++)
            if (![self writeLike:parts[i]])
                return NO;

        return YES;
    }

    if ([r kind] == ODataRegexLiteral)
    {
        var c = OISCharacterString([r character]);

        if (c == "*" || c == "?" || c == "\\")
            _out += @"\\";

        _out += c;

        return YES;
    }

    if ([r kind] == ODataRegexAny && [r any] == ODataRegexAnyCharacter)
    {
        _out += @"?";

        return YES;
    }

    if ([r kind] == ODataRegexRepeat && [r minimum] == 0 && [r maximum] == CPNotFound && ![r lazy] && [[r part] kind] == ODataRegexAny &&
        [[r part] any] == ODataRegexAnyCharacter)
    {
        _out += @"*";

        return YES;
    }

    return [self fail:@"LIKE has only * and ?"];
}

@end

// MARK: - The tree

var OISMatchesAnchorsMatchLines = nil;

@implementation ODataRegex : CPObject
{
    int        _kind      @accessors(property=kind);
    CPArray    _parts     @accessors(property=parts);
    ODataRegex _part      @accessors(property=part);
    int        _character @accessors(property=character);
    int        _any       @accessors(property=any);
    CPArray    _members   @accessors(property=members);
    BOOL       _negated   @accessors(property=negated);
    int        _anchor    @accessors(property=anchor);
    BOOL       _unicode   @accessors(property=unicode);
    BOOL       _capturing @accessors(property=capturing);
    BOOL       _behind    @accessors(property=behind);
    int        _minimum   @accessors(property=minimum);
    int        _maximum   @accessors(property=maximum);
    BOOL       _lazy      @accessors(property=lazy);
}

+ (id)node:(int)kind
{
    var r = [[self alloc] init];

    [r setKind:kind];
    [r setParts:[]];
    [r setMembers:[]];
    [r setCharacter:0];
    [r setAny:0];
    [r setNegated:NO];
    [r setAnchor:0];
    [r setUnicode:NO];
    [r setCapturing:NO];
    [r setBehind:NO];
    [r setMinimum:0];
    [r setMaximum:0];
    [r setLazy:NO];

    return r;
}

// Read; nil, and why (ODataIncrementalStoreErrorSyntax for what is no
// pattern, ODataIncrementalStoreErrorUnsupportedExpression for what is one
// but not read here: back references, \p{...}...).
+ (id)regexWithString:(CPString)pattern dialect:(int)dialect error:(@ref)error
{
    var reader = [[OISRegexReader alloc] initWithString:pattern || @"" dialect:dialect],
        r = dialect == ODataRegexLike ? [reader readLike] : [reader read];

    if (!r && error)
        @deref(error) = [reader error] || OISRegexSyntax(@"not a pattern");

    return r;
}

// Written; nil, and why (ODataIncrementalStoreErrorUnsupportedExpression),
// where the dialect cannot say it exactly.
- (CPString)stringInDialect:(int)dialect error:(@ref)error
{
    var writer = [[OISRegexWriter alloc] initWithDialect:dialect],
        written = dialect == ODataRegexLike ? [writer writeLike:self] : [writer write:self];

    if (!written)
    {
        if (error)
            @deref(error) = [writer error];

        return nil;
    }

    return [writer out];
}

// OData's ECMAScript pattern (matchesPattern, Validation.Pattern) as the
// MATCHES pattern that finds it anywhere, as ECMAScript's RegExp test
// does; nil, and why, as above.
+ (CPString)matchesPatternFindingECMAScript:(CPString)pattern error:(@ref)error
{
    var r = [self regexWithString:pattern dialect:ODataRegexECMAScript error:error];

    if (!r)
        return nil;

    return [[r anywhere] stringInDialect:ODataRegexMatches error:error];
}

// Whether this platform's MATCHES takes ^ and $ at each line: Apple's
// does, Cappuccino's does not (asked of CPPredicate once).
+ (BOOL)matchesAnchorsMatchLines
{
    if (OISMatchesAnchorsMatchLines === nil)
        OISMatchesAnchorsMatchLines = !![[CPPredicate predicateWithFormat:@"SELF MATCHES %@", @".*^b"] evaluateWithObject:@"a\nb"];

    return OISMatchesAnchorsMatchLines;
}

// Built.
+ (id)sequence:(CPArray)parts
{
    var r = [self node:ODataRegexSequence];

    [r setParts:parts];

    return r;
}

+ (id)alternation:(CPArray)parts
{
    var r = [self node:ODataRegexAlternation];

    [r setParts:parts];

    return r;
}

+ (id)literal:(int)character
{
    var r = [self node:ODataRegexLiteral];

    [r setCharacter:character];

    return r;
}

// Its characters in sequence.
+ (id)literalString:(CPString)text
{
    var reader = [[OISRegexReader alloc] initWithString:text dialect:ODataRegexLike],
        parts = [];

    while (![reader atEnd])
        parts.push([self literal:[reader next]]);

    return parts.length == 1 ? parts[0] : [self sequence:parts];
}

+ (id)any:(int)kind
{
    var r = [self node:ODataRegexAny];

    [r setAny:kind];

    return r;
}

+ (id)set:(CPArray)members negated:(BOOL)negated
{
    var r = [self node:ODataRegexSet];

    [r setMembers:members];
    [r setNegated:!!negated];

    return r;
}

+ (id)anchor:(int)kind unicode:(BOOL)unicode
{
    var r = [self node:ODataRegexAnchor];

    [r setAnchor:kind];
    [r setUnicode:!!unicode];

    return r;
}

+ (id)group:(ODataRegex)part capturing:(BOOL)capturing
{
    var r = [self node:ODataRegexGroup];

    [r setPart:part];
    [r setCapturing:!!capturing];

    return r;
}

+ (id)look:(ODataRegex)part behind:(BOOL)behind negated:(BOOL)negated
{
    var r = [self node:ODataRegexLook];

    [r setPart:part];
    [r setBehind:!!behind];
    [r setNegated:!!negated];

    return r;
}

+ (id)repeat:(ODataRegex)part minimum:(int)minimum maximum:(int)maximum lazy:(BOOL)lazy
{
    var r = [self node:ODataRegexRepeat];

    [r setPart:part];
    [r setMinimum:minimum];
    [r setMaximum:maximum];
    [r setLazy:!!lazy];

    return r;
}

// Matched against the whole text: from its start to its end.
- (ODataRegex)whole
{
    // Anchored once: where the pattern starts or ends so already, not again.
    var parts = [_kind == ODataRegexSequence ? _parts : [self] copy],
        first = parts[0],
        last = parts[parts.length - 1];

    if (!([first kind] == ODataRegexAnchor && [first anchor] == ODataRegexStartOfText))
        parts.unshift([ODataRegex anchor:ODataRegexStartOfText unicode:NO]);

    if (!([last kind] == ODataRegexAnchor && [last anchor] == ODataRegexEndOfText))
        parts.push([ODataRegex anchor:ODataRegexEndOfText unicode:NO]);

    return [ODataRegex sequence:parts];
}

// Found anywhere in the text, as ECMAScript's test finds it, as a pattern
// of the whole text: anything, one character at a time, around it.
- (ODataRegex)anywhere
{
    var anything = [ODataRegex repeat:[ODataRegex any:ODataRegexAnyCodePoint] minimum:0 maximum:CPNotFound lazy:NO];

    return [ODataRegex sequence:[anything, [ODataRegex group:self capturing:NO], anything]];
}

// With each node block gives in its place (nil: the node, its parts
// replaced), from the leaves up.
- (ODataRegex)regexReplacing:(Function)block
{
    var copy = [ODataRegex node:_kind];

    [copy setCharacter:_character];
    [copy setAny:_any];
    [copy setMembers:_members];
    [copy setNegated:_negated];
    [copy setAnchor:_anchor];
    [copy setUnicode:_unicode];
    [copy setCapturing:_capturing];
    [copy setBehind:_behind];
    [copy setMinimum:_minimum];
    [copy setMaximum:_maximum];
    [copy setLazy:_lazy];

    var parts = [];

    for (var i = 0; i < _parts.length; i++)
        parts.push([_parts[i] regexReplacing:block]);

    [copy setParts:parts];
    [copy setPart:[_part regexReplacing:block]];

    return block(copy) || copy;
}

- (CPString)description
{
    var error = nil;

    return [self stringInDialect:ODataRegexMatches error:@ref(error)] || [CPString stringWithFormat:@"<%@>", [error localizedDescription]];
}

@end
