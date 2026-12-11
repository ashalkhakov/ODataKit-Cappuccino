/*
 * ODataSchema.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataKit/ODataSchema.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// ODataIncrementalStore — the service's $metadata (CSDL XML).
//
// What the store needs of a service's schema (OData CSDL XML 4.0): entity
// types with their keys, properties, navigation properties and base types;
// complex types with their properties and base types; enumeration types;
// entity sets. A property typed by a type definition takes its underlying
// type. Annotations are read into their targets. Type names are
// kept qualified by namespace; an alias ("Self.Person") resolves to its
// namespace, in a collection's element type too. Functions and actions
// are read with their parameters and return types, and their imports.
//
// $metadata is a CPString here, the XML as it travelled, and is read by
// OISXML.j's OISXMLParser, which stands where ODataKit has NSXMLParser.
// An annotation's value is what ODataKit's is: a CPDictionary, a CPArray,
// a string, a number, a boolean (YES and NO themselves, so `=== NO` tells
// one from a number), a CPDecimalNumber or CPNull - never a plain
// JavaScript object.

@import <Foundation/Foundation.j>

@import "ODataError.j"
@import "OISXML.j"

// LATER: ODataCSDL.j - CSDL JSON (4.01), which +schemaWithData:error: reads
// as the CSDL XML it says the same as.

// CAPPUCCINO: `a ?: b` is `a != nil ? a : b`, not `a || b`: an empty
// string, 0 and NO are values.
var OISOr = function(value, fallback)
{
    return value != nil ? value : fallback;
};

@implementation ODataSchemaProperty : CPObject
{
    CPString _name      @accessors(property=name);
    CPString _type      @accessors(property=type);            // qualified: Edm.String, NS.Color, Collection(Edm.String)
    BOOL     _nullable  @accessors(property=nullable);
    CPNumber _maxLength @accessors(property=maxLength);  // MaxLength; nil for none, or max
}

- (BOOL)isCollection
{
    return !!([[self type] hasPrefix:@"Collection("] && [[self type] hasSuffix:@")"]);
}

// The type, without Collection().
- (CPString)elementType
{
    return [self isCollection] ? [self type].substring(11, [self type].length - 1) : [self type];
}

@end

// A structured value without identity (CSDL section 9). Navigation
// properties of complex types are read past.
@implementation ODataSchemaComplexType : CPObject
{
    CPString     _name               @accessors(property=name);
    CPString     _qualifiedName      @accessors(property=qualifiedName);
    CPString     _baseType           @accessors(property=baseType);  // qualified
    BOOL         _isAbstract         @accessors(property=isAbstract);
    BOOL         _isOpen             @accessors(property=isOpen);
    CPDictionary _declaredProperties @accessors(property=declaredProperties);
}

@end

@implementation ODataSchemaNavigationProperty : CPObject
{
    CPString _name           @accessors(property=name);
    CPString _type           @accessors(property=type);  // the target entity type, qualified, without Collection()
    BOOL     _isCollection   @accessors(property=isCollection);
    BOOL     _containsTarget @accessors(property=containsTarget);
    CPString _partner        @accessors(property=partner);
}

@end

@implementation ODataSchemaEntityType : CPObject
{
    CPString     _name                         @accessors(property=name);
    CPString     _qualifiedName                @accessors(property=qualifiedName);
    CPString     _baseType                     @accessors(property=baseType);  // qualified
    BOOL         _isAbstract                   @accessors(property=isAbstract);
    BOOL         _hasStream                    @accessors(property=hasStream);  // HasStream="true": a media entity
    BOOL         _isOpen                       @accessors(property=isOpen);     // OpenType="true": its entities may have dynamic properties
    CPArray      _declaredKey                  @accessors(property=declaredKey);  // empty on a derived type
    CPDictionary _declaredProperties           @accessors(property=declaredProperties);
    CPDictionary _declaredNavigationProperties @accessors(property=declaredNavigationProperties);
}

@end

@implementation ODataSchemaEnumType : CPObject
{
    CPString     _name          @accessors(property=name);
    CPString     _qualifiedName @accessors(property=qualifiedName);
    BOOL         _isFlags       @accessors(property=isFlags);
    CPArray      _memberNames   @accessors(property=memberNames);  // in declaration order
    CPDictionary _values        @accessors(property=values);
}

@end

@implementation ODataSchemaParameter : CPObject
{
    CPString _name     @accessors(property=name);
    CPString _type     @accessors(property=type);  // qualified; a collection's is Collection(...)
    BOOL     _nullable @accessors(property=nullable);
}

@end

// A function or an action (CSDL sections 12.1-12.2). A bound one's first
// parameter is its binding parameter: the entity, or the collection of
// entities, it is a method of.
@implementation ODataSchemaOperation : CPObject
{
    CPString _name          @accessors(property=name);
    CPString _qualifiedName @accessors(property=qualifiedName);
    BOOL     _isAction      @accessors(property=isAction);
    BOOL     _isBound       @accessors(property=isBound);
    BOOL     _isComposable  @accessors(property=isComposable);
    CPArray  _parameters    @accessors(property=parameters);  // the binding parameter first
    CPString _returnType    @accessors(property=returnType);  // nil: returns nothing
}

- (ODataSchemaParameter)bindingParameter
{
    return [self isBound] ? [[self parameters] firstObject] : nil;
}

// The parameters a caller gives: all but the binding one.
- (CPArray)callerParameters
{
    if (![self isBound] || ![[self parameters] count])
        return [self parameters];

    return [[self parameters] subarrayWithRange:CPMakeRange(1, [[self parameters] count] - 1)];
}

@end

// An unbound operation, as the entity container names it.
@implementation ODataSchemaOperationImport : CPObject
{
    CPString _name      @accessors(property=name);
    CPString _operation @accessors(property=operation);  // qualified
    BOOL     _isAction  @accessors(property=isAction);
    CPString _entitySet @accessors(property=entitySet);  // where returned entities live
}

@end

// A way to sign in the service declares (the Authorization vocabulary),
// in the order its SecuritySchemes list them.
@implementation ODataSchemaAuthorization : CPObject
{
    CPString _name             @accessors(property=name);
    // OpenIDConnect, Http, ApiKey, OAuth2ClientCredentials, OAuth2Implicit,
    // OAuth2Password, OAuth2AuthCode.
    CPString _kind             @accessors(property=kind);
    CPString _text             @accessors(property=text);              // its Description
    CPURL    _issuerURL        @accessors(property=issuerURL);         // OpenIDConnect
    CPString _scheme           @accessors(property=scheme);            // Http: bearer, basic
    CPString _keyName          @accessors(property=keyName);           // ApiKey
    CPString _location         @accessors(property=location);          // ApiKey: Header, QueryOption, Cookie
    CPURL    _tokenURL         @accessors(property=tokenURL);          // OAuth2 flows
    CPURL    _authorizationURL @accessors(property=authorizationURL);  // OAuth2Implicit, AuthCode
    CPArray  _requiredScopes   @accessors(property=requiredScopes);    // SecuritySchemes'
}

// A bearer token signs requests in: OpenIDConnect, OAuth2 flows, Http bearer.
- (BOOL)usesBearerToken
{
    // CAPPUCCINO: a message to nil answers nil, not 0: ODataKit's
    // -caseInsensitiveCompare: of no scheme at all is NSOrderedSame.
    if ([[self kind] isEqualToString:@"Http"])
        return [self scheme] == nil || [[self scheme] caseInsensitiveCompare:@"bearer"] == CPOrderedSame;

    return !!([[self kind] isEqualToString:@"OpenIDConnect"] || [[self kind] hasPrefix:@"OAuth2"]);
}

- (CPString)description
{
    var text = [self kind] || @"";

    if ([self issuerURL])
        text += @" (issuer " + [[self issuerURL] absoluteString] + @")";

    if ([self scheme])
        text += @" (" + [self scheme] + @")";

    if ([self keyName])
        text += @" (" + [self keyName] + @" in the " + ([self location] || @"Header") + @")";

    if ([[self requiredScopes] count])
        text += @", scopes " + [[self requiredScopes] componentsJoinedByString:@" "];

    return text;
}

@end

// PORT: the functions ODataSchema.m has among OISSchemaReader's methods
// (OISConstantExpressions, OISConstant, OISInlineValue, OISLocalName) are
// declared here, ahead of the class.
var OISConstantExpressionNames = [@"String", @"Bool", @"Int", @"Decimal", @"Float", @"Date", @"DateTimeOffset", @"Duration",
                                  @"Guid", @"TimeOfDay", @"Binary", @"EnumMember", @"Path", @"PropertyPath",
                                  @"NavigationPropertyPath", @"AnnotationPath", @"ModelElementPath", @"UrlRef", @"Null"];

var OISConstantExpressions = function()
{
    return OISConstantExpressionNames;
};

// A constant as JSON CSDL writes it: a string, a number, a Boolean, an
// enumeration's member names (Core.Permission/Read Core.Permission/Write
// is "Read,Write"), a path as {"$Path": ...}.
var OISConstant = function(/* CPString */ kind, /* CPString */ text)
{
    if ([kind isEqualToString:@"Bool"])
        return text === @"true";

    // An Int beyond 2^53 is rounded: JavaScript has one number type.
    if ([kind isEqualToString:@"Int"])
        return parseInt(text, 10) || 0;

    if ([kind isEqualToString:@"Decimal"])
        return [CPDecimalNumber decimalNumberWithString:text];

    if ([kind isEqualToString:@"Float"])
        return parseFloat(text) || 0;

    if ([kind isEqualToString:@"Null"])
        return [CPNull null];

    if ([kind isEqualToString:@"EnumMember"])
    {
        var members = [CPMutableArray array],
            parts = text.split(/[ \t\n\r]/);

        for (var i = 0; i < parts.length; i++)
        {
            var part = parts[i];

            if (!part.length)
                continue;

            var slash = part.lastIndexOf(@"/");

            [members addObject:slash < 0 ? part : part.substring(slash + 1)];
        }

        return [members componentsJoinedByString:@","];
    }

    if ([[@"Path", @"PropertyPath", @"NavigationPropertyPath", @"AnnotationPath", @"ModelElementPath", @"UrlRef"] containsObject:kind])
    {
        var path = [CPMutableDictionary dictionary];

        [path setObject:text forKey:[@"$" stringByAppendingString:kind]];

        return path;
    }

    return text;
};

