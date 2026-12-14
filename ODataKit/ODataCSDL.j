/*
 * ODataCSDL.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataKit/ODataCSDL.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// CSDL in JSON (OData CSDL JSON Format 4.01) and in XML.
//
// $metadata comes in two formats that say the same: CSDL XML, which the
// schema reader speaks, and CSDL JSON. These turn one into the other:
// entity, complex and enumeration types, type definitions, terms, actions
// and functions with their overloads, the entity container, references
// and includes, and annotations, inline and targeted, with constant and
// dynamic expressions. Two defaults differ between them, and are kept:
// $Nullable is false when absent in JSON (true in XML), and $Type is
// Edm.String.
//
// PORT: both documents are text, as every body is here, and the JSON
// between them is JavaScript's own (objects, arrays, numbers, booleans,
// null), as at the wire. A number of more digits than a JavaScript number
// keeps is written into JSON as it was in the XML (OISRawNumber); read
// from JSON it is the number JSON.parse makes of it.

@import <Foundation/Foundation.j>
@import "OISXML.j"
@import "ODataError.j"

var OISEdmxNS = @"http://docs.oasis-open.org/odata/ns/edmx",
    OISEdmNS = @"http://docs.oasis-open.org/odata/ns/edm";

// The expression elements with a value in an attribute of the same name
// (<Annotation Term="T" String="x"/>) or as their text.
var OISConstants = function()
{
    return [@"String", @"Int", @"Float", @"Decimal", @"Bool", @"Date", @"DateTimeOffset", @"Duration",
            @"Guid", @"TimeOfDay", @"Binary", @"EnumMember"];
};

var OISPaths = function()
{
    return [@"Path", @"PropertyPath", @"NavigationPropertyPath", @"AnnotationPath", @"ModelElementPath"];
};

var OISLocal = function(/* OISXMLNode */ node)
{
    var name = [node localName] || [node name],
        colon = name.indexOf(@":");

    return colon == -1 ? name : name.substring(colon + 1);
};

var OISAttr = function(/* OISXMLElement */ e, /* CPString */ name)
{
    var attribute = [e attributeForName:name];

    return attribute ? [attribute stringValue] : nil;
};

var OISChildren = function(/* OISXMLElement */ e)
{
    var out = [],
        children = [e children];

    for (var i = 0; i < [children count]; i++)
        if ([children[i] kind] == ODataXMLElementKind)
            out.push(children[i]);

    return out;
};

// PORT only: a number as its digits, where a JavaScript number would not
// keep them; OISCSDLText writes them as they are.
var OISRawNumber = function(text)
{
    this.text = text;
};

var OISNumber = function(text)
{
    if (text == nil)
        return nil;

    if (!/^[-+]?(\d+\.?\d*|\.\d+)([eE][-+]?\d+)?$/.test(text))
        return text;

    var n = Number(text);

    if (String(n) === text)
        return n;

    // The same value written otherwise (1.50, +2), or one a double rounds.
    var digits = text.replace(/^[-+]/, @"").replace(/[eE].*$/, @"").replace(@".", @"").replace(/^0+/, @"");

    return digits.length > 15 ? new OISRawNumber(text.replace(/^\+/, @"")) : n;
};

// PORT only: NSJSONSerialization's NSJSONWritingSortedKeys.
var OISCSDLText = function(value)
{
    if (value == nil)
        return @"null";

    if (value instanceof OISRawNumber)
        return value.text;

    if (Array.isArray(value))
    {
        var items = [];

        for (var i = 0; i < value.length; i++)
            items.push(OISCSDLText(value[i]));

        return @"[" + items.join(@",") + @"]";
    }

    if (typeof value === "object")
    {
        var keys = Object.keys(value).sort(),
            members = [];

        for (var i = 0; i < keys.length; i++)
            members.push(JSON.stringify(keys[i]) + @":" + OISCSDLText(value[keys[i]]));

        return @"{" + members.join(@",") + @"}";
    }

    return JSON.stringify(value);
};

var OISHas = function(object, key)
{
    return object != nil && Object.prototype.hasOwnProperty.call(object, key);
};

// A member of a JSON object; nil where it has none.
var OISGet = function(object, key)
{
    return OISHas(object, key) && object[key] !== null ? object[key] : nil;
};

var OISSortedKeys = function(object)
{
    return object != nil && typeof object === "object" && !Array.isArray(object) ? Object.keys(object).sort() : [];
};

var OISIsObject = function(value)
{
    return value != nil && typeof value === "object" && !Array.isArray(value);
};

var OISWhitespaceSeparated = function(text)
{
    return text.split(/[ \t]/);
};

var OISEl = function(name)
{
    return [[OISXMLElement alloc] initWithName:name];
};

// JSON's true and false.
var OISIsBool = function(value)
{
    return typeof value === "boolean";
};

var OISSet = function(/* OISXMLElement */ e, /* CPString */ name, value)
{
    if (value == nil)
        return;

    var text = OISIsBool(value) ? (value ? @"true" : @"false") : String(value);

    [e addAttribute:[OISXMLNode attributeWithName:name stringValue:text]];
};

@implementation ODataCSDL : CPObject

