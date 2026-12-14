// Copyright (C) 2026 OIS contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// Writes Tests/Fixtures/NSXMLTrees.json: the documents Tests/ODataXMLTest.j
// reads with OISXML, as NSXMLDocument reads them. ODataKit's ODataXMLTests
// holds OISXML to NSXML in the same process; a page has no NSXML, so what
// it reads is kept here. On macOS, after a change to the documents (or to
// ODataKit's snapshots of $metadata):
//
//   clang -fobjc-arc -framework Foundation Scripts/nsxml-trees.m -o /tmp/nsxml-trees
//   /tmp/nsxml-trees ../ODataKit/Tests/Snapshots > Tests/Fixtures/NSXMLTrees.json

#import <Foundation/Foundation.h>

// A node's attributes or namespace declarations, by name.
static NSDictionary *Named(NSArray *nodes)
{
  NSMutableDictionary *named = [NSMutableDictionary dictionary];
  for (NSXMLNode *node in nodes) named[node.name ?: @""] = node.stringValue ?: @"";
  return named;
}

// Names, attributes, declarations, child elements, and a leaf's text.
static NSDictionary *Tree(NSXMLElement *element)
{
  NSMutableArray *children = [NSMutableArray array];
  for (NSXMLNode *child in element.children) {
    if (child.kind == NSXMLElementKind) [children addObject:Tree((NSXMLElement *)child)];
  }
  NSMutableDictionary *tree = [@{ @"name": element.name ?: @"", @"localName": element.localName ?: @"",
                                  @"attributes": Named(element.attributes), @"namespaces": Named(element.namespaces),
                                  @"children": children } mutableCopy];
  if (!children.count) tree[@"text"] = element.stringValue ?: @"";
  return tree;
}

static NSDictionary *Read(NSData *data)
{
  NSXMLDocument *document = [[NSXMLDocument alloc] initWithData:data options:0 error:NULL];
  return Tree(document.rootElement);
}

static NSData *SnapshotXML(NSString *directory, NSString *path)
{
  NSData *file = [NSData dataWithContentsOfFile:[directory stringByAppendingPathComponent:path]];
  NSDictionary *snapshot = [NSJSONSerialization JSONObjectWithData:file options:0 error:NULL];
  return [snapshot[@"response"][@"bodyXML"] dataUsingEncoding:NSUTF8StringEncoding];
}

int main(int argc, const char *argv[])
{
  @autoreleasepool {
    if (argc != 2) {
      fprintf(stderr, "usage: nsxml-trees <ODataKit's Tests/Snapshots>\n");
      return 2;
    }
    NSString *snapshots = @(argv[1]);
    NSString *crafted = @"<?xml version=\"1.0\" encoding=\"utf-8\"?>\n"
                        @"<a:Root xmlns:a=\"urn:a\" xmlns=\"urn:default\" Version=\"4.01\">\n"
                        @"  <Item Name=\"x &amp; y\" Note=\"&quot;quoted&quot; &lt;tag&gt;\"/>\n"
                        @"  <Text>one &amp; two</Text>\n"
                        @"  <Data><![CDATA[<raw> & stuff]]></Data>\n"
                        @"  <Empty></Empty>\n"
                        @"  <a:Nested><Inner Value=\"1\"/><Inner Value=\"2\">text</Inner></a:Nested>\n"
                        @"</a:Root>";

    // The document ODataXMLTest builds with OISXML, built with NSXML,
    // written, and read back.
    NSXMLElement *root = [[NSXMLElement alloc] initWithName:@"edmx:Edmx" URI:@"urn:edmx"];
    [root addNamespace:[NSXMLNode namespaceWithName:@"edmx" stringValue:@"urn:edmx"]];
    [root addAttribute:[NSXMLNode attributeWithName:@"Version" stringValue:@"4.01"]];
    NSXMLElement *schema = [[NSXMLElement alloc] initWithName:@"Schema"];
    [schema addNamespace:[NSXMLNode namespaceWithName:@"" stringValue:@"urn:edm"]];
    [schema addAttribute:[NSXMLNode attributeWithName:@"Namespace" stringValue:@"A & \"B\" <C>"]];
    NSXMLElement *string = [[NSXMLElement alloc] initWithName:@"String"];
    string.stringValue = @"x < y & z";
    [schema addChild:string];
    [schema addChild:[[NSXMLElement alloc] initWithName:@"Empty"]];
    [root addChild:schema];
    NSXMLDocument *document = [[NSXMLDocument alloc] initWithRootElement:root];

    NSDictionary *trees = @{
      @"metadata.json": Read(SnapshotXML(snapshots, @"metadata.json")),
      @"Zoo/metadata.json": Read(SnapshotXML(snapshots, @"Zoo/metadata.json")),
      @"crafted": @{ @"source": crafted, @"tree": Read([crafted dataUsingEncoding:NSUTF8StringEncoding]) },
      @"written": Read([document XMLDataWithOptions:NSXMLNodeCompactEmptyElement]),
    };
    NSData *json = [NSJSONSerialization dataWithJSONObject:trees options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error:NULL];
    fwrite(json.bytes, 1, json.length, stdout);
    fputc('\n', stdout);
  }
  return 0;
}