// An annotation's or a property value's value given as an attribute.
var OISInlineValue = function(/* CPDictionary */ attributes)
{
    var kinds = OISConstantExpressions();

    for (var i = 0; i < kinds.length; i++)
    {
        var text = [attributes objectForKey:kinds[i]];

        if (text != nil)
            return OISConstant(kinds[i], text);
    }

    return nil;
};

var OISLocalName = function(/* CPString */ name)
{
    var colon = name.lastIndexOf(@":");

    return colon < 0 ? name : name.substring(colon + 1);
};

// Reads CSDL XML into the schema's dictionaries. Element names are taken
// without their prefix (edmx:Edmx, Edmx), so a document is read the same
// with or without namespace prefixes.
@implementation OISSchemaReader : CPObject
{
    CPMutableDictionary _entityTypes      @accessors(property=entityTypes);
    CPMutableDictionary _complexTypes     @accessors(property=complexTypes);
    CPMutableDictionary _enumTypes        @accessors(property=enumTypes);
    CPMutableDictionary _typeDefinitions  @accessors(property=typeDefinitions);   // qualified name -> underlying type
    CPMutableDictionary _entitySets       @accessors(property=entitySets);
    CPMutableDictionary _operations       @accessors(property=operations);        // qualified name -> CPMutableArray
    CPMutableDictionary _operationImports @accessors(property=operationImports);  // name -> import
    CPMutableDictionary _aliases          @accessors(property=aliases);           // alias -> namespace
    // Each annotation as written: [target, term (Term#Qualifier, and
    // Outer@Inner for one of an annotation), value], qualified once every
    // alias is known.
    CPMutableArray      _annotations      @accessors(property=annotations);
    CPString            _containerName    @accessors(property=containerName);
    CPString            _version          @accessors(property=version);

    CPString              _namespace;
    ODataSchemaEntityType _entityType;
    ODataSchemaComplexType _complexType;
    CPMutableArray        _key;
    CPMutableDictionary   _properties;
    CPMutableDictionary   _navigation;
    ODataSchemaEnumType   _enumType;
    ODataSchemaOperation  _operation;
    CPMutableArray        _parameters;
    CPMutableArray        _memberNames;
    CPMutableDictionary   _memberValues;
    BOOL                  _inKey;
    BOOL                  _inContainer;
    CPString              _container;          // qualified
    CPString              _member;             // the property, set or enum member annotations inside it are of
    CPString              _annotationsTarget;  // <Annotations Target="...">
    // An annotation's expression, being read. PORT: a frame is a plain
    // JavaScript object ({ element, attributes, children, text, target,
    // nested }) where ODataKit has a mutable dictionary.
    CPMutableArray        _frames;
}

- (id)init
{
    self = [super init];

    if (!self)
        return nil;

    _entityTypes = [CPMutableDictionary dictionary];
    _complexTypes = [CPMutableDictionary dictionary];
    _enumTypes = [CPMutableDictionary dictionary];
    _typeDefinitions = [CPMutableDictionary dictionary];
    _entitySets = [CPMutableDictionary dictionary];
    _operations = [CPMutableDictionary dictionary];
    _operationImports = [CPMutableDictionary dictionary];
    _aliases = [CPMutableDictionary dictionary];
    _annotations = [CPMutableArray array];
    _frames = [CPMutableArray array];
    // CAPPUCCINO: ivars start nil, not NO.
    _inKey = NO;
    _inContainer = NO;

    return self;
}

#pragma mark Annotations

// What an inline annotation is of: the element it is in.
- (CPString)currentTarget
{
    if (_annotationsTarget != nil)
        return _annotationsTarget;

    var owner = OISOr([_entityType qualifiedName], OISOr([_complexType qualifiedName], OISOr([_enumType qualifiedName], _inContainer ? _container : nil)));

    if (owner == nil)
        return nil;

    return _member != nil ? owner + @"/" + _member : owner;
}

