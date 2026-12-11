/*
 * OISXML.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataKit/OISXML.m (its header is
 * include/ODataKit/ODataXML.h).
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// XML documents where Foundation has no NSXMLDocument: the subset of NSXML
// ODataKit's client uses ($metadata read and written, a model file).
//
// ODataKit's is over NSXMLParser. Cappuccino has neither NSXMLParser nor
// NSXMLDocument, and the tests run under Node, which has no DOMParser, so
// the parser is here too: OISXMLParser, NSXMLParser's interface as far as
// ODataKit uses it, over a reader written in plain JavaScript (PORT, under
// "Reading").
//
// An XML document is a CPString here, as every body is in this
// translation: -initWithData:options:error: takes the text and
// -XMLDataWithOptions: gives it.

@import <Foundation/Foundation.j>

// OISXMLNodeKind
OISXMLInvalidKind = 0;
OISXMLDocumentKind = 1;
OISXMLElementKind = 2;
OISXMLAttributeKind = 3;
OISXMLNamespaceKind = 4;
OISXMLTextKind = 5;

// OISXMLNodeOptions
OISXMLNodeOptionsNone = 0;
OISXMLNodePrettyPrint = 1 << 17;         // NSXMLNodePrettyPrint's bit
OISXMLNodeCompactEmptyElement = 1 << 2;  // NSXMLNodeCompactEmptyElement's bit

// PORT: the names ODataKit's code writes (ODataXMLDocument is NSXMLDocument
// where Foundation has it, OISXMLDocument elsewhere) are OISXML's here.
ODataXMLElementKind = OISXMLElementKind;
ODataXMLNodePrettyPrint = OISXMLNodePrettyPrint;
ODataXMLNodeCompactEmptyElement = OISXMLNodeCompactEmptyElement;

// PORT: NSXMLParser's error domain and the codes of the errors the reader
// below gives.
OISXMLParserErrorDomain = @"NSXMLParserErrorDomain";
OISXMLParserInternalError = 1;
OISXMLParserEmptyDocumentError = 4;
OISXMLParserDocumentEndError = 5;
OISXMLParserUndeclaredEntityError = 26;
OISXMLParserAttributeRedefinedError = 42;
OISXMLParserGTRequiredError = 73;
OISXMLParserTagNameMismatchError = 76;
OISXMLParserPrematureDocumentEndError = 77;

// A node: an element, an attribute, a namespace declaration, or text.
@implementation OISXMLNode : CPObject
{
    int        _kind       @accessors(property=kind);
    // As written (edmx:Edmx).
    CPString   _name       @accessors(property=name);
    OISXMLNode _parent     @accessors(property=parent);
    CPArray    _childNodes @accessors(property=childNodes);
    CPString   _value;
}

+ (id)nodeOfKind:(int)kind name:(CPString)name value:(CPString)value
{
    var node = [[OISXMLNode alloc] init];

    [node setKind:kind];
    [node setName:name];
    node._value = value;

    return node;
}

+ (id)attributeWithName:(CPString)name stringValue:(CPString)value
{
    return [self nodeOfKind:OISXMLAttributeKind name:name value:value];
}

// A declaration: xmlns (name "") or xmlns:name.
+ (id)namespaceWithName:(CPString)name stringValue:(CPString)value
{
    return [self nodeOfKind:OISXMLNamespaceKind name:name value:value];
}

+ (id)textWithStringValue:(CPString)value
{
    return [self nodeOfKind:OISXMLTextKind name:nil value:value];
}

// Without its prefix (Edmx).
- (CPString)localName
{
    var name = [self name];

    if (name == nil)
        return nil;

    var colon = name.indexOf(@":");

    return colon < 0 ? name : name.substring(colon + 1);
}

- (CPArray)children
{
    return [self childNodes] ? [[self childNodes] copy] : nil;
}

// An attribute's or a text's value; an element's text, all of it (set: its
// children become that text).
- (CPString)stringValue
{
    var kind = [self kind];

    if (kind == OISXMLAttributeKind || kind == OISXMLNamespaceKind || kind == OISXMLTextKind)
        return _value;

    var text = @"",
        children = [self childNodes] || [];

    for (var i = 0; i < children.length; i++)
    {
        var child = children[i];

        if ([child kind] == OISXMLTextKind || [child kind] == OISXMLElementKind)
            text += [child stringValue] || @"";
    }

    return text;
}

- (void)setStringValue:(CPString)value
{
    var kind = [self kind];

    if (kind == OISXMLAttributeKind || kind == OISXMLNamespaceKind || kind == OISXMLTextKind)
    {
        _value = value;

        return;
    }

    [self setChildNodes:[CPMutableArray array]];

    if ([value length])
    {
        var text = [OISXMLNode textWithStringValue:value];

        [text setParent:self];
        [[self childNodes] addObject:text];
    }
}

@end

@implementation OISXMLElement : OISXMLNode
{
    CPString _URI @accessors(readonly, getter=URI);
    CPArray  _attributes;
    CPArray  _namespaces;
}

- (id)initWithName:(CPString)name
{
    return [self initWithName:name URI:nil];
}

// The namespace is the document's to declare (addNamespace:); kept as given.
- (id)initWithName:(CPString)name URI:(CPString)URI
{
    self = [super init];

    if (!self)
        return nil;

    [self setKind:OISXMLElementKind];
    [self setName:name];
    _URI = URI;
    [self setChildNodes:[CPMutableArray array]];
    _attributes = [CPMutableArray array];
    _namespaces = [CPMutableArray array];

    return self;
}

- (void)addChild:(OISXMLNode)child
{
    [child setParent:self];
    [[self childNodes] addObject:child];
}

- (void)addAttribute:(OISXMLNode)attribute
{
    // One of a name: the new replaces the old, as NSXMLElement's does.
    for (var i = 0; i < _attributes.length; i++)
    {
        if ([[_attributes[i] name] isEqualToString:[attribute name]])
        {
            [attribute setParent:self];
            _attributes[i] = attribute;

            return;
        }
    }

    [attribute setParent:self];
    [_attributes addObject:attribute];
}

- (void)addNamespace:(OISXMLNode)aNamespace
{
    [aNamespace setParent:self];
    [_namespaces addObject:aNamespace];
}

- (OISXMLNode)attributeForName:(CPString)name
{
    for (var i = 0; i < _attributes.length; i++)
    {
        if ([[_attributes[i] name] isEqualToString:name])
            return _attributes[i];
    }

    return nil;
}

// Its child elements of that name (as written).
- (CPArray)elementsForName:(CPString)name
{
    var found = [CPMutableArray array],
        children = [self childNodes];

    for (var i = 0; i < children.length; i++)
    {
        var child = children[i];

        if ([child kind] == OISXMLElementKind && [[child name] isEqualToString:name])
            [found addObject:child];
    }

    return found;
}

- (CPArray)attributes
{
    return [_attributes count] ? [_attributes copy] : nil;
}

- (CPArray)namespaces
{
    return [_namespaces count] ? [_namespaces copy] : nil;
}

@end

#pragma mark - Reading

// PORT: the reader ODataKit has in NSXMLParser. What it reads of XML 1.0:
// elements, attributes (xmlns declarations among them: no namespace
// processing, names as written), text, CDATA sections, the five predefined
// entities and numeric character references. Comments, processing
// instructions, the XML declaration and a document type declaration are
// read past. Line ends are \n, and white space in an attribute's value is
// a space, as XML has them (sections 2.11 and 3.3.3). Not well-formed is
// an error: a tag not closed or closed by another name, an attribute given
// twice or without a quoted value, an entity nobody declared, text outside
// the root element, a second root, no root at all. Names and characters
// are not checked against XML's productions.
//
// handler is called as the document goes by: start(name, attributes,
// names) with the attributes a plain object by name and their names in
// document order, end(name), text(string), cdata(string). Answers nil, or
// { code, message, line } for the first error, where reading stops.
var OISXMLPredefinedEntities = { "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'" };

OISXMLRead = function(/* String */ text, /* Object */ handler)
{
    var at = 0,
        length = 0,
        open = [],
        seenRoot = false,
        failure = null;

    var fail = function(code, message)
    {
        if (!failure)
        {
            var line = 1;

            for (var i = 0; i < at && i < length; i++)
                if (text.charCodeAt(i) === 10)
                    line++;

            failure = { code: code, message: message, line: line };
        }

        return null;
    };

    var isSpace = function(c)
    {
        return c === 32 || c === 9 || c === 10 || c === 13;
    };

    var skipSpace = function()
    {
        while (at < length && isSpace(text.charCodeAt(at)))
            at++;
    };

    // A name: up to white space or one of = / > < " '
    var readName = function()
    {
        var start = at;

        while (at < length)
        {
            var c = text.charCodeAt(at);

            if (isSpace(c) || c === 61 || c === 47 || c === 62 || c === 60 || c === 34 || c === 39)
                break;

            at++;
        }

        return text.substring(start, at);
    };

    // &amp; &#38; &#x26; in text and in attribute values.
    var decode = function(raw)
    {
        if (raw.indexOf("&") < 0)
            return raw;

        var out = "",
            from = 0;

        while (true)
        {
            var amp = raw.indexOf("&", from);

            if (amp < 0)
                break;

            var semi = raw.indexOf(";", amp);

            if (semi < 0)
                return fail(OISXMLParserUndeclaredEntityError, "an & that begins no entity reference");

            var name = raw.substring(amp + 1, semi),
                value = null;

            if (name.charAt(0) === "#")
            {
                var hex = name.charAt(1) === "x",
                    digits = name.substring(hex ? 2 : 1),
                    code = (hex ? /^[0-9a-fA-F]+$/ : /^[0-9]+$/).test(digits) ? parseInt(digits, hex ? 16 : 10) : -1;

                if (code <= 0 || code > 0x10FFFF)
                    return fail(OISXMLParserUndeclaredEntityError, "&" + name + "; is no character reference");

                if (code > 0xFFFF)
                    value = String.fromCharCode(0xD800 + ((code - 0x10000) >> 10), 0xDC00 + ((code - 0x10000) & 0x3FF));
                else
                    value = String.fromCharCode(code);
            }
            else if (Object.prototype.hasOwnProperty.call(OISXMLPredefinedEntities, name))
                value = OISXMLPredefinedEntities[name];
            else
                return fail(OISXMLParserUndeclaredEntityError, "the entity &" + name + "; is not declared");

            out += raw.substring(from, amp) + value;
            from = semi + 1;
        }

        return out + raw.substring(from);
    };

    // Past what ends with `end`, from `at`; false when it never ends.
    var skipPast = function(end, what)
    {
        var found = text.indexOf(end, at);

        if (found < 0)
        {
            at = length;
            fail(OISXMLParserPrematureDocumentEndError, what + " is not closed");

            return false;
        }

        at = found + end.length;

        return true;
    };

    var characters = function(raw)
    {
        if (!raw.length)
            return true;

        if (!open.length)
        {
            if (/^[ \t\n\r]*$/.test(raw))
                return true;

            fail(seenRoot ? OISXMLParserDocumentEndError : OISXMLParserEmptyDocumentError,
                 seenRoot ? "text after the root element" : "text before the root element");

            return false;
        }

        var decoded = decode(raw);

        if (decoded === null)
            return false;

        if (handler.text)
            handler.text(decoded);

        return true;
    };

    if (typeof text !== "string")
        text = (text === null || text === undefined) ? "" : String(text);

    if (text.charCodeAt(0) === 0xFEFF)
        text = text.substring(1);

    if (text.indexOf("\r") >= 0)
        text = text.replace(/\r\n?/g, "\n");

    length = text.length;

    while (at < length && !failure)
    {
        var lt = text.indexOf("<", at);

        if (lt < 0)
            lt = length;

        if (lt > at)
        {
            var raw = text.substring(at, lt);

            if (!characters(raw))
                break;

            at = lt;

            continue;
        }

        if (text.substr(at, 4) === "<!--")
        {
            at += 4;
            skipPast("-->", "a comment");
        }
        else if (text.substr(at, 9) === "<![CDATA[")
        {
            var start = at + 9;

            at = start;

            if (!skipPast("]]>", "a CDATA section"))
                break;

            if (!open.length)
            {
                fail(seenRoot ? OISXMLParserDocumentEndError : OISXMLParserEmptyDocumentError, "a CDATA section outside the root element");

                break;
            }

            var block = text.substring(start, at - 3);

            if (handler.cdata)
                handler.cdata(block);
            else if (handler.text && block.length)
                handler.text(block);
        }
        else if (text.substr(at, 2) === "<?")
        {
            // A processing instruction, the XML declaration among them.
            at += 2;
            skipPast("?>", "a processing instruction");
        }
        else if (text.substr(at, 2) === "<!")
        {
            // <!DOCTYPE ...>, with its internal subset if it has one.
            var depth = 0,
                quote = 0;

            at += 2;

            while (at < length)
            {
                var c = text.charCodeAt(at++);

                if (quote)
                {
                    if (c === quote)
                        quote = 0;
                }
                else if (c === 34 || c === 39)
                    quote = c;
                else if (c === 91)
                    depth++;
                else if (c === 93)
                    depth--;
                else if (c === 62 && depth <= 0)
                    break;
            }

            if (at >= length && text.charCodeAt(length - 1) !== 62)
                fail(OISXMLParserPrematureDocumentEndError, "a declaration is not closed");
        }
        else if (text.charCodeAt(at + 1) === 47)
        {
            // </name>
            at += 2;

            var name = readName();

            skipSpace();

            if (text.charCodeAt(at) !== 62)
            {
                fail(OISXMLParserGTRequiredError, "</" + name + " is not closed");

                break;
            }

            if (!open.length || open[open.length - 1] !== name)
            {
                fail(OISXMLParserTagNameMismatchError,
                     open.length ? "<" + open[open.length - 1] + "> is closed by </" + name + ">" : "</" + name + "> closes nothing");

                break;
            }

            at++;
            open.pop();

            if (handler.end)
                handler.end(name);
        }
        else
        {
            // <name attribute="value" ...> or <name .../>
            at++;

            var name = readName(),
                attributes = {},
                names = [],
                empty = false;

            if (!name.length)
            {
                fail(OISXMLParserInternalError, "a < that begins no tag");

                break;
            }

            if (!open.length && seenRoot)
            {
                fail(OISXMLParserDocumentEndError, "a second root element, <" + name + ">");

                break;
            }

            while (!failure)
            {
                skipSpace();

                if (at >= length)
                {
                    fail(OISXMLParserPrematureDocumentEndError, "<" + name + " is not closed");

                    break;
                }

                var c = text.charCodeAt(at);

                if (c === 62)
                {
                    at++;

                    break;
                }

                if (c === 47)
                {
                    if (text.charCodeAt(at + 1) !== 62)
                    {
                        fail(OISXMLParserGTRequiredError, "<" + name + " has a / that does not close it");

                        break;
                    }

                    at += 2;
                    empty = true;

                    break;
                }

                var attribute = readName();

                skipSpace();

                if (!attribute.length || text.charCodeAt(at) !== 61)
                {
                    fail(OISXMLParserInternalError, "an attribute of <" + name + "> has no value");

                    break;
                }

                at++;
                skipSpace();

                var quote = text.charCodeAt(at);

                if (quote !== 34 && quote !== 39)
                {
                    fail(OISXMLParserInternalError, "the value of " + attribute + " in <" + name + "> is not quoted");

                    break;
                }

                var close = text.indexOf(String.fromCharCode(quote), at + 1);

                if (close < 0)
                {
                    at = length;
                    fail(OISXMLParserPrematureDocumentEndError, "the value of " + attribute + " in <" + name + "> is not closed");

                    break;
                }

                var raw = text.substring(at + 1, close);

                if (raw.indexOf("<") >= 0)
                {
                    fail(OISXMLParserInternalError, "a < in the value of " + attribute + " in <" + name + ">");

                    break;
                }

                if (Object.prototype.hasOwnProperty.call(attributes, attribute))
                {
                    fail(OISXMLParserAttributeRedefinedError, attribute + " is given twice in <" + name + ">");

                    break;
                }

                var value = decode(raw.replace(/[\t\n]/g, " "));

                if (value === null)
                    break;

                at = close + 1;
                // defineProperty: a plain assignment of "__proto__" sets no property.
                Object.defineProperty(attributes, attribute, { value: value, enumerable: true, writable: true, configurable: true });
                names.push(attribute);
            }

            if (failure)
                break;

            seenRoot = true;

            if (handler.start)
                handler.start(name, attributes, names);

            if (empty)
            {
                if (handler.end)
                    handler.end(name);
            }
            else
                open.push(name);
        }
    }

    if (!failure && open.length)
    {
        at = length;
        fail(OISXMLParserPrematureDocumentEndError, "<" + open[open.length - 1] + "> is not closed");
    }

    if (!failure && !seenRoot)
        fail(OISXMLParserEmptyDocumentError, "there is no element in it");

    return failure;
};

