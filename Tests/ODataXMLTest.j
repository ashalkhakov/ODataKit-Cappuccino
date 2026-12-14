/*
 * ODataXMLTest.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Tests/ODataXMLTests.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// OISXML, what ODataKit's client reads and writes XML with where Foundation
// has no NSXMLDocument, held to NSXML.
//
// PORT: ODataKit reads each document with OISXML and with NSXML in the
// same process, and compares the two trees. A page has no NSXML, so the
// trees NSXMLDocument reads are kept, in Tests/Fixtures/NSXMLTrees.json,
// which Scripts/nsxml-trees.m writes on macOS: names, attributes,
// declarations, child elements, and a leaf's text. Make it again when the
// documents here change, or ODataKit's snapshots of $metadata.

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>

@import "../ODataKit/OISXML.j"
@import "OISCatalogModel.j"

var OXTTreesCached = nil;

// What NSXML reads, by document.
var OXTTrees = function()
{
    if (!OXTTreesCached)
        OXTTreesCached = JSON.parse(process.mainModule.require("fs").readFileSync(process.cwd() + @"/Tests/Fixtures/NSXMLTrees.json", "utf8"));

    return OXTTreesCached;
};

// A node's attributes or namespace declarations, by name, as JSON text
// with the names in order.
var OXTNamed = function(/* CPArray */ nodes)
{
    var named = {};

    for (var i = 0; i < [nodes count]; i++)
        named[[nodes[i] name] || @""] = [nodes[i] stringValue] || @"";

    return OXTSorted(named);
};

var OXTSorted = function(/* Object */ named)
{
    var sorted = {};

    Object.keys(named).sort().forEach(function(name)
    {
        sorted[name] = named[name];
    });

    return JSON.stringify(sorted);
};

var OXTElements = function(/* OISXMLElement */ element)
{
    var elements = [],
        children = [element children];

    for (var i = 0; i < [children count]; i++)
    {
        if ([children[i] kind] == OISXMLElementKind)
            elements.push(children[i]);
    }

    return elements;
};

@implementation ODataXMLTest : OJTestCase

// The same tree: names, attributes, declarations, child elements, and a
// leaf's text.
- (void)assertElement:(OISXMLElement)ours sameAs:(Object)theirs path:(CPString)path
{
    [self assert:theirs["name"] equals:[ours name] message:path];
    [self assert:theirs["localName"] equals:[ours localName] message:path];
    [self assert:OXTSorted(theirs["attributes"]) equals:OXTNamed([ours attributes]) message:path + @" attributes"];
    [self assert:OXTSorted(theirs["namespaces"]) equals:OXTNamed([ours namespaces]) message:path + @" namespaces"];

    var mine = OXTElements(ours),
        other = theirs["children"];

    [self assert:other.length equals:mine.length message:path + @" children"];

    if (!mine.length)
        [self assert:theirs["text"] equals:[ours stringValue] message:path + @" text"];

    for (var i = 0; i < Math.min(mine.length, other.length); i++)
        [self assertElement:mine[i] sameAs:other[i] path:path + @"/" + [mine[i] name] + @"[" + i + @"]"];
}

- (void)assert:(CPString)data readsAs:(Object)theirs
{
    var error = nil,
        ours = [[OISXMLDocument alloc] initWithData:data options:0 error:@ref(error)];

    [self assertNotNull:ours message:[error description]];
    [self assertNotNull:theirs message:@"NSXML's tree is in Tests/Fixtures/NSXMLTrees.json"];
    [self assertElement:[ours rootElement] sameAs:theirs path:[[ours rootElement] name] || @"?"];
}

- (CPString)snapshotXML:(CPString)path
{
    var file = OISSnapshotDirectory() + @"/" + path,
        snapshot = JSON.parse(process.mainModule.require("fs").readFileSync(file, "utf8"));

    return snapshot["response"]["bodyXML"];
}