- (void)startAnnotationElement:(CPString)element attributes:(CPDictionary)attributes
{
    var frame = { element: element, attributes: attributes || @{}, children: [CPMutableArray array], text: @"" };

    [_frames addObject:frame];
}

// The value of a frame now closed.
- (id)valueOfFrame:(Object)frame
{
    var element = frame.element,
        attributes = frame.attributes,
        children = frame.children;

    if ([OISConstantExpressions() containsObject:element])
        return OISConstant(element, frame.text.replace(/^[ \t\n\r]+|[ \t\n\r]+$/g, ""));

    if ([element isEqualToString:@"Collection"])
        return [children copy];

    if ([element isEqualToString:@"Record"])
    {
        var record = [CPMutableDictionary dictionary];

        if ([attributes objectForKey:@"Type"] != nil)
            [record setObject:[attributes objectForKey:@"Type"] forKey:@"@type"];

        // A property's value comes as [name, value]. CAPPUCCINO: a
        // CPDictionary breaks on the key "__proto__"; such a property is
        // left out.
        for (var i = 0; i < children.length; i++)
        {
            var child = children[i];

            if (child != nil && child.isa && [child isKindOfClass:[CPArray class]] && [child count] == 2 && child[0] !== @"__proto__")
                [record setObject:child[1] forKey:child[0]];
        }

        return record;
    }

    if ([element isEqualToString:@"PropertyValue"])
    {
        var value = OISOr(OISInlineValue(attributes), OISOr([children firstObject], YES));

        return [OISOr([attributes objectForKey:@"Property"], @""), value];
    }

    // A dynamic expression: If, Eq, Not, Apply, Cast, IsOf, ... with its
    // operands, and its attributes (Apply's Function, Cast's Type).
    var dynamic = [CPMutableDictionary dictionary],
        names = [attributes allKeys];

    [dynamic setObject:[children copy] forKey:[@"$" stringByAppendingString:element]];

    for (var i = 0; i < names.length; i++)
        [dynamic setObject:[attributes objectForKey:names[i]] forKey:[@"$" stringByAppendingString:names[i]]];

    return dynamic;
}

- (void)endAnnotationElement
{
    var frame = [_frames lastObject];

    [_frames removeLastObject];

    if ([frame.element isEqualToString:@"Annotation"])
    {
        var attributes = frame.attributes,
            term = [attributes objectForKey:@"Term"],
            children = frame.children,
            value = OISOr(OISInlineValue(attributes), OISOr([children firstObject], YES)),  // a tag is true
            keyed = term;

        if ([[attributes objectForKey:@"Qualifier"] length])
            keyed = term + @"#" + [attributes objectForKey:@"Qualifier"];

        if ([_frames count])
        {
            // An annotation of the annotation: Outer@Inner, as JSON CSDL keys
            // it. One of a record inside it is read past.
            var parent = [_frames lastObject];

            if (term != nil && [parent.element isEqualToString:@"Annotation"] && parent.target != nil)
            {
                if (!parent.nested)
                    parent.nested = [CPMutableArray array];

                [parent.nested addObject:[keyed, value]];
            }

            return;
        }

        var target = frame.target;

        if (target == nil || term == nil)
            return;

        [[self annotations] addObject:[target, keyed, value]];

        var nested = frame.nested || [];

        for (var i = 0; i < nested.length; i++)
            [[self annotations] addObject:[target, keyed + @"@" + nested[i][0], nested[i][1]]];

        return;
    }

    var value = [self valueOfFrame:frame],
        parent = [_frames lastObject];

    if (parent && value != nil)
        [parent.children addObject:value];
}

- (void)parser:(OISXMLParser)parser foundCharacters:(CPString)string
{
    var frame = [_frames lastObject];

    if (frame)
        frame.text += string;
}

- (CPString)qualify:(CPString)name
{
    return [name length] ? OISOr(_namespace, @"") + @"." + name : name;
}