// MARK: - XML to JSON

// A constant as JSON has it: numbers and booleans as themselves, the rest
// as strings, an enumeration's members as their names ("Read,Write").
+ (id)constant:(CPString)kind text:(CPString)text
{
    if (kind === @"Bool")
        return text === @"true";

    if (kind === @"Int" || kind === @"Decimal")
    {
        var number = OISNumber(text);

        return number != nil ? number : text;
    }

    if (kind === @"Float")
    {
        if (text === @"INF" || text === @"-INF" || text === @"NaN")
            return text;

        var number = parseFloat(text);

        return isNaN(number) ? 0 : number;
    }

    if (kind === @"EnumMember")
    {
        var members = [],
            parts = OISWhitespaceSeparated(text || @"");

        for (var i = 0; i < parts.length; i++)
        {
            var member = parts[i];

            if (!member.length)
                continue;

            var slash = member.lastIndexOf(@"/");

            members.push(slash == -1 ? member : member.substring(slash + 1));
        }

        return members.join(@",");
    }

    return text != nil ? text : @"";
}

+ (id)expression:(OISXMLElement)e
{
    var kind = OISLocal(e);

    if (kind === @"Null")
        return null;

    if (OISConstants().indexOf(kind) != -1)
        return [self constant:kind text:[e stringValue]];

    if (OISPaths().indexOf(kind) != -1)
    {
        var path = {};

        path[@"$" + kind] = [e stringValue] || @"";

        return path;
    }

    if (kind === @"Collection")
    {
        var items = [],
            children = OISChildren(e);

        for (var i = 0; i < children.length; i++)
            items.push([self expression:children[i]]);

        return items;
    }

    if (kind === @"Record")
    {
        var record = {},
            children = OISChildren(e);

        if (OISAttr(e, @"Type") != nil)
            record[@"@type"] = @"#" + OISAttr(e, @"Type");

        for (var i = 0; i < children.length; i++)
        {
            var child = children[i];

            if (OISLocal(child) === @"Annotation")
            {
                [self annotation:child into:record prefix:@""];
                continue;
            }

            var property = OISAttr(child, @"Property");

            if (property == nil)
                continue;

            record[property] = [self annotationValue:child];

            var inner = OISChildren(child);

            for (var j = 0; j < inner.length; j++)
                if (OISLocal(inner[j]) === @"Annotation")
                    [self annotation:inner[j] into:record prefix:property];
        }

        return record;
    }

    // A dynamic expression: $Kind with its operands, its attributes as $Attr.
    var dynamic = {},
        attributes = [e attributes],
        operands = [],
        children = OISChildren(e);

    for (var i = 0; i < [attributes count]; i++)
        dynamic[@"$" + OISLocal(attributes[i])] = [attributes[i] stringValue];

    for (var i = 0; i < children.length; i++)
    {
        if (OISLocal(children[i]) === @"Annotation")
            [self annotation:children[i] into:dynamic prefix:@""];
        else
            operands.push([self expression:children[i]]);
    }

    var single = [@"Not", @"Cast", @"IsOf", @"LabeledElement", @"UrlRef", @"Neg"].indexOf(kind) != -1;

    if (!operands.length && [[e stringValue] length])
        dynamic[@"$" + kind] = [e stringValue];  // LabeledElementReference
    else
        dynamic[@"$" + kind] = single && operands.length == 1 ? operands[0] : operands;

    // Apply's Function, Cast's Type: $Function, $Type.
    return dynamic;
}

// An annotation's (or a property value's) value: an attribute, or its one
// expression, or true for a tag.
+ (id)annotationValue:(OISXMLElement)e
{
    var constants = OISConstants(),
        paths = OISPaths();

    for (var i = 0; i < constants.length; i++)
    {
        var text = OISAttr(e, constants[i]);

        if (text != nil)
            return [self constant:constants[i] text:text];
    }

    for (var i = 0; i < paths.length; i++)
    {
        var text = OISAttr(e, paths[i]);

        if (text != nil)
        {
            var path = {};

            path[@"$" + paths[i]] = text;

            return path;
        }
    }

    if (OISAttr(e, @"UrlRef") != nil)
        return { @"$UrlRef": OISAttr(e, @"UrlRef") };

    var children = OISChildren(e);

    for (var i = 0; i < children.length; i++)
        if (OISLocal(children[i]) !== @"Annotation")
            return [self expression:children[i]];

    return true;
}

+ (void)annotation:(OISXMLElement)e into:(Object)into prefix:(CPString)prefix
{
    var key = prefix + @"@" + OISAttr(e, @"Term");

    if (OISAttr(e, @"Qualifier") != nil)
        key = key + @"#" + OISAttr(e, @"Qualifier");

    into[key] = [self annotationValue:e];

    var inner = OISChildren(e);

    for (var i = 0; i < inner.length; i++)
        if (OISLocal(inner[i]) === @"Annotation")
            [self annotation:inner[i] into:into prefix:key];
}

+ (void)annotationsOf:(OISXMLElement)e into:(Object)into
{
    var children = OISChildren(e);

    for (var i = 0; i < children.length; i++)
        if (OISLocal(children[i]) === @"Annotation")
            [self annotation:children[i] into:into prefix:@""];
}