- (void)testReadsMetadataAsNSXMLDoes
{
    [self assert:[self snapshotXML:@"metadata.json"] readsAs:OXTTrees()["metadata.json"]];
    [self assert:[self snapshotXML:@"Zoo/metadata.json"] readsAs:OXTTrees()["Zoo/metadata.json"]];

    var crafted = @"<?xml version=\"1.0\" encoding=\"utf-8\"?>\n" +
                  @"<a:Root xmlns:a=\"urn:a\" xmlns=\"urn:default\" Version=\"4.01\">\n" +
                  @"  <Item Name=\"x &amp; y\" Note=\"&quot;quoted&quot; &lt;tag&gt;\"/>\n" +
                  @"  <Text>one &amp; two</Text>\n" +
                  @"  <Data><![CDATA[<raw> & stuff]]></Data>\n" +
                  @"  <Empty></Empty>\n" +
                  @"  <a:Nested><Inner Value=\"1\"/><Inner Value=\"2\">text</Inner></a:Nested>\n" +
                  @"</a:Root>";

    // The document NSXML read is this one.
    [self assert:OXTTrees()["crafted"]["source"] equals:crafted];
    [self assert:crafted readsAs:OXTTrees()["crafted"]["tree"]];
}

- (void)testRefusesWhatIsNotWellFormed
{
    var error = nil;

    [self assertNull:[[OISXMLDocument alloc] initWithData:@"<a><b></a>" options:0 error:@ref(error)]];
    [self assertNotNull:error];
}

// The same document built with both, written, and read back.
// PORT: NSXML's is built and written by Scripts/nsxml-trees.m, and what
// NSXML reads of its own writing is the tree kept. What OISXML writes is
// read back by OISXML alone: ODataKit has NSXML read it too.
- (void)testWritesWhatNSXMLReadsAlike
{
    var root = [[OISXMLElement alloc] initWithName:@"edmx:Edmx" URI:@"urn:edmx"];

    [root addNamespace:[OISXMLNode namespaceWithName:@"edmx" stringValue:@"urn:edmx"]];
    [root addAttribute:[OISXMLNode attributeWithName:@"Version" stringValue:@"4.01"]];

    var schema = [[OISXMLElement alloc] initWithName:@"Schema"];

    [schema addNamespace:[OISXMLNode namespaceWithName:@"" stringValue:@"urn:edm"]];
    [schema addAttribute:[OISXMLNode attributeWithName:@"Namespace" stringValue:@"A & \"B\" <C>"]];

    var string = [[OISXMLElement alloc] initWithName:@"String"];

    [string setStringValue:@"x < y & z"];
    [schema addChild:string];
    [schema addChild:[[OISXMLElement alloc] initWithName:@"Empty"]];
    [root addChild:schema];

    var ours = [[OISXMLDocument alloc] initWithRootElement:root];

    [ours setVersion:@"1.0"];
    [ours setCharacterEncoding:@"utf-8"];

    var choices = [OISXMLNodeCompactEmptyElement, OISXMLNodeCompactEmptyElement | OISXMLNodePrettyPrint];

    for (var i = 0; i < 2; i++)
    {
        var written = [ours XMLDataWithOptions:choices[i]],
            error = nil,
            // Read back by OISXML, against NSXML's reading of NSXML's writing.
            again = [[OISXMLDocument alloc] initWithData:written options:0 error:@ref(error)];

        [self assertNotNull:again message:written + @": " + error];
        [self assertElement:[again rootElement] sameAs:OXTTrees()["written"] path:@"edmx:Edmx"];
        [self assert:@"edmx:Edmx" equals:[[again rootElement] name]];
    }

    var compact = [ours XMLStringWithOptions:OISXMLNodeCompactEmptyElement];

    [self assertTrue:[compact hasPrefix:@"<?xml version=\"1.0\" encoding=\"utf-8\"?>"] message:compact];
    [self assertTrue:compact.indexOf(@"<Empty/>") >= 0 message:compact];
    [self assertTrue:compact.indexOf(@"Namespace=\"A &amp; &quot;B&quot; &lt;C&gt;\"") >= 0 message:compact];
    [self assertTrue:compact.indexOf(@"<String>x &lt; y &amp; z</String>") >= 0 message:compact];
}

@end