- (void)parser:(OISXMLParser)parser
    didStartElement:(CPString)elementName
       namespaceURI:(CPString)namespaceURI
      qualifiedName:(CPString)qName
         attributes:(CPDictionary)attributes
{
    var element = OISLocalName(elementName);

    if ([_frames count])
    {
        [self startAnnotationElement:element attributes:attributes];

        return;
    }

    if ([element isEqualToString:@"Annotation"])
    {
        [self startAnnotationElement:element attributes:attributes];

        var target = [self currentTarget],
            frame = [_frames lastObject];

        if (target != nil)
            frame.target = target;

        return;
    }

    if ([element isEqualToString:@"Edmx"])
    {
        [self setVersion:[attributes objectForKey:@"Version"]];
    }
    else if ([element isEqualToString:@"Include"])
    {
        // <edmx:Reference><edmx:Include Namespace="Org.OData.Core.V1" Alias="Core"/>
        if ([attributes objectForKey:@"Alias"] != nil && [attributes objectForKey:@"Namespace"] != nil)
            [_aliases setObject:[attributes objectForKey:@"Namespace"] forKey:[attributes objectForKey:@"Alias"]];
    }
    else if ([element isEqualToString:@"Annotations"])
    {
        _annotationsTarget = [attributes objectForKey:@"Target"];
    }
    else if ([element isEqualToString:@"Schema"])
    {
        _namespace = [attributes objectForKey:@"Namespace"];

        if ([attributes objectForKey:@"Alias"] != nil && _namespace != nil)
            [_aliases setObject:_namespace forKey:[attributes objectForKey:@"Alias"]];
    }
    else if ([element isEqualToString:@"EntityType"])
    {
        _entityType = [[ODataSchemaEntityType alloc] init];
        [_entityType setName:OISOr([attributes objectForKey:@"Name"], @"")];
        [_entityType setQualifiedName:[self qualify:[_entityType name]]];
        [_entityType setBaseType:[attributes objectForKey:@"BaseType"]];
        [_entityType setIsAbstract:[attributes objectForKey:@"Abstract"] === @"true"];
        [_entityType setHasStream:[attributes objectForKey:@"HasStream"] === @"true"];
        [_entityType setIsOpen:[attributes objectForKey:@"OpenType"] === @"true"];
        _key = [CPMutableArray array];
        _properties = [CPMutableDictionary dictionary];
        _navigation = [CPMutableDictionary dictionary];
    }
    else if ([element isEqualToString:@"ComplexType"])
    {
        _complexType = [[ODataSchemaComplexType alloc] init];
        [_complexType setName:OISOr([attributes objectForKey:@"Name"], @"")];
        [_complexType setQualifiedName:[self qualify:[_complexType name]]];
        [_complexType setBaseType:[attributes objectForKey:@"BaseType"]];
        [_complexType setIsAbstract:[attributes objectForKey:@"Abstract"] === @"true"];
        [_complexType setIsOpen:[attributes objectForKey:@"OpenType"] === @"true"];
        _properties = [CPMutableDictionary dictionary];
    }
    else if ([element isEqualToString:@"TypeDefinition"])
    {
        if ([attributes objectForKey:@"Name"] != nil && [attributes objectForKey:@"UnderlyingType"] != nil)
            [_typeDefinitions setObject:[attributes objectForKey:@"UnderlyingType"] forKey:[self qualify:[attributes objectForKey:@"Name"]]];
    }
    else if (_entityType && [element isEqualToString:@"Key"])
    {
        _inKey = YES;
    }
    else if (_entityType && _inKey && [element isEqualToString:@"PropertyRef"])
    {
        // A key in a complex property (Name="Address/Zip" Alias="Zip") is not
        // an attribute of its own; such a key is kept by its path.
        if ([attributes objectForKey:@"Name"] != nil)
            [_key addObject:[attributes objectForKey:@"Name"]];
    }
    else if ((_entityType || _complexType) && [element isEqualToString:@"Property"])
    {
        var property = [[ODataSchemaProperty alloc] init];

        [property setName:OISOr([attributes objectForKey:@"Name"], @"")];
        [property setType:OISOr([attributes objectForKey:@"Type"], @"Edm.String")];
        [property setNullable:[attributes objectForKey:@"Nullable"] !== @"false"];

        var maxLength = [attributes objectForKey:@"MaxLength"];

        if ([maxLength length] && ![maxLength isEqualToString:@"max"])
            [property setMaxLength:parseInt(maxLength, 10) || 0];

        [_properties setObject:property forKey:[property name]];
        _member = [property name];
    }
    else if (_entityType && [element isEqualToString:@"NavigationProperty"])
    {
        var navigation = [[ODataSchemaNavigationProperty alloc] init];

        [navigation setName:OISOr([attributes objectForKey:@"Name"], @"")];

        var type = OISOr([attributes objectForKey:@"Type"], @"");

        // CAPPUCCINO: ivars start nil, not NO.
        [navigation setIsCollection:NO];

        if ([type hasPrefix:@"Collection("] && [type hasSuffix:@")"])
        {
            [navigation setIsCollection:YES];
            type = type.substring(11, type.length - 1);
        }

        [navigation setType:type];
        [navigation setContainsTarget:[attributes objectForKey:@"ContainsTarget"] === @"true"];
        [navigation setPartner:[attributes objectForKey:@"Partner"]];
        [_navigation setObject:navigation forKey:[navigation name]];
        _member = [navigation name];
    }
    else if ([element isEqualToString:@"EnumType"])
    {
        _enumType = [[ODataSchemaEnumType alloc] init];
        [_enumType setName:OISOr([attributes objectForKey:@"Name"], @"")];
        [_enumType setQualifiedName:[self qualify:[_enumType name]]];
        [_enumType setIsFlags:[attributes objectForKey:@"IsFlags"] === @"true"];
        _memberNames = [CPMutableArray array];
        _memberValues = [CPMutableDictionary dictionary];
    }
    else if (_enumType && [element isEqualToString:@"Member"])
    {
        var name = [attributes objectForKey:@"Name"];

        if (name != nil)
        {
            // Without Value, members count up from 0 (CSDL section 10.2.2).
            // A value beyond 2^53 is rounded: JavaScript has one number type.
            var value = [attributes objectForKey:@"Value"] != nil ? (parseInt([attributes objectForKey:@"Value"], 10) || 0) : [_memberNames count];

            [_memberNames addObject:name];
            [_memberValues setObject:value forKey:name];
            _member = name;
        }
    }
    else if ([element isEqualToString:@"Function"] || [element isEqualToString:@"Action"])
    {
        _operation = [[ODataSchemaOperation alloc] init];
        [_operation setName:OISOr([attributes objectForKey:@"Name"], @"")];
        [_operation setQualifiedName:[self qualify:[_operation name]]];
        [_operation setIsAction:[element isEqualToString:@"Action"]];
        [_operation setIsBound:[attributes objectForKey:@"IsBound"] === @"true"];
        [_operation setIsComposable:[attributes objectForKey:@"IsComposable"] === @"true"];
        _parameters = [CPMutableArray array];
    }
    else if (_operation && [element isEqualToString:@"Parameter"])
    {
        var parameter = [[ODataSchemaParameter alloc] init];

        [parameter setName:OISOr([attributes objectForKey:@"Name"], @"")];
        [parameter setType:OISOr([attributes objectForKey:@"Type"], @"Edm.String")];
        [parameter setNullable:[attributes objectForKey:@"Nullable"] !== @"false"];
        [_parameters addObject:parameter];
    }
    else if (_operation && [element isEqualToString:@"ReturnType"])
    {
        [_operation setReturnType:[attributes objectForKey:@"Type"]];
    }
    else if (_inContainer && ([element isEqualToString:@"FunctionImport"] || [element isEqualToString:@"ActionImport"]))
    {
        // PORT: `import` is a word of JavaScript's.
        var operationImport = [[ODataSchemaOperationImport alloc] init];

        [operationImport setName:OISOr([attributes objectForKey:@"Name"], @"")];
        [operationImport setIsAction:[element isEqualToString:@"ActionImport"]];

        var imported = [operationImport isAction] ? [attributes objectForKey:@"Action"] : [attributes objectForKey:@"Function"];

        [operationImport setOperation:OISOr(imported, @"")];
        [operationImport setEntitySet:[attributes objectForKey:@"EntitySet"]];

        if ([[operationImport name] length])
            [_operationImports setObject:operationImport forKey:[operationImport name]];
    }
    else if ([element isEqualToString:@"EntityContainer"])
    {
        _inContainer = YES;
        _container = [self qualify:OISOr([attributes objectForKey:@"Name"], @"")];
        [self setContainerName:_container];
    }
    else if (_inContainer && [element isEqualToString:@"EntitySet"])
    {
        if ([attributes objectForKey:@"Name"] != nil && [attributes objectForKey:@"EntityType"] != nil)
            [_entitySets setObject:[attributes objectForKey:@"EntityType"] forKey:[attributes objectForKey:@"Name"]];

        _member = [attributes objectForKey:@"Name"];
    }
    else if (_inContainer && [element isEqualToString:@"Singleton"])
    {
        _member = [attributes objectForKey:@"Name"];
    }
}

- (void)parser:(OISXMLParser)parser
    didEndElement:(CPString)elementName
     namespaceURI:(CPString)namespaceURI
    qualifiedName:(CPString)qName
{
    var element = OISLocalName(elementName);

    if ([_frames count])
    {
        [self endAnnotationElement];

        return;
    }

    if ([[@"Property", @"NavigationProperty", @"EntitySet", @"Singleton", @"Member"] containsObject:element])
    {
        _member = nil;
    }
    else if ([element isEqualToString:@"Annotations"])
    {
        _annotationsTarget = nil;
    }

    if ([element isEqualToString:@"ComplexType"] && _complexType)
    {
        [_complexType setDeclaredProperties:_properties];
        [_complexTypes setObject:_complexType forKey:[_complexType qualifiedName]];
        _complexType = nil;
    }
    else if ([element isEqualToString:@"EntityType"] && _entityType)
    {
        [_entityType setDeclaredKey:_key];
        [_entityType setDeclaredProperties:_properties];
        [_entityType setDeclaredNavigationProperties:_navigation];
        [_entityTypes setObject:_entityType forKey:[_entityType qualifiedName]];
        _entityType = nil;
    }
    else if (([element isEqualToString:@"Function"] || [element isEqualToString:@"Action"]) && _operation)
    {
        [_operation setParameters:_parameters];

        var overloads = [_operations objectForKey:[_operation qualifiedName]];

        if (!overloads)
        {
            overloads = [CPMutableArray array];
            [_operations setObject:overloads forKey:[_operation qualifiedName]];
        }

        [overloads addObject:_operation];
        _operation = nil;
    }
    else if ([element isEqualToString:@"Key"])
    {
        _inKey = NO;
    }
    else if ([element isEqualToString:@"EnumType"] && _enumType)
    {
        [_enumType setMemberNames:_memberNames];
        [_enumType setValues:_memberValues];
        [_enumTypes setObject:_enumType forKey:[_enumType qualifiedName]];
        _enumType = nil;
    }
    else if ([element isEqualToString:@"EntityContainer"])
    {
        _inContainer = NO;
    }
}