// Type="Collection(NS.T)" Nullable= MaxLength= ...: $Type, $Collection,
// $Nullable (true only, the default being false), and the facets.
+ (void)typeOf:(OISXMLElement)e into:(Object)into nullableDefault:(BOOL)xmlDefault
{
    var type = OISAttr(e, @"Type");

    if (type != nil && [type hasPrefix:@"Collection("] && [type hasSuffix:@")"])
    {
        into[@"$Collection"] = true;
        type = type.substring(11, type.length - 1);
    }

    if (type != nil && type !== @"Edm.String")
        into[@"$Type"] = type;

    var nullable = OISAttr(e, @"Nullable"),
        isNullable = nullable != nil ? nullable === @"true" : xmlDefault,
        facets = [@"MaxLength", @"Precision", @"Scale", @"SRID"];

    if (isNullable)
        into[@"$Nullable"] = true;

    for (var i = 0; i < facets.length; i++)
    {
        var value = OISAttr(e, facets[i]);

        if (value != nil)
            into[@"$" + facets[i]] = OISNumber(value);
    }

    if (OISAttr(e, @"Unicode") === @"false")
        into[@"$Unicode"] = false;

    if (OISAttr(e, @"DefaultValue") != nil)
        into[@"$DefaultValue"] = OISAttr(e, @"DefaultValue");
}

+ (Object)structured:(OISXMLElement)e kind:(CPString)kind
{
    var type = { @"$Kind": kind },
        flags = [@"Abstract", @"OpenType", @"HasStream"],
        children = OISChildren(e);

    if (OISAttr(e, @"BaseType") != nil)
        type[@"$BaseType"] = OISAttr(e, @"BaseType");

    for (var i = 0; i < flags.length; i++)
        if (OISAttr(e, flags[i]) === @"true")
            type[@"$" + flags[i]] = true;

    for (var i = 0; i < children.length; i++)
    {
        var child = children[i],
            name = OISLocal(child);

        if (name === @"Key")
        {
            var key = [],
                refs = OISChildren(child);

            for (var j = 0; j < refs.length; j++)
            {
                var alias = OISAttr(refs[j], @"Alias");

                if (alias != nil)
                {
                    var aliased = {};

                    aliased[alias] = OISAttr(refs[j], @"Name");
                    key.push(aliased);
                }
                else
                    key.push(OISAttr(refs[j], @"Name"));
            }

            type[@"$Key"] = key;
        }
        else if (name === @"Property")
        {
            var property = {};

            [self typeOf:child into:property nullableDefault:YES];
            [self annotationsOf:child into:property];
            type[OISAttr(child, @"Name")] = property;
        }
        else if (name === @"NavigationProperty")
        {
            var navigation = { @"$Kind": @"NavigationProperty" },
                navigationType = OISAttr(child, @"Type"),
                collection = navigationType != nil && [navigationType hasPrefix:@"Collection("];

            [self typeOf:child into:navigation nullableDefault:!collection];

            if (OISAttr(child, @"Partner") != nil)
                navigation[@"$Partner"] = OISAttr(child, @"Partner");

            if (OISAttr(child, @"ContainsTarget") === @"true")
                navigation[@"$ContainsTarget"] = true;

            var constraints = {},
                inner = OISChildren(child);

            for (var j = 0; j < inner.length; j++)
            {
                if (OISLocal(inner[j]) === @"ReferentialConstraint")
                    constraints[OISAttr(inner[j], @"Property")] = OISAttr(inner[j], @"ReferencedProperty");

                if (OISLocal(inner[j]) === @"OnDelete")
                    navigation[@"$OnDelete"] = OISAttr(inner[j], @"Action");
            }

            if (Object.keys(constraints).length)
                navigation[@"$ReferentialConstraint"] = constraints;

            [self annotationsOf:child into:navigation];
            type[OISAttr(child, @"Name")] = navigation;
        }
        else if (name === @"Annotation")
            [self annotation:child into:type prefix:@""];
    }

    return type;
}

+ (Object)operation:(OISXMLElement)e kind:(CPString)kind
{
    var operation = { @"$Kind": kind },
        flags = [@"IsBound", @"IsComposable"],
        parameters = [],
        children = OISChildren(e);

    for (var i = 0; i < flags.length; i++)
        if (OISAttr(e, flags[i]) === @"true")
            operation[@"$" + flags[i]] = true;

    if (OISAttr(e, @"EntitySetPath") != nil)
        operation[@"$EntitySetPath"] = OISAttr(e, @"EntitySetPath");

    for (var i = 0; i < children.length; i++)
    {
        var child = children[i],
            name = OISLocal(child);

        if (name === @"Parameter")
        {
            var parameter = { @"$Name": OISAttr(child, @"Name") };

            [self typeOf:child into:parameter nullableDefault:YES];
            [self annotationsOf:child into:parameter];
            parameters.push(parameter);
        }
        else if (name === @"ReturnType")
        {
            var returns = {};

            [self typeOf:child into:returns nullableDefault:YES];
            [self annotationsOf:child into:returns];
            operation[@"$ReturnType"] = returns;
        }
        else if (name === @"Annotation")
            [self annotation:child into:operation prefix:@""];
    }

    if (parameters.length)
        operation[@"$Parameter"] = parameters;

    return operation;
}