// PORT: NSXMLParser, as far as ODataKit uses it: a delegate told of each
// element, its attributes and its text, in the document's order.
//
//   - (void)parser:(OISXMLParser)parser didStartElement:(CPString)name namespaceURI:(CPString)URI
//       qualifiedName:(CPString)qualified attributes:(CPDictionary)attributes;
//   - (void)parser:(OISXMLParser)parser didEndElement:(CPString)name namespaceURI:(CPString)URI
//       qualifiedName:(CPString)qualified;
//   - (void)parser:(OISXMLParser)parser foundCharacters:(CPString)string;
//   - (void)parser:(OISXMLParser)parser foundCDATA:(CPString)block;
//
// Each is optional. Namespaces are never processed (ODataKit sets
// shouldProcessNamespaces to NO): a name is as written, with its prefix,
// the namespace URI and the qualified name are nil, and an xmlns
// declaration is an attribute like any other. The CDATA block is its text,
// not data; a delegate without -parser:foundCDATA: has it as characters.
@implementation OISXMLParser : CPObject
{
    CPString _text;
    id       _delegate                      @accessors(property=delegate);
    BOOL     _shouldProcessNamespaces       @accessors(property=shouldProcessNamespaces);
    BOOL     _shouldReportNamespacePrefixes @accessors(property=shouldReportNamespacePrefixes);
    CPError  _parserError                   @accessors(readonly, getter=parserError);
}