@end

// The standard vocabularies' namespaces, by the names they go by.
var OISStandardVocabulariesCached = nil;

var OISStandardVocabularies = function()
{
    if (!OISStandardVocabulariesCached)
    {
        var all = [CPMutableDictionary dictionary],
            names = [@"Core", @"Capabilities", @"Validation", @"Authorization", @"Measures", @"Aggregation",
                     @"Temporal", @"JSON", @"Repeatability"];

        for (var i = 0; i < names.length; i++)
            [all setObject:@"Org.OData." + names[i] + @".V1" forKey:names[i]];

        OISStandardVocabulariesCached = all;
    }

    return OISStandardVocabulariesCached;
};

// A name as $metadata spells it: the one of names that differs from it only
// in case (a 4.01 client sends identifiers as $metadata has them, Part 1
// section 13.3, item 17), else the name itself.
// PORT: names is what ODataKit enumerates: a dictionary (its keys), a set
// or an array (its objects), or nil. It is declared here, ahead of the
// class whose methods it stands among in ODataSchema.m.
function ODataSchemaSpelling(/* CPString */ name, /* CPDictionary | CPSet | CPArray */ names)
{
    if (name == nil)
        return name;

    var candidates = names == nil ? [] : ([names isKindOfClass:[CPDictionary class]] ? [names allKeys]
                                       : ([names isKindOfClass:[CPSet class]] ? [names allObjects] : names)),
        found = nil;

    for (var i = 0; i < candidates.length; i++)
    {
        var candidate = candidates[i];

        if ([candidate isEqualToString:name])
            return name;

        if (found == nil && [candidate caseInsensitiveCompare:name] == CPOrderedSame)
            found = candidate;
    }

    return found != nil ? found : name;
}

@implementation ODataSchema : CPObject
{
    CPDictionary _aliases;
    CPDictionary _entityTypes      @accessors(readonly, getter=entityTypes);       // by qualified name
    CPDictionary _complexTypes     @accessors(readonly, getter=complexTypes);      // by qualified name
    CPDictionary _enumTypes        @accessors(readonly, getter=enumTypes);         // by qualified name
    CPDictionary _entitySets       @accessors(readonly, getter=entitySets);        // name -> qualified type
    // By qualified name: the overloads of each (functions overload by binding
    // type and parameter names).
    CPDictionary _operations       @accessors(readonly, getter=operations);
    CPDictionary _operationImports @accessors(readonly, getter=operationImports);  // by name
    // The OData version the service speaks: the highest its container's
    // Core.ODataVersions lists ("4.0 4.01"), else <edmx:Edmx Version="4.01">.
    CPString     _version          @accessors(readonly, getter=version);
    // The entity container is annotated Org.OData.Capabilities.V1.KeyAsSegmentSupported.
    BOOL         _keyAsSegmentSupported @accessors(readonly, getter=keyAsSegmentSupported);

    // Annotations (CSDL section 14), inline and in <Annotations Target>: by
    // target (NS.Product, NS.Product/Name, NS.Container, NS.Container/Products,
    // NS.Colour/Red), the value of each term applied to it, by the term's
    // qualified name (Org.OData.Core.V1.Description, with #Qualifier after it
    // for a qualified one, and Term@Term for an annotation of an annotation:
    // Validation.Maximum@Validation.Exclusive). Values as JSON CSDL has them: strings, numbers,
    // Booleans (a tag is true), an enumeration's member names ("Read,Write"),
    // a Collection an array, a Record a dictionary (its type as @type), a path
    // {"$Path": "..."} ($PropertyPath, $NavigationPropertyPath, ...), a dynamic
    // expression {"$If": [...]}, {"$Apply": [...], "$Function": "..."}.
    CPDictionary _annotations      @accessors(readonly, getter=annotations);
    // The entity container, qualified.
    CPString     _containerName    @accessors(readonly, getter=containerName);
    // The ways to sign in the container's Authorization.Authorizations
    // declare: those SecuritySchemes name first, in their order, with their
    // scopes; then any other.
    CPArray      _authorizations   @accessors(readonly, getter=authorizations);
}