+ (Object)container:(OISXMLElement)e
{
    var container = { @"$Kind": @"EntityContainer" },
        children = OISChildren(e);

    if (OISAttr(e, @"Extends") != nil)
        container[@"$Extends"] = OISAttr(e, @"Extends");

    for (var i = 0; i < children.length; i++)
    {
        var child = children[i],
            name = OISLocal(child);

        if (name === @"Annotation")
        {
            [self annotation:child into:container prefix:@""];
            continue;
        }

        var member = {};

        if (name === @"EntitySet")
        {
            member[@"$Collection"] = true;
            member[@"$Type"] = OISAttr(child, @"EntityType");

            if (OISAttr(child, @"IncludeInServiceDocument") === @"false")
                member[@"$IncludeInServiceDocument"] = false;
        }
        else if (name === @"Singleton")
        {
            member[@"$Type"] = OISAttr(child, @"Type");

            if (OISAttr(child, @"Nullable") === @"true")
                member[@"$Nullable"] = true;
        }
        else if (name === @"ActionImport" || name === @"FunctionImport")
        {
            var what = name === @"ActionImport" ? @"Action" : @"Function";

            member[@"$" + what] = OISAttr(child, what);

            if (OISAttr(child, @"EntitySet") != nil)
                member[@"$EntitySet"] = OISAttr(child, @"EntitySet");

            if (OISAttr(child, @"IncludeInServiceDocument") === @"true")
                member[@"$IncludeInServiceDocument"] = true;
        }
        else
            continue;

        var bindings = {},
            inner = OISChildren(child);

        for (var j = 0; j < inner.length; j++)
        {
            if (OISLocal(inner[j]) === @"NavigationPropertyBinding")
                bindings[OISAttr(inner[j], @"Path")] = OISAttr(inner[j], @"Target");
            else if (OISLocal(inner[j]) === @"Annotation")
                [self annotation:inner[j] into:member prefix:@""];
        }

        if (Object.keys(bindings).length)
            member[@"$NavigationPropertyBinding"] = bindings;

        container[OISAttr(child, @"Name")] = member;
    }

    return container;
}