- (id)initWithData:(CPString)data
{
    self = [super init];

    if (!self)
        return nil;

    _text = data;
    _shouldProcessNamespaces = NO;
    _shouldReportNamespacePrefixes = NO;

    return self;
}

// NO, with -parserError, for a document that is not well-formed; the
// delegate has been told of what came before the error.
- (BOOL)parse
{
    var delegate = _delegate,
        handler = {};

    _parserError = nil;

    if ([delegate respondsToSelector:@selector(parser:didStartElement:namespaceURI:qualifiedName:attributes:)])
        handler.start = function(name, attributes, names)
        {
            var dictionary = [CPMutableDictionary dictionary];

            // CAPPUCCINO: a CPDictionary breaks on the key "__proto__"; an
            // attribute of that name is left out.
            for (var i = 0; i < names.length; i++)
                if (names[i] !== "__proto__")
                    [dictionary setObject:attributes[names[i]] forKey:names[i]];

            [delegate parser:self didStartElement:name namespaceURI:nil qualifiedName:nil attributes:dictionary];
        };

    if ([delegate respondsToSelector:@selector(parser:didEndElement:namespaceURI:qualifiedName:)])
        handler.end = function(name)
        {
            [delegate parser:self didEndElement:name namespaceURI:nil qualifiedName:nil];
        };

    if ([delegate respondsToSelector:@selector(parser:foundCharacters:)])
        handler.text = function(string)
        {
            [delegate parser:self foundCharacters:string];
        };

    if ([delegate respondsToSelector:@selector(parser:foundCDATA:)])
        handler.cdata = function(block)
        {
            [delegate parser:self foundCDATA:block];
        };

    var failure = OISXMLRead(_text, handler);

    if (failure)
    {
        var userInfo = [CPMutableDictionary dictionary];

        [userInfo setObject:@"Line " + failure.line + @": " + failure.message forKey:CPLocalizedDescriptionKey];
        [userInfo setObject:failure.line forKey:@"NSXMLParserErrorLineNumber"];
        _parserError = [CPError errorWithDomain:OISXMLParserErrorDomain code:failure.code userInfo:userInfo];

        return NO;
    }

    return YES;
}