// CSDL XML, as text. nil, with the error (ODataIncrementalStoreErrorDecoding),
// for text that is not well-formed XML or has no entity types and no entity
// sets in it.
+ (id)schemaWithData:(CPString)csdl error:(@ref)error
{
    // CSDL JSON (4.01) is read as the CSDL XML it says the same as.
    var at = 0;

    while (at < [csdl length] && (csdl.charAt(at) === " " || csdl.charAt(at) === "\n" || csdl.charAt(at) === "\r" || csdl.charAt(at) === "\t"))
        at++;

    if (at < [csdl length] && csdl.charAt(at) === "{")
    {
        // LATER: ODataCSDL.j - csdl = [ODataCSDL XMLDataForJSONData:csdl error:error].
        if (error)
            @deref(error) = OISError(ODataIncrementalStoreErrorDecoding, @"$metadata could not be read: CSDL JSON is not read yet");

        return nil;
    }

    var reader = [[OISSchemaReader alloc] init],
        parser = [[OISXMLParser alloc] initWithData:csdl];

    [parser setDelegate:reader];
    [parser setShouldProcessNamespaces:NO];

    var parsed = [parser parse];

    if (!parsed || (![[reader entityTypes] count] && ![[reader entitySets] count]))
    {
        if (error)
        {
            var why = [[parser parserError] localizedDescription] || @"no entity types or entity sets in it";

            @deref(error) = OISError(ODataIncrementalStoreErrorDecoding, @"$metadata could not be read: " + why);
        }

        return nil;
    }

    var schema = [[ODataSchema alloc] init];

    schema._aliases = [[reader aliases] copy];
    // CAPPUCCINO: ivars start nil, not NO.
    schema._keyAsSegmentSupported = NO;

    // Base types, set types and the like may be written with an alias.
    var sets = [CPMutableDictionary dictionary],
        setNames = [[reader entitySets] allKeys];

    for (var i = 0; i < setNames.length; i++)
        [sets setObject:[schema qualifiedName:[[reader entitySets] objectForKey:setNames[i]]] forKey:setNames[i]];

    var definitions = [CPMutableDictionary dictionary],
        definitionNames = [[reader typeDefinitions] allKeys];

    for (var i = 0; i < definitionNames.length; i++)
        [definitions setObject:[schema qualifiedName:[[reader typeDefinitions] objectForKey:definitionNames[i]]]
                        forKey:[schema qualifiedName:definitionNames[i]]];

    // Qualified, and a type definition as its underlying type.
    var qualify = function(/* ODataSchemaProperty */ property)
    {
        var element = [schema qualifiedName:[property elementType]];

        element = OISOr([definitions objectForKey:element], element);
        [property setType:[property isCollection] ? @"Collection(" + element + @")" : element];
    };

    var entityTypes = [[reader entityTypes] allValues];

    for (var i = 0; i < entityTypes.length; i++)
    {
        var type = entityTypes[i];

        if ([type baseType] != nil)
            [type setBaseType:[schema qualifiedName:[type baseType]]];

        var navigations = [[type declaredNavigationProperties] allValues];

        for (var j = 0; j < navigations.length; j++)
            [navigations[j] setType:[schema qualifiedName:[navigations[j] type]]];

        var properties = [[type declaredProperties] allValues];

        for (var j = 0; j < properties.length; j++)
            qualify(properties[j]);
    }

    var complexTypes = [[reader complexTypes] allValues];

    for (var i = 0; i < complexTypes.length; i++)
    {
        var type = complexTypes[i];

        if ([type baseType] != nil)
            [type setBaseType:[schema qualifiedName:[type baseType]]];

        var properties = [[type declaredProperties] allValues];

        for (var j = 0; j < properties.length; j++)
            qualify(properties[j]);
    }

    // Parameters and return types are typed as properties are.
    var qualifyType = function(/* CPString */ type)
    {
        var p = [[ODataSchemaProperty alloc] init];

        [p setType:type];
        qualify(p);

        return [p type];
    };

    var operations = [CPMutableDictionary dictionary],
        operationNames = [[reader operations] allKeys];

    for (var i = 0; i < operationNames.length; i++)
    {
        var name = operationNames[i],
            overloads = [[reader operations] objectForKey:name];

        for (var j = 0; j < overloads.length; j++)
        {
            var operation = overloads[j],
                parameters = [operation parameters];

            for (var k = 0; k < parameters.length; k++)
                [parameters[k] setType:qualifyType([parameters[k] type])];

            if ([operation returnType] != nil)
                [operation setReturnType:qualifyType([operation returnType])];
        }

        [operations setObject:[overloads copy] forKey:name];
    }

    var operationImports = [[reader operationImports] allValues];

    for (var i = 0; i < operationImports.length; i++)
        [operationImports[i] setOperation:[schema qualifiedName:[operationImports[i] operation]]];

    schema._operations = [operations copy];
    schema._operationImports = [[reader operationImports] copy];
    schema._entityTypes = [[reader entityTypes] copy];
    schema._complexTypes = [[reader complexTypes] copy];
    schema._enumTypes = [[reader enumTypes] copy];
    schema._entitySets = [sets copy];

    var annotations = [CPMutableDictionary dictionary],
        written = [reader annotations];

    for (var i = 0; i < written.length; i++)
    {
        var annotation = written[i],
            target = [schema qualifiedTarget:annotation[0]],
            term = [schema qualifiedTerm:annotation[1]],
            terms = [annotations objectForKey:target];

        if (!terms)
        {
            terms = [CPMutableDictionary dictionary];
            [annotations setObject:terms forKey:target];
        }

        [terms setObject:annotation[2] forKey:term];
    }

    schema._annotations = [annotations copy];
    schema._containerName = [reader containerName];
    schema._authorizations = [schema readAuthorizations];

    // Capabilities.KeyAsSegmentSupported, on the container.
    var targets = [annotations allKeys];

    for (var i = 0; i < targets.length; i++)
    {
        var value = [[annotations objectForKey:targets[i]] objectForKey:@"Org.OData.Capabilities.V1.KeyAsSegmentSupported"];

        if (value === YES && targets[i].indexOf(@"/") < 0)
            schema._keyAsSegmentSupported = YES;
    }

    schema._version = OISOr([reader version], @"4.0");

    // Core.ODataVersions on the container, when there is one, is what the
    // service says it speaks (Part 1 section 13.3, item 16): its highest.
    var advertised = [schema containerName] != nil ? [schema annotation:@"Core.ODataVersions" forTarget:[schema containerName]] : nil;

    if ([advertised isKindOfClass:[CPString class]])
    {
        var highest = nil,
            versions = advertised.split(/[ \t]/);

        for (var i = 0; i < versions.length; i++)
        {
            var v = versions[i];

            if (v.length && (highest == nil || [v compare:highest options:CPNumericSearch] == CPOrderedDescending))
                highest = v;
        }

        if (highest != nil)
            schema._version = highest;
    }

    return schema;
}

// A target: its first segment qualified (Self.Product/Name is
// NS.Product/Name).
- (CPString)qualifiedTarget:(CPString)target
{
    if (target == nil)
        return nil;

    var slash = target.indexOf(@"/"),
        head = slash < 0 ? target : target.substring(0, slash),
        paren = head.indexOf(@"("),
        name = paren < 0 ? head : head.substring(0, paren),
        qualified = [self qualifiedName:name];

    return qualified + target.substring(name.length);
}

- (CPString)qualifiedTerm:(CPString)term
{
    if (term == nil)
        return nil;

    if (term.indexOf(@"@") >= 0)
    {
        var parts = [CPMutableArray array],
            written = term.split(@"@");

        for (var i = 0; i < written.length; i++)
            [parts addObject:[self qualifiedTerm:written[i]]];

        return [parts componentsJoinedByString:@"@"];
    }

    var hash = term.indexOf(@"#"),
        name = hash < 0 ? term : term.substring(0, hash),
        qualifier = hash < 0 ? @"" : term.substring(hash),
        qualified = [self qualifiedName:name];

    if ([qualified isEqualToString:name])
    {
        var dot = name.lastIndexOf(@"."),
            vocabulary = dot < 0 ? nil : [OISStandardVocabularies() objectForKey:name.substring(0, dot)];

        if (vocabulary)
            qualified = vocabulary + name.substring(dot);
    }

    return qualified + qualifier;
}

// For a target as the document names it, alias or not.
- (CPDictionary)annotationsForTarget:(CPString)target
{
    return [[self annotations] objectForKey:[self qualifiedTarget:target]] || @{};
}

// A term qualified, alias-qualified, or by a standard vocabulary's own
// name whatever alias the document gives it (Core.Computed,
// Validation.Maximum, Capabilities.InsertRestrictions).
- (id)annotation:(CPString)term forTarget:(CPString)target
{
    return [[self annotationsForTarget:target] objectForKey:[self qualifiedTerm:term]];
}