+ (CPString)JSONDataForXMLData:(CPString)xml error:(@ref)error
{
    var document = [[OISXMLDocument alloc] initWithData:xml options:0 error:error];

    if (!document)
        return nil;

    var root = [document rootElement],
        json = {},
        references = {},
        top = OISChildren(root);

    json[@"$Version"] = OISAttr(root, @"Version") != nil ? OISAttr(root, @"Version") : @"4.01";

    for (var i = 0; i < top.length; i++)
    {
        var child = top[i];

        if (OISLocal(child) === @"Reference")
        {
            var reference = {},
                inner = OISChildren(child);

            for (var j = 0; j < inner.length; j++)
            {
                var kind = OISLocal(inner[j]);

                if (kind === @"Annotation")
                {
                    [self annotation:inner[j] into:reference prefix:@""];
                    continue;
                }

                var list = kind === @"Include" ? @"$Include" : kind === @"IncludeAnnotations" ? @"$IncludeAnnotations" : nil;

                if (!list)
                    continue;

                var entry = {},
                    attributes = [inner[j] attributes];

                for (var k = 0; k < [attributes count]; k++)
                    entry[@"$" + OISLocal(attributes[k])] = [attributes[k] stringValue];

                if (!OISHas(reference, list))
                    reference[list] = [];

                reference[list].push(entry);
            }

            references[OISAttr(child, @"Uri") || @""] = reference;
        }

        if (OISLocal(child) !== @"DataServices")
            continue;

        var schemas = OISChildren(child);

        for (var s = 0; s < schemas.length; s++)
        {
            var schema = schemas[s],
                ns = OISAttr(schema, @"Namespace"),
                body = {},
                targeted = {},
                elements = OISChildren(schema);

            if (OISAttr(schema, @"Alias") != nil)
                body[@"$Alias"] = OISAttr(schema, @"Alias");

            for (var j = 0; j < elements.length; j++)
            {
                var element = elements[j],
                    kind = OISLocal(element),
                    name = OISAttr(element, @"Name");

                if (kind === @"EntityType" || kind === @"ComplexType")
                    body[name] = [self structured:element kind:kind];
                else if (kind === @"EnumType")
                {
                    var type = { @"$Kind": @"EnumType" },
                        next = 0,
                        members = OISChildren(element);

                    if (OISAttr(element, @"UnderlyingType") != nil && OISAttr(element, @"UnderlyingType") !== @"Edm.Int32")
                        type[@"$UnderlyingType"] = OISAttr(element, @"UnderlyingType");

                    if (OISAttr(element, @"IsFlags") === @"true")
                        type[@"$IsFlags"] = true;

                    for (var k = 0; k < members.length; k++)
                    {
                        var member = members[k];

                        if (OISLocal(member) === @"Annotation")
                        {
                            [self annotation:member into:type prefix:@""];
                            continue;
                        }

                        var value = OISAttr(member, @"Value"),
                            v = value != nil ? (parseInt(value, 10) || 0) : next;

                        next = v + 1;
                        type[OISAttr(member, @"Name")] = v;

                        var inner = OISChildren(member);

                        for (var m = 0; m < inner.length; m++)
                            if (OISLocal(inner[m]) === @"Annotation")
                                [self annotation:inner[m] into:type prefix:OISAttr(member, @"Name")];
                    }

                    body[name] = type;
                }
                else if (kind === @"TypeDefinition")
                {
                    var type = { @"$Kind": @"TypeDefinition" },
                        facets = [@"MaxLength", @"Precision", @"Scale", @"SRID"];

                    type[@"$UnderlyingType"] = OISAttr(element, @"UnderlyingType") != nil ? OISAttr(element, @"UnderlyingType") : @"Edm.String";

                    for (var k = 0; k < facets.length; k++)
                        if (OISAttr(element, facets[k]) != nil)
                            type[@"$" + facets[k]] = OISNumber(OISAttr(element, facets[k]));

                    [self annotationsOf:element into:type];
                    body[name] = type;
                }
                else if (kind === @"Term")
                {
                    var term = { @"$Kind": @"Term" };

                    [self typeOf:element into:term nullableDefault:YES];

                    if (OISAttr(element, @"AppliesTo") != nil)
                        term[@"$AppliesTo"] = OISWhitespaceSeparated(OISAttr(element, @"AppliesTo"));

                    if (OISAttr(element, @"BaseTerm") != nil)
                        term[@"$BaseTerm"] = OISAttr(element, @"BaseTerm");

                    [self annotationsOf:element into:term];
                    body[name] = term;
                }
                else if (kind === @"Action" || kind === @"Function")
                {
                    if (!OISHas(body, name) || !Array.isArray(body[name]))
                        body[name] = [];

                    body[name].push([self operation:element kind:kind]);
                }
                else if (kind === @"EntityContainer")
                {
                    body[name] = [self container:element];
                    json[@"$EntityContainer"] = ns + @"." + name;
                }
                else if (kind === @"Annotations")
                {
                    var target = OISAttr(element, @"Target"),
                        annotations = OISHas(targeted, target) ? targeted[target] : {},
                        qualifier = OISAttr(element, @"Qualifier"),
                        each = OISChildren(element);

                    for (var k = 0; k < each.length; k++)
                    {
                        if (qualifier != nil && OISAttr(each[k], @"Qualifier") == nil)
                            [each[k] addAttribute:[OISXMLNode attributeWithName:@"Qualifier" stringValue:qualifier]];

                        [self annotation:each[k] into:annotations prefix:@""];
                    }

                    targeted[target] = annotations;
                }
                else if (kind === @"Annotation")
                    [self annotation:element into:body prefix:@""];
            }

            if (Object.keys(targeted).length)
                body[@"$Annotations"] = targeted;

            json[ns] = body;
        }
    }

    if (Object.keys(references).length)
        json[@"$Reference"] = references;

    return OISCSDLText(json);
}

// MARK: - JSON to XML

+ (OISXMLElement)expressionElement:(id)value
{
    if (value == nil)
        return OISEl(@"Null");

    if (OISIsBool(value))
    {
        var e = OISEl(@"Bool");

        [e setStringValue:value ? @"true" : @"false"];

        return e;
    }

    if (typeof value === "number")
    {
        var whole = value == Math.floor(value),
            e = OISEl(whole ? @"Int" : @"Decimal");

        [e setStringValue:String(value)];

        return e;
    }

    if (typeof value === "string")
    {
        var e = OISEl(@"String");

        [e setStringValue:value];

        return e;
    }

    if (Array.isArray(value))
    {
        var e = OISEl(@"Collection");

        for (var i = 0; i < value.length; i++)
            [e addChild:[self expressionElement:value[i]]];

        return e;
    }

    var dictionary = value,
        kinds = OISPaths().concat([@"LabeledElementReference"]),
        keys = OISSortedKeys(dictionary);

    for (var i = 0; i < kinds.length; i++)
    {
        var key = @"$" + kinds[i];

        if (OISGet(dictionary, key) != nil)
        {
            var e = OISEl(kinds[i]);

            [e setStringValue:String(dictionary[key])];

            return e;
        }
    }

    // A dynamic expression: the $ member whose value is its operands.
    var expression = nil;

    for (var i = 0; i < keys.length; i++)
    {
        var key = keys[i];

        if (![key hasPrefix:@"$"])
            continue;

        if ([@"$Type", @"$Function", @"$Name", @"$MaxLength", @"$Precision", @"$Scale", @"$SRID"].indexOf(key) != -1)
            continue;

        expression = key;
        break;
    }

    if (expression)
    {
        var e = OISEl(expression.substring(1));

        for (var i = 0; i < keys.length; i++)
            if ([keys[i] hasPrefix:@"$"] && keys[i] !== expression)
                OISSet(e, keys[i].substring(1), dictionary[keys[i]]);

        var operands = dictionary[expression];

        if (!Array.isArray(operands))
            operands = [operands];

        for (var i = 0; i < operands.length; i++)
            [e addChild:[self expressionElement:operands[i]]];

        [self addAnnotations:dictionary to:e prefix:@""];

        return e;
    }

    var record = OISEl(@"Record"),
        type = OISGet(dictionary, @"@type") != nil ? OISGet(dictionary, @"@type") : OISGet(dictionary, @"@odata.type");

    if (type != nil)
        OISSet(record, @"Type", [type hasPrefix:@"#"] ? type.substring(1) : type);

    for (var i = 0; i < keys.length; i++)
    {
        var key = keys[i];

        if (key.indexOf(@"@") != -1)
            continue;

        var propertyValue = OISEl(@"PropertyValue");

        OISSet(propertyValue, @"Property", key);
        [propertyValue addChild:[self expressionElement:dictionary[key]]];
        [self addAnnotations:dictionary to:propertyValue prefix:key];
        [record addChild:propertyValue];
    }

    [self addAnnotations:dictionary to:record prefix:@""];

    return record;
}