@end

// The tree, as the parser goes through the document (no namespace
// processing: names as written, xmlns declarations kept as namespaces).
@implementation OISXMLReader : CPObject
{
    OISXMLElement _root @accessors(property=root);
    CPArray       _open @accessors(property=open);
}

- (void)parser:(OISXMLParser)parser didStartElement:(CPString)name namespaceURI:(CPString)URI qualifiedName:(CPString)qualified
    attributes:(CPDictionary)attributes
{
    var element = [[OISXMLElement alloc] initWithName:qualified || name],
        keys = [[attributes allKeys] sortedArrayUsingSelector:@selector(compare:)];

    for (var i = 0; i < keys.length; i++)
    {
        var key = keys[i];

        if ([key isEqualToString:@"xmlns"])
            [element addNamespace:[OISXMLNode namespaceWithName:@"" stringValue:[attributes objectForKey:key]]];
        else if ([key hasPrefix:@"xmlns:"])
            [element addNamespace:[OISXMLNode namespaceWithName:[key substringFromIndex:6] stringValue:[attributes objectForKey:key]]];
        else
            [element addAttribute:[OISXMLNode attributeWithName:key stringValue:[attributes objectForKey:key]]];
    }

    if ([[self open] lastObject])
        [[[self open] lastObject] addChild:element];
    else
        [self setRoot:element];

    [[self open] addObject:element];
}