- (CPArray)readAuthorizations
{
    if ([self containerName] == nil)
        return [];

    var declared = [self annotation:@"Authorization.Authorizations" forTarget:[self containerName]];

    if (![declared isKindOfClass:[CPArray class]])
        return [];

    var byName = [CPMutableDictionary dictionary],
        order = [CPMutableArray array];

    for (var i = 0; i < declared.length; i++)
    {
        var record = declared[i];

        if (![record isKindOfClass:[CPDictionary class]])
            continue;

        var authorization = [[ODataSchemaAuthorization alloc] init],
            type = [[record objectForKey:@"@type"] isKindOfClass:[CPString class]] ? [record objectForKey:@"@type"] : @"";

        [authorization setKind:[[type componentsSeparatedByString:@"."] lastObject]];
        [authorization setName:[[record objectForKey:@"Name"] isKindOfClass:[CPString class]] ? [record objectForKey:@"Name"] : [authorization kind]];
        [authorization setText:[[record objectForKey:@"Description"] isKindOfClass:[CPString class]] ? [record objectForKey:@"Description"] : nil];

        var url = function(/* CPString */ key)
        {
            return [[record objectForKey:key] isKindOfClass:[CPString class]] ? [CPURL URLWithString:[record objectForKey:key]] : nil;
        };

        [authorization setIssuerURL:url(@"IssuerUrl")];
        [authorization setTokenURL:url(@"TokenUrl")];
        [authorization setAuthorizationURL:url(@"AuthorizationUrl")];
        [authorization setScheme:[[record objectForKey:@"Scheme"] isKindOfClass:[CPString class]] ? [record objectForKey:@"Scheme"] : nil];
        [authorization setKeyName:[[record objectForKey:@"KeyName"] isKindOfClass:[CPString class]] ? [record objectForKey:@"KeyName"] : nil];

        var location = [record objectForKey:@"Location"];

        if ([location isKindOfClass:[CPDictionary class]])
            location = [[[[location objectForKey:@"$EnumMember"] description] componentsSeparatedByString:@"/"] lastObject];

        [authorization setLocation:[location isKindOfClass:[CPString class]] ? location : nil];
        [authorization setRequiredScopes:[]];
        [byName setObject:authorization forKey:[authorization name]];
        [order addObject:authorization];
    }

    var ordered = [CPMutableArray array],
        schemes = [self annotation:@"Authorization.SecuritySchemes" forTarget:[self containerName]];

    if (![schemes isKindOfClass:[CPArray class]])
        schemes = [];

    for (var i = 0; i < schemes.length; i++)
    {
        var scheme = schemes[i],
            named = [scheme isKindOfClass:[CPDictionary class]] ? [scheme objectForKey:@"Authorization"] : nil,
            authorization = [named isKindOfClass:[CPString class]] ? [byName objectForKey:named] : nil;

        if (!authorization || [ordered containsObject:authorization])
            continue;

        var scopes = [scheme objectForKey:@"RequiredScopes"];

        [authorization setRequiredScopes:[scopes isKindOfClass:[CPArray class]] ? scopes : []];
        [ordered addObject:authorization];
    }

    for (var i = 0; i < order.length; i++)
    {
        if (![ordered containsObject:order[i]])
            [ordered addObject:order[i]];
    }

    return ordered;
}

// A term (Capabilities.TopSupported) for an entity set: its own
// annotation, else the container's.
- (id)capability:(CPString)term forEntitySet:(CPString)set
{
    if ([self containerName] == nil)
        return nil;

    var value = set != nil ? [self annotation:term forTarget:[self containerName] + @"/" + set] : nil;

    return value != nil ? value : [self annotation:term forTarget:[self containerName]];
}

// On a property of an entity type, or of the base type declaring it.
- (id)annotation:(CPString)term forProperty:(CPString)name ofEntityType:(ODataSchemaEntityType)type
{
    for (var t = type; t; t = [t baseType] != nil ? [self entityTypeNamed:[t baseType]] : nil)
    {
        var value = [self annotation:term forTarget:[t qualifiedName] + @"/" + name];

        if (value != nil)
            return value;
    }

    return nil;
}

// A qualified or alias-qualified name, as the schema's qualified name.
- (CPString)qualifiedName:(CPString)name
{
    if (name == nil)
        return name;

    var dot = name.lastIndexOf(@".");

    if (dot < 0)
        return name;

    var prefix = name.substring(0, dot),
        namespace = [_aliases objectForKey:prefix];

    return namespace != nil ? namespace + name.substring(dot) : name;
}

- (ODataSchemaEntityType)entityTypeNamed:(CPString)name
{
    if (name == nil)
        return nil;

    return [[self entityTypes] objectForKey:ODataSchemaSpelling([self qualifiedName:name], [self entityTypes])];
}

- (ODataSchemaComplexType)complexTypeNamed:(CPString)name
{
    if (name == nil)
        return nil;

    return [[self complexTypes] objectForKey:ODataSchemaSpelling([self qualifiedName:name], [self complexTypes])];
}

- (ODataSchemaEnumType)enumTypeNamed:(CPString)name
{
    if (name == nil)
        return nil;

    return [[self enumTypes] objectForKey:ODataSchemaSpelling([self qualifiedName:name], [self enumTypes])];
}

// A media entity's type, or one derived from it (Part 1 section 11.1.2).
- (BOOL)entityTypeHasStream:(ODataSchemaEntityType)type
{
    for (var t = type; t; t = [t baseType] != nil ? [self entityTypeNamed:[t baseType]] : nil)
    {
        if ([t hasStream])
            return YES;
    }

    return NO;
}

// Whether it, or a type it derives from, is open.
- (BOOL)entityTypeIsOpen:(ODataSchemaEntityType)type
{
    for (var t = type; t; t = [t baseType] != nil ? [self entityTypeNamed:[t baseType]] : nil)
    {
        if ([t isOpen])
            return YES;
    }

    return NO;
}

// Its Edm.Stream properties, its base types' too, by name.
- (CPArray)streamPropertiesOfEntityType:(ODataSchemaEntityType)type
{
    var names = [CPMutableArray array];

    for (var t = type; t; t = [t baseType] != nil ? [self entityTypeNamed:[t baseType]] : nil)
    {
        var declared = [[t declaredProperties] allKeys];

        for (var i = 0; i < declared.length; i++)
        {
            if ([[[[t declaredProperties] objectForKey:declared[i]] type] isEqualToString:@"Edm.Stream"])
                [names addObject:declared[i]];
        }
    }

    return [names sortedArrayUsingSelector:@selector(compare:)];
}

// The entity type with this simple name, if exactly one has it.
- (ODataSchemaEntityType)entityTypeWithSimpleName:(CPString)name
{
    var found = nil,
        types = [[self entityTypes] allValues];

    for (var i = 0; i < types.length; i++)
    {
        var type = types[i];

        if (![[type name] isEqualToString:name])
            continue;

        if (found)
            return nil;  // two namespaces with one name: ambiguous

        found = type;
    }

    if (found)
        return found;

    // Product for PRODUCT, when that is the only one.
    for (var i = 0; i < types.length; i++)
    {
        var type = types[i];

        if ([[type name] caseInsensitiveCompare:name] != CPOrderedSame)
            continue;

        if (found)
            return nil;

        found = type;
    }

    return found;
}

- (ODataSchemaEntityType)baseOf:(ODataSchemaEntityType)type
{
    return [type baseType] != nil ? [[self entityTypes] objectForKey:[type baseType]] : nil;
}