// The members prefix@Term(#Qualifier) of a JSON object, as Annotation
// elements, with their own (prefix@Term@Inner) inside.
+ (void)addAnnotations:(Object)object to:(OISXMLElement)element prefix:(CPString)prefix
{
    var start = prefix + @"@",
        keys = OISSortedKeys(object);

    for (var i = 0; i < keys.length; i++)
    {
        var key = keys[i];

        if (![key hasPrefix:start] || key === @"@type" || key === @"@odata.type")
            continue;

        var rest = key.substring(start.length);

        if (rest.indexOf(@"@") != -1)
            continue;  // an annotation's annotation, inside it

        var hash = rest.indexOf(@"#"),
            annotation = OISEl(@"Annotation");

        OISSet(annotation, @"Term", hash == -1 ? rest : rest.substring(0, hash));

        if (hash != -1)
            OISSet(annotation, @"Qualifier", rest.substring(hash + 1));

        var value = object[key];

        if (value !== true)
            [annotation addChild:[self expressionElement:value]];

        [self addAnnotations:object to:annotation prefix:key];
        [element addChild:annotation];
    }
}

+ (void)setType:(Object)json on:(OISXMLElement)e nullableDefault:(BOOL)xmlDefault
{
    var type = OISGet(json, @"$Type") != nil ? json[@"$Type"] : @"Edm.String",
        facets = [@"MaxLength", @"Precision", @"Scale", @"SRID", @"DefaultValue"];

    if (OISGet(json, @"$Collection"))
        type = @"Collection(" + type + @")";

    OISSet(e, @"Type", type);

    var nullable = !!OISGet(json, @"$Nullable");

    if (nullable != !!xmlDefault)
        OISSet(e, @"Nullable", nullable ? @"true" : @"false");

    for (var i = 0; i < facets.length; i++)
        OISSet(e, facets[i], OISGet(json, @"$" + facets[i]));

    if (OISGet(json, @"$Unicode") != nil && !json[@"$Unicode"])
        OISSet(e, @"Unicode", @"false");
}

+ (OISXMLElement)structuredElement:(Object)json name:(CPString)name
{
    var e = OISEl(json[@"$Kind"]),
        flags = [@"Abstract", @"OpenType", @"HasStream"],
        members = OISSortedKeys(json);

    OISSet(e, @"Name", name);
    OISSet(e, @"BaseType", OISGet(json, @"$BaseType"));

    for (var i = 0; i < flags.length; i++)
        if (OISGet(json, @"$" + flags[i]))
            OISSet(e, flags[i], @"true");

    if (Array.isArray(OISGet(json, @"$Key")))
    {
        var key = OISEl(@"Key"),
            parts = json[@"$Key"];

        for (var i = 0; i < parts.length; i++)
        {
            var part = parts[i],
                ref = OISEl(@"PropertyRef");

            if (OISIsObject(part))
            {
                var alias = Object.keys(part)[0];

                OISSet(ref, @"Name", part[alias]);
                OISSet(ref, @"Alias", alias);
            }
            else
                OISSet(ref, @"Name", part);

            [key addChild:ref];
        }

        [e addChild:key];
    }

    for (var i = 0; i < members.length; i++)
    {
        var member = members[i];

        if ([member hasPrefix:@"$"] || member.indexOf(@"@") != -1)
            continue;

        var property = json[member];

        if (!OISIsObject(property))
            continue;

        var navigation = OISGet(property, @"$Kind") === @"NavigationProperty",
            p = OISEl(navigation ? @"NavigationProperty" : @"Property");

        OISSet(p, @"Name", member);
        [self setType:property on:p nullableDefault:navigation ? !OISGet(property, @"$Collection") : YES];

        if (navigation)
        {
            OISSet(p, @"Partner", OISGet(property, @"$Partner"));

            if (OISGet(property, @"$ContainsTarget"))
                OISSet(p, @"ContainsTarget", @"true");

            var constraints = OISGet(property, @"$ReferentialConstraint"),
                from = OISSortedKeys(constraints);

            for (var j = 0; j < from.length; j++)
            {
                if (from[j].indexOf(@"@") != -1)
                    continue;

                var constraint = OISEl(@"ReferentialConstraint");

                OISSet(constraint, @"Property", from[j]);
                OISSet(constraint, @"ReferencedProperty", constraints[from[j]]);
                [p addChild:constraint];
            }

            if (OISGet(property, @"$OnDelete") != nil)
            {
                var onDelete = OISEl(@"OnDelete");

                OISSet(onDelete, @"Action", property[@"$OnDelete"]);
                [p addChild:onDelete];
            }
        }

        [self addAnnotations:property to:p prefix:@""];
        [e addChild:p];
    }

    [self addAnnotations:json to:e prefix:@""];

    return e;
}