- (void)parser:(OISXMLParser)parser didEndElement:(CPString)name namespaceURI:(CPString)URI qualifiedName:(CPString)qualified
{
    [[self open] removeLastObject];
}

- (void)appendText:(CPString)string
{
    var element = [[self open] lastObject];

    if (!element || ![string length])
        return;

    var last = [[element childNodes] lastObject];

    if (last && [last kind] == OISXMLTextKind)
        [last setStringValue:[[last stringValue] stringByAppendingString:string]];
    else
        [element addChild:[OISXMLNode textWithStringValue:string]];
}

- (void)parser:(OISXMLParser)parser foundCharacters:(CPString)string
{
    [self appendText:string];
}

- (void)parser:(OISXMLParser)parser foundCDATA:(CPString)block
{
    [self appendText:block];
}

@end

#pragma mark - Writing

var OISEscaped = function(/* CPString */ text, /* BOOL */ attribute)
{
    var out = @"";

    for (var i = 0; i < text.length; i++)
    {
        var c = text.charAt(i);

        switch (c)
        {
            case "&": out += @"&amp;"; break;
            case "<": out += @"&lt;"; break;
            case ">": out += @"&gt;"; break;
            case "\"": out += attribute ? @"&quot;" : @"\""; break;
            default: out += c;
        }
    }

    return out;
};