// Through the base types.
- (CPArray)keyOfEntityType:(ODataSchemaEntityType)type
{
    for (var t = type; t; t = [self baseOf:t])
    {
        if ([[t declaredKey] count])
            return [t declaredKey];
    }

    return [];
}

- (ODataSchemaProperty)property:(CPString)name ofEntityType:(ODataSchemaEntityType)type
{
    for (var t = type; t; t = [self baseOf:t])
    {
        var property = [[t declaredProperties] objectForKey:name];

        if (property)
            return property;
    }

    return nil;
}

- (ODataSchemaNavigationProperty)navigationProperty:(CPString)name ofEntityType:(ODataSchemaEntityType)type
{
    for (var t = type; t; t = [self baseOf:t])
    {
        var navigation = [[t declaredNavigationProperties] objectForKey:name];

        if (navigation)
            return navigation;
    }

    return nil;
}

- (BOOL)entityType:(ODataSchemaEntityType)type isOrDerivesFrom:(ODataSchemaEntityType)ancestor
{
    for (var t = type; t; t = [self baseOf:t])
    {
        if ([[t qualifiedName] isEqualToString:[ancestor qualifiedName]])
            return YES;
    }

    return NO;
}

- (ODataSchemaProperty)property:(CPString)name ofComplexType:(ODataSchemaComplexType)type
{
    var depth = 0;  // a base type cycle ends somewhere

    for (var t = type; t && depth < 64; t = [t baseType] != nil ? [[self complexTypes] objectForKey:[t baseType]] : nil, depth++)
    {
        var property = [[t declaredProperties] objectForKey:name];

        if (property)
            return property;
    }

    return nil;
}

// Its properties and its base types', by name.
- (CPDictionary)propertiesOfComplexType:(ODataSchemaComplexType)type
{
    var chain = [CPMutableArray array];

    for (var t = type; t && [chain count] < 64; t = [t baseType] != nil ? [[self complexTypes] objectForKey:[t baseType]] : nil)
        [chain insertObject:t atIndex:0];

    var all = [CPMutableDictionary dictionary];

    for (var i = 0; i < chain.length; i++)
        [all addEntriesFromDictionary:[chain[i] declaredProperties]];

    return all;
}

#pragma mark - Operations

// Whether an operation's binding parameter takes this entity type (it or
// a base of it) or, with collection, a collection of them.
- (BOOL)operation:(ODataSchemaOperation)operation binds:(ODataSchemaEntityType)type collection:(BOOL)collection
{
    var binding = [operation bindingParameter];

    if (!binding)
        return NO;

    var bindingType = [binding type],
        isCollection = !!([bindingType hasPrefix:@"Collection("] && [bindingType hasSuffix:@")"]);

    if (isCollection != !!collection)
        return NO;

    var bound = isCollection ? bindingType.substring(11, bindingType.length - 1) : bindingType,
        boundType = [[self entityTypes] objectForKey:bound];

    return !!(boundType && [self entityType:type isOrDerivesFrom:boundType]);
}

// The operations bound to this entity type or a base of it; with
// collection, to a collection of them.
- (CPArray)operationsBoundToEntityType:(ODataSchemaEntityType)type collection:(BOOL)collection
{
    var found = [CPMutableArray array],
        names = [[[self operations] allKeys] sortedArrayUsingSelector:@selector(compare:)];

    for (var i = 0; i < names.length; i++)
    {
        var overloads = [[self operations] objectForKey:names[i]];

        for (var j = 0; j < overloads.length; j++)
        {
            if ([self operation:overloads[j] binds:type collection:collection])
                [found addObject:overloads[j]];
        }
    }

    return found;
}

// The one to call: bound to this type (or a base) or its collection, or
// unbound when type is nil; named simply or qualified; an overload whose
// parameters are these names, else the only one.
- (ODataSchemaOperation)operationNamed:(CPString)name
                     boundToEntityType:(ODataSchemaEntityType)type
                            collection:(BOOL)collection
                        parameterNames:(CPSet)names
{
    var candidates = [CPMutableArray array];

    if (!type)
    {
        var operationImport = [[self operationImports] objectForKey:name],
            qualified = operationImport ? [operationImport operation] : [self qualifiedName:name],
            overloads = [[self operations] objectForKey:qualified] || [];

        for (var i = 0; i < overloads.length; i++)
        {
            if (![overloads[i] isBound])
                [candidates addObject:overloads[i]];
        }
    }
    else
    {
        var qualified = name.indexOf(@".") >= 0,
            wanted = qualified ? [self qualifiedName:name] : name,
            keys = [[self operations] allKeys];

        for (var i = 0; i < keys.length; i++)
        {
            var overloads = [[self operations] objectForKey:keys[i]];

            for (var j = 0; j < overloads.length; j++)
            {
                var operation = overloads[j],
                    its = qualified ? [operation qualifiedName] : [operation name];

                if (![its isEqualToString:wanted])
                    continue;

                if ([self operation:operation binds:type collection:collection])
                    [candidates addObject:operation];
            }
        }
    }

    if ([candidates count] <= 1)
        return [candidates firstObject];

    // Overloads: the one whose parameters are the names given; else the one
    // bound most closely (a derived type's own before its base's).
    for (var i = 0; i < candidates.length; i++)
    {
        var callerParameters = [candidates[i] callerParameters],
            own = [CPMutableSet set];

        for (var j = 0; j < callerParameters.length; j++)
            [own addObject:[callerParameters[j] name]];

        if (names && [own isEqualToSet:names])
            return candidates[i];
    }

    for (var i = 0; i < candidates.length; i++)
    {
        var bound = [[candidates[i] bindingParameter] type];

        if ([bound isEqualToString:[type qualifiedName]] || [bound isEqualToString:@"Collection(" + [type qualifiedName] + @")"])
            return candidates[i];
    }

    return [candidates firstObject];
}

// Whether entities of this type are contained in others (a navigation
// property with ContainsTarget reaches this type or a base of it): such
// entities have no entity set, and are reached through their container.
- (BOOL)entityTypeIsContained:(ODataSchemaEntityType)type
{
    var containers = [[self entityTypes] allValues];

    for (var i = 0; i < containers.length; i++)
    {
        var navigations = [[containers[i] declaredNavigationProperties] allValues];

        for (var j = 0; j < navigations.length; j++)
        {
            var navigation = navigations[j];

            if (![navigation containsTarget])
                continue;

            var target = [[self entityTypes] objectForKey:[navigation type]];

            if (target && [self entityType:type isOrDerivesFrom:target])
                return YES;
        }
    }

    return NO;
}

// The entity set holding entities of this type: one declared for it, or
// for its nearest base type that has one.
- (CPString)entitySetForEntityType:(ODataSchemaEntityType)type
{
    for (var t = type; t; t = [self baseOf:t])
    {
        var sets = [CPMutableArray array],
            names = [[self entitySets] allKeys];

        for (var i = 0; i < names.length; i++)
        {
            if ([[[self entitySets] objectForKey:names[i]] isEqualToString:[t qualifiedName]])
                [sets addObject:names[i]];
        }

        // Two sets of one type: neither is the answer.
        if ([sets count] == 1)
            return [sets firstObject];

        if ([sets count] > 1)
            return nil;
    }

    return nil;
}

@end