+ (OISXMLElement)operationElement:(Object)json name:(CPString)name
{
    var e = OISEl(json[@"$Kind"]),
        flags = [@"IsBound", @"IsComposable"],
        parameters = OISGet(json, @"$Parameter") || [];

    OISSet(e, @"Name", name);

    for (var i = 0; i < flags.length; i++)
        if (OISGet(json, @"$" + flags[i]))
            OISSet(e, flags[i], @"true");

    OISSet(e, @"EntitySetPath", OISGet(json, @"$EntitySetPath"));

    for (var i = 0; i < parameters.length; i++)
    {
        var parameter = parameters[i],
            p = OISEl(@"Parameter");

        OISSet(p, @"Name", OISGet(parameter, @"$Name"));
        [self setType:parameter on:p nullableDefault:YES];
        [self addAnnotations:parameter to:p prefix:@""];
        [e addChild:p];
    }

    if (OISIsObject(OISGet(json, @"$ReturnType")))
    {
        var returns = OISEl(@"ReturnType");

        [self setType:json[@"$ReturnType"] on:returns nullableDefault:YES];
        [self addAnnotations:json[@"$ReturnType"] to:returns prefix:@""];
        [e addChild:returns];
    }

    [self addAnnotations:json to:e prefix:@""];

    return e;
}

+ (OISXMLElement)containerElement:(Object)json name:(CPString)name
{
    var e = OISEl(@"EntityContainer"),
        members = OISSortedKeys(json);

    OISSet(e, @"Name", name);
    OISSet(e, @"Extends", OISGet(json, @"$Extends"));

    for (var i = 0; i < members.length; i++)
    {
        var member = members[i];

        if ([member hasPrefix:@"$"] || member.indexOf(@"@") != -1)
            continue;

        var m = json[member],
            child;

        if (OISGet(m, @"$Action") != nil || OISGet(m, @"$Function") != nil)
        {
            var what = OISGet(m, @"$Action") != nil ? @"Action" : @"Function";

            child = OISEl(what + @"Import");
            OISSet(child, @"Name", member);
            OISSet(child, what, m[@"$" + what]);
            OISSet(child, @"EntitySet", OISGet(m, @"$EntitySet"));

            if (OISGet(m, @"$IncludeInServiceDocument"))
                OISSet(child, @"IncludeInServiceDocument", @"true");
        }
        else if (OISGet(m, @"$Collection"))
        {
            child = OISEl(@"EntitySet");
            OISSet(child, @"Name", member);
            OISSet(child, @"EntityType", OISGet(m, @"$Type"));

            if (OISGet(m, @"$IncludeInServiceDocument") != nil && !m[@"$IncludeInServiceDocument"])
                OISSet(child, @"IncludeInServiceDocument", @"false");
        }
        else
        {
            child = OISEl(@"Singleton");
            OISSet(child, @"Name", member);
            OISSet(child, @"Type", OISGet(m, @"$Type"));

            if (OISGet(m, @"$Nullable"))
                OISSet(child, @"Nullable", @"true");
        }

        var bindings = OISGet(m, @"$NavigationPropertyBinding"),
            paths = OISSortedKeys(bindings);

        for (var j = 0; j < paths.length; j++)
        {
            var binding = OISEl(@"NavigationPropertyBinding");

            OISSet(binding, @"Path", paths[j]);
            OISSet(binding, @"Target", bindings[paths[j]]);
            [child addChild:binding];
        }

        [self addAnnotations:m to:child prefix:@""];
        [e addChild:child];
    }

    [self addAnnotations:json to:e prefix:@""];

    return e;
}