// PORT: out is an array of the pieces, joined by -XMLStringWithOptions:
// (ODataKit appends to an NSMutableString).
var OISWrite = function(/* OISXMLNode */ node, /* Array */ out, /* int */ options, /* int */ depth)
{
    var pretty = (options & OISXMLNodePrettyPrint) != 0;

    if ([node kind] == OISXMLTextKind)
    {
        out.push(OISEscaped([node stringValue] || @"", NO));

        return;
    }

    if ([node kind] != OISXMLElementKind)
        return;

    var element = node,
        indent = pretty ? new Array(depth * 4 + 1).join(" ") : @"";

    out.push(indent + @"<" + [element name]);

    var namespaces = [element namespaces] || [];

    for (var i = 0; i < namespaces.length; i++)
    {
        var declaration = namespaces[i],
            name = [[declaration name] length] ? [@"xmlns:" stringByAppendingString:[declaration name]] : @"xmlns";

        out.push(@" " + name + @"=\"" + OISEscaped([declaration stringValue] || @"", YES) + @"\"");
    }

    var attributes = [element attributes] || [];

    for (var i = 0; i < attributes.length; i++)
    {
        var attribute = attributes[i];

        out.push(@" " + [attribute name] + @"=\"" + OISEscaped([attribute stringValue] || @"", YES) + @"\"");
    }

    var children = [element childNodes];

    if (![children count])
    {
        out.push((options & OISXMLNodeCompactEmptyElement) ? @"/>" : @"></" + [element name] + @">");

        if (pretty)
            out.push(@"\n");

        return;
    }

    out.push(@">");

    var elementsOnly = YES;

    for (var i = 0; i < children.length; i++)
    {
        var child = children[i];

        if ([child kind] == OISXMLTextKind && /[^ \t\n\r]/.test([child stringValue] || @""))
            elementsOnly = NO;
    }

    if (pretty && elementsOnly)
    {
        out.push(@"\n");

        for (var i = 0; i < children.length; i++)
            if ([children[i] kind] == OISXMLElementKind)
                OISWrite(children[i], out, options, depth + 1);

        out.push(indent + @"</" + [element name] + @">\n");

        return;
    }

    for (var i = 0; i < children.length; i++)
        OISWrite(children[i], out, options & ~OISXMLNodePrettyPrint, 0);

    out.push(@"</" + [element name] + @">");

    if (pretty)
        out.push(@"\n");
};