+ (CPString)XMLDataForJSONData:(CPString)data error:(@ref)error
{
    var json = nil;

    try
    {
        json = JSON.parse(data);
    }
    catch (exception)
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorDecoding, @"Not JSON: " + exception.message);

        return nil;
    }

    if (!OISIsObject(json) || OISGet(json, @"$Version") == nil)
    {
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorDecoding, @"Not CSDL JSON: no $Version");

        return nil;
    }

    var edmx = [[OISXMLElement alloc] initWithName:@"edmx:Edmx" URI:OISEdmxNS];

    [edmx addNamespace:[OISXMLNode namespaceWithName:@"edmx" stringValue:OISEdmxNS]];
    OISSet(edmx, @"Version", json[@"$Version"]);

    var references = OISGet(json, @"$Reference"),
        uris = OISSortedKeys(references),
        lists = [@"$Include", @"$IncludeAnnotations"];

    for (var i = 0; i < uris.length; i++)
    {
        var uri = uris[i],
            reference = [[OISXMLElement alloc] initWithName:@"edmx:Reference" URI:OISEdmxNS];

        OISSet(reference, @"Uri", uri);

        for (var l = 0; l < lists.length; l++)
        {
            var entries = OISGet(references[uri], lists[l]) || [];

            for (var j = 0; j < entries.length; j++)
            {
                var include = [[OISXMLElement alloc] initWithName:@"edmx:" + lists[l].substring(1) URI:OISEdmxNS],
                    keys = OISSortedKeys(entries[j]);

                for (var k = 0; k < keys.length; k++)
                    OISSet(include, keys[k].substring(1), entries[j][keys[k]]);

                [reference addChild:include];
            }
        }

        [edmx addChild:reference];
    }

    var services = [[OISXMLElement alloc] initWithName:@"edmx:DataServices" URI:OISEdmxNS],
        namespaces = OISSortedKeys(json);

    for (var n = 0; n < namespaces.length; n++)
    {
        var ns = namespaces[n];

        if ([ns hasPrefix:@"$"] || !OISIsObject(json[ns]))
            continue;

        var body = json[ns],
            schema = OISEl(@"Schema"),
            names = OISSortedKeys(body);

        [schema addNamespace:[OISXMLNode namespaceWithName:@"" stringValue:OISEdmNS]];
        OISSet(schema, @"Namespace", ns);
        OISSet(schema, @"Alias", OISGet(body, @"$Alias"));

        for (var i = 0; i < names.length; i++)
        {
            var name = names[i];

            if ([name hasPrefix:@"$"] || [name hasPrefix:@"@"])
                continue;

            var element = body[name];

            if (Array.isArray(element))
            {
                for (var j = 0; j < element.length; j++)
                    [schema addChild:[self operationElement:element[j] name:name]];

                continue;
            }

            var kind = OISGet(element, @"$Kind");

            if (kind === @"EntityType" || kind === @"ComplexType")
                [schema addChild:[self structuredElement:element name:name]];
            else if (kind === @"EnumType")
            {
                var e = OISEl(@"EnumType");

                OISSet(e, @"Name", name);
                OISSet(e, @"UnderlyingType", OISGet(element, @"$UnderlyingType"));

                if (OISGet(element, @"$IsFlags"))
                    OISSet(e, @"IsFlags", @"true");

                var members = Object.keys(element).filter(function(key)
                {
                    return ![key hasPrefix:@"$"] && key.indexOf(@"@") == -1;
                });

                // PORT: a sort that keeps the order of equals, as -sortedArrayUsingComparator: does.
                members = members.map(function(key, index)
                {
                    return [key, index];
                }).sort(function(a, b)
                {
                    return (element[a[0]] - element[b[0]]) || (a[1] - b[1]);
                }).map(function(pair)
                {
                    return pair[0];
                });

                for (var j = 0; j < members.length; j++)
                {
                    var m = OISEl(@"Member");

                    OISSet(m, @"Name", members[j]);
                    OISSet(m, @"Value", element[members[j]]);
                    [self addAnnotations:element to:m prefix:members[j]];
                    [e addChild:m];
                }

                [self addAnnotations:element to:e prefix:@""];
                [schema addChild:e];
            }
            else if (kind === @"TypeDefinition")
            {
                var e = OISEl(@"TypeDefinition"),
                    facets = [@"MaxLength", @"Precision", @"Scale", @"SRID"];

                OISSet(e, @"Name", name);
                OISSet(e, @"UnderlyingType", OISGet(element, @"$UnderlyingType"));

                for (var j = 0; j < facets.length; j++)
                    OISSet(e, facets[j], OISGet(element, @"$" + facets[j]));

                [self addAnnotations:element to:e prefix:@""];
                [schema addChild:e];
            }
            else if (kind === @"Term")
            {
                var e = OISEl(@"Term");

                OISSet(e, @"Name", name);
                [self setType:element on:e nullableDefault:YES];

                if (Array.isArray(OISGet(element, @"$AppliesTo")))
                    OISSet(e, @"AppliesTo", element[@"$AppliesTo"].join(@" "));

                OISSet(e, @"BaseTerm", OISGet(element, @"$BaseTerm"));
                [self addAnnotations:element to:e prefix:@""];
                [schema addChild:e];
            }
            else if (kind === @"EntityContainer")
                [schema addChild:[self containerElement:element name:name]];
        }

        var targeted = OISGet(body, @"$Annotations"),
            targets = OISSortedKeys(targeted);

        for (var i = 0; i < targets.length; i++)
        {
            var annotations = OISEl(@"Annotations");

            OISSet(annotations, @"Target", targets[i]);
            [self addAnnotations:targeted[targets[i]] to:annotations prefix:@""];
            [schema addChild:annotations];
        }

        [self addAnnotations:body to:schema prefix:@""];
        [services addChild:schema];
    }

    [edmx addChild:services];

    var document = [[OISXMLDocument alloc] initWithRootElement:edmx];

    [document setVersion:@"1.0"];
    [document setCharacterEncoding:@"utf-8"];

    return [document XMLDataWithOptions:ODataXMLNodeCompactEmptyElement];
}

@end