@implementation OISXMLDocument : OISXMLNode
{
    CPString _version           @accessors(property=version);
    CPString _characterEncoding @accessors(property=characterEncoding);
    BOOL     _standalone        @accessors(getter=isStandalone, setter=setStandalone:);
}

// Read: its elements, attributes, namespaces and text (whitespace kept);
// nil, with the parser's error, when it is not well-formed.
- (id)initWithData:(CPString)data options:(int)options error:(@ref)error
{
    self = [super init];

    if (!self)
        return nil;

    [self setKind:OISXMLDocumentKind];
    _standalone = NO;

    var parser = [[OISXMLParser alloc] initWithData:data];

    [parser setShouldProcessNamespaces:NO];
    [parser setShouldReportNamespacePrefixes:NO];

    var reader = [[OISXMLReader alloc] init];

    [reader setOpen:[CPMutableArray array]];
    [parser setDelegate:reader];

    if (![parser parse] || ![reader root])
    {
        if (error)
            @deref(error) = [parser parserError] || [CPError errorWithDomain:OISXMLParserErrorDomain code:OISXMLParserEmptyDocumentError userInfo:nil];

        return nil;
    }

    [self setChildNodes:[CPMutableArray arrayWithObject:[reader root]]];
    [[reader root] setParent:self];

    return self;
}

- (id)initWithRootElement:(OISXMLElement)element
{
    self = [super init];

    if (!self)
        return nil;

    [self setKind:OISXMLDocumentKind];
    _standalone = NO;
    [self setChildNodes:[CPMutableArray array]];

    if (element)
    {
        [element setParent:self];
        [[self childNodes] addObject:element];
    }

    return self;
}

- (OISXMLElement)rootElement
{
    var children = [self childNodes] || [];

    for (var i = 0; i < children.length; i++)
    {
        if ([children[i] kind] == OISXMLElementKind)
            return children[i];
    }

    return nil;
}

// Written: OISXMLNodeCompactEmptyElement (<a/>), OISXMLNodePrettyPrint.
- (CPString)XMLStringWithOptions:(int)options
{
    var out = [];

    if ([self version] || [self characterEncoding])
    {
        out.push(@"<?xml version=\"" + ([self version] || @"1.0") + @"\"");

        if ([self characterEncoding])
            out.push(@" encoding=\"" + [self characterEncoding] + @"\"");

        if ([self isStandalone])
            out.push(@" standalone=\"yes\"");

        out.push(@"?>");

        if (options & OISXMLNodePrettyPrint)
            out.push(@"\n");
    }

    if ([self rootElement])
        OISWrite([self rootElement], out, options, 0);

    return out.join("");
}

// PORT: the text, as every body is in this translation (ODataKit's is its
// UTF-8 data).
- (CPString)XMLDataWithOptions:(int)options
{
    return [self XMLStringWithOptions:options];
}

@end
