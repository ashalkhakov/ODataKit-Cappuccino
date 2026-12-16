/*
 * ODataModelBuilder.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataIncrementalStore/ODataModelBuilder.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// A Core Data model from a service's $metadata.
//
// Two ways to use a service's schema as a model:
//
// - At runtime, for a client that knows nothing of the service in
//   advance: +modelWithSchema: (or +[ODataIncrementalStore
//   modelForServiceAtURL:options:completionHandler:]) builds the model in
//   memory.
// - Ahead of time, for a client built on a particular service:
//   +modelDocumentForModel: is the "contents" of an .xcdatamodel, which
//   Xcode edits and FreeCoreData's momc compiles for Cappuccino like any
//   other.
//
// A service whose schema changes is a new version of the model, as in
// Core Data: a store opened with a generated model refuses a service whose
// schema is no longer the model's (see ODataIncrementalStore).
//
// The mapping: an entity type is an entity of the same name, a base type
// its super-entity; properties and navigation properties are attributes
// and relationships named in lower camel case (UserName is userName, ID is
// id), partners are inverses. Everything the store needs is written into
// userInfo (OData.type, OData.entitySet, OData.property, OData.key), so a
// generated model works without the schema. Edm types map as the store
// reads them: Date, TimeOfDay, Duration, Guid and enumerations are marked
// with their Edm type, Guid and enumerations held as strings. Complex
// values and collections are Transformable attributes marked with their
// type (NS.Address, Collection(Edm.String)): a CPDictionary and a
// CPArray, see ODataValue.j. An open type's dynamic properties are held
// in a Transformable attribute of its own, dynamicProperties, a
// CPDictionary marked OData.dynamicProperties (see ODataPropertyMapper.j):
// the property bag Core Data's own models keep what they do not declare
// in. Stream and spatial properties have no attribute; they are listed in
// the entity's userInfo under OData.unmapped.
//
// PORT: +writeModel:toPackage:changed:error: is not here: it writes an
// .xcdatamodeld's directories and files, and a page in a browser has none
// to write. ODataKit's ois-model writes the package (the same document as
// +modelDocumentForModel: gives here), and FreeCoreData's momc compiles it.

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>

@import "ODataPropertyMapper.j"
@import "ODataValue.j"
@import "ODataGeographyPoint.j"
@import "ODataError.j"
@import "OISXML.j"
@import "ODataRegex.j"
@import "ODataSchema.j"

ODataUserInfoUnmapped = @"OData.unmapped";
ODataModelVersionPrefix = @"odata:";

// MARK: - Names

var OISUppercaseLetter = new RegExp("^[\\p{Lu}\\p{Lt}]$", "u");

// UserName is userName, ID is id, URLPath is urlPath.
var OISLowerCamel = function(name)
{
    var n = 0;

    while (n < name.length && OISUppercaseLetter.test(name.charAt(n)))
        n++;

    if (n == 0)
        return name;

    if (n == name.length)
        return name.toLowerCase();

    var lower = n == 1 ? 1 : n - 1;

    return name.substring(0, lower).toLowerCase() + name.substring(lower);
};

// Names CPManagedObject or CPObject already answer to.
var OISReservedNames = [@"description", @"entity", @"objectID", @"managedObjectContext", @"class", @"hash",
                        @"self", @"superclass", @"zone", @"isDeleted", @"isInserted", @"isUpdated", @"isFault",
                        @"deleted", @"inserted", @"updated", @"fault", @"hasChanges", @"changedValues",
                        @"faultingState", @"debugDescription"];

var OISReserved = function(name)
{
    return OISReservedNames.indexOf(name) != -1;
};

// A property name for the model, unique within its entity and inherited
// names. PORT: taken is an object whose own keys are the names.
var OISPropertyName = function(wire, taken)
{
    var name = OISLowerCamel(wire);

    if (!name.length)
        name = @"property";

    if (OISReserved(name))
        name = name + @"Value";

    var unique = name;

    for (var i = 2; Object.prototype.hasOwnProperty.call(taken, unique); i++)
        unique = name + i;

    taken[unique] = YES;

    return unique;
};

// MARK: - Types

var OISPlainTypes = nil,
    OISMarkedTypes = nil;

// The attribute type for an Edm type, and the OData.type to mark it with
// when its Core Data type alone would be read as another Edm type:
// [type, marked]. nil for what has no attribute.
var OISAttributeType = function(edm, schema)
{
    // Any JSON value (the JSON vocabulary): Transformable, kept as it is.
    if (edm === @"Org.OData.JSON.V1.JSON")
        return [CPTransformableAttributeType, edm];

    // A collection of what an attribute could hold, or a complex value:
    // Transformable, a CPArray or a CPDictionary (see ODataValue.j).
    if ([edm hasPrefix:@"Collection("] && [edm hasSuffix:@")"])
    {
        var element = edm.substring(11, edm.length - 1);

        if ([element hasPrefix:@"Collection("] || !OISAttributeType(element, schema))
            return nil;

        return [CPTransformableAttributeType, @"Collection(" + [schema qualifiedName:element] + @")"];
    }

    if ([schema complexTypeNamed:edm])
        return [CPTransformableAttributeType, [schema qualifiedName:edm]];

    // A point on the Earth: Transformable, an ODataGeographyPoint.
    if (edm === @"Edm.GeographyPoint")
        return [CPTransformableAttributeType, edm];

    if ([schema enumTypeNamed:edm])
        return [CPStringAttributeType, [schema qualifiedName:edm]];

    if (!OISPlainTypes)
    {
        OISPlainTypes = {
            @"Edm.String": CPStringAttributeType, @"Edm.Boolean": CPBooleanAttributeType,
            @"Edm.Byte": CPInteger16AttributeType, @"Edm.SByte": CPInteger16AttributeType,
            @"Edm.Int16": CPInteger16AttributeType, @"Edm.Int32": CPInteger32AttributeType,
            @"Edm.Int64": CPInteger64AttributeType, @"Edm.Decimal": CPDecimalAttributeType,
            @"Edm.Double": CPDoubleAttributeType, @"Edm.Single": CPFloatAttributeType,
            @"Edm.DateTimeOffset": CPDateAttributeType, @"Edm.Binary": CPBinaryDataAttributeType
        };
        OISMarkedTypes = {
            @"Edm.Date": CPDateAttributeType, @"Edm.TimeOfDay": CPStringAttributeType,
            @"Edm.Duration": CPDoubleAttributeType, @"Edm.Guid": CPStringAttributeType
        };
    }

    if (Object.prototype.hasOwnProperty.call(OISPlainTypes, edm))
        return [OISPlainTypes[edm], nil];

    if (Object.prototype.hasOwnProperty.call(OISMarkedTypes, edm))
        return [OISMarkedTypes[edm], edm];

    return nil;
};

var OISAttributeTypeName = function(type)
{
    switch (type)
    {
        case CPInteger16AttributeType:
            return @"Integer 16";

        case CPInteger32AttributeType:
            return @"Integer 32";

        case CPInteger64AttributeType:
            return @"Integer 64";

        case CPDecimalAttributeType:
            return @"Decimal";

        case CPDoubleAttributeType:
            return @"Double";

        case CPFloatAttributeType:
            return @"Float";

        case CPStringAttributeType:
            return @"String";

        case CPBooleanAttributeType:
            return @"Boolean";

        case CPDateAttributeType:
            return @"Date";

        case CPBinaryDataAttributeType:
            return @"Binary";

        default:
            return type == CPUUIDAttributeType ? @"UUID" : @"Transformable";
    }
};

// MARK: - The model

// MARK: Vocabularies

var OISConstraint = function(keyPath, type, constant)
{
    var left = keyPath ? [CPExpression expressionForKeyPath:keyPath] : [CPExpression expressionForEvaluatedObject];

    return [CPComparisonPredicate predicateWithLeftExpression:left
                                              rightExpression:[CPExpression expressionForConstantValue:constant]
                                                     modifier:CPDirectPredicateModifier
                                                         type:type
                                                      options:0];
};

// PORT: a boolean answers -isKindOfClass:[CPNumber class] too, as @YES does.
var OISIsNumber = function(value)
{
    return value != nil && [value isKindOfClass:[CPNumber class]];
};

// A bound as the attribute holds it: a date from its text, a decimal as
// a CPDecimalNumber.
var OISBound = function(value, type)
{
    if (type == CPDateAttributeType)
        return [value isKindOfClass:[CPString class]] ? ODataDateFromString(value) : nil;

    if (!OISIsNumber(value))
        return nil;

    if (type == CPDecimalAttributeType && ![value isKindOfClass:[CPDecimalNumber class]])
        return [CPDecimalNumber decimalNumberWithString:String(value)];

    return value;
};

// What a property's annotations say, in the model: Core's in userInfo,
// Validation's as Core Data's own validation, so that an object that breaks
// them fails at -save:, before the service is asked; and every annotation,
// as JSON, under OData.annotations.
var OISApplyVocabularies = function(/* CPDictionary */ annotations, /* ODataSchemaProperty */ property,
                                    /* CPAttributeDescription */ attribute, /* CPMutableDictionary */ info)
{
    if (![annotations count] && [property maxLength] == nil)
        return;

    var core = @"Org.OData.Core.V1.",
        validation = @"Org.OData.Validation.V1.",
        description = [annotations objectForKey:core + @"Description"];

    if ([description isKindOfClass:[CPString class]])
        [info setObject:description forKey:ODataUserInfoDescription];

    var longDescription = [annotations objectForKey:core + @"LongDescription"];

    if ([longDescription isKindOfClass:[CPString class]])
        [info setObject:longDescription forKey:ODataUserInfoLongDescription];

    if ([annotations objectForKey:core + @"Computed"] === YES)
        [info setObject:@"YES" forKey:ODataUserInfoComputed];

    if ([annotations objectForKey:core + @"Immutable"] === YES)
        [info setObject:@"YES" forKey:ODataUserInfoImmutable];

    var permissions = [annotations objectForKey:core + @"Permissions"];

    if ([permissions isKindOfClass:[CPString class]])
        [info setObject:permissions forKey:ODataUserInfoPermissions];

    var measures = @"Org.OData.Measures.V1.",
        unit = [annotations objectForKey:measures + @"Unit"];

    if (unit == nil)
        unit = [annotations objectForKey:measures + @"UNECEUnit"];

    if ([unit isKindOfClass:[CPString class]])
        [info setObject:unit forKey:ODataUserInfoUnit];

    var scale = [annotations objectForKey:measures + @"Scale"];

    if (OISIsNumber(scale))
        [info setObject:[scale stringValue] forKey:ODataUserInfoScale];

    var currency = [annotations objectForKey:measures + @"ISOCurrency"];

    if ([currency isKindOfClass:[CPString class]])
        [info setObject:currency forKey:ODataUserInfoISOCurrency];

    if ([annotations count])
    {
        var json = OISJSONText(annotations);

        if (json)
            [info setObject:json forKey:ODataUserInfoAnnotations];
    }

    if (!attribute)
        return;

    var predicates = [],
        warnings = [],
        type = [attribute attributeType],
        date = type == CPDateAttributeType,
        minimumTerm = validation + @"Minimum",
        maximumTerm = validation + @"Maximum",
        exclusive = @"@" + validation + @"Exclusive",
        minimum = OISBound([annotations objectForKey:minimumTerm], type);

    if (minimum != nil)
    {
        var open = [annotations objectForKey:minimumTerm + exclusive] === YES;

        predicates.push(OISConstraint(nil, open ? CPGreaterThanPredicateOperatorType : CPGreaterThanOrEqualToPredicateOperatorType, minimum));
        warnings.push(date ? CPValidationDateTooSoonError : CPValidationNumberTooSmallError);
    }

    var maximum = OISBound([annotations objectForKey:maximumTerm], type);

    if (maximum != nil)
    {
        var open = [annotations objectForKey:maximumTerm + exclusive] === YES;

        predicates.push(OISConstraint(nil, open ? CPLessThanPredicateOperatorType : CPLessThanOrEqualToPredicateOperatorType, maximum));
        warnings.push(date ? CPValidationDateTooLateError : CPValidationNumberTooLargeError);
    }

    if (type == CPStringAttributeType)
    {
        var pattern = [annotations objectForKey:validation + @"Pattern"],
            // ECMAScript's, found anywhere, as MATCHES reads it; none where it
            // cannot say the same, rather than a constraint that is not the
            // service's.
            anywhere = [pattern isKindOfClass:[CPString class]] ? [ODataRegex matchesPatternFindingECMAScript:pattern error:nil] : nil;

        if (anywhere)
        {
            predicates.push(OISConstraint(nil, CPMatchesPredicateOperatorType, anywhere));
            warnings.push(CPValidationStringPatternMatchingError);
        }

        if ([property maxLength] != nil)
        {
            predicates.push(OISConstraint(@"length", CPLessThanOrEqualToPredicateOperatorType, [property maxLength]));
            warnings.push(CPValidationStringTooLongError);
        }
    }

    var allowed = [annotations objectForKey:validation + @"AllowedValues"];

    if ([allowed isKindOfClass:[CPArray class]])
    {
        var values = [];

        for (var i = 0; i < [allowed count]; i++)
        {
            var record = allowed[i],
                value = [record isKindOfClass:[CPDictionary class]] ? [record objectForKey:@"Value"] : nil;

            if (value == nil)
                continue;

            var bound = type == CPStringAttributeType ? value : OISBound(value, type);

            if (bound != nil)
                values.push(bound);
        }

        if (values.length)
        {
            predicates.push(OISConstraint(nil, CPInPredicateOperatorType, values));
            warnings.push(CPManagedObjectValidationError);
        }
    }

    if (predicates.length)
        [attribute setValidationPredicates:predicates withValidationWarnings:warnings];
};

var OISSortedKeysOf = function(/* CPDictionary */ dictionary)
{
    return [([dictionary allKeys] || []) sortedArrayUsingSelector:@selector(compare:)];
};

// MARK: - Writing a model

// An element with these attributes, in this order: name, value, ...
var OISModelElement = function(name, attributes)
{
    var element = [[OISXMLElement alloc] initWithName:name];

    for (var i = 0; attributes && i + 1 < attributes.length; i += 2)
        [element addAttribute:[OISXMLNode attributeWithName:attributes[i] stringValue:String(attributes[i + 1])]];

    return element;
};

var OISAddUserInfo = function(/* OISXMLElement */ parent, /* CPDictionary */ info)
{
    if (![info count])
        return;

    var userInfo = OISModelElement(@"userInfo", nil),
        keys = OISSortedKeysOf(info);

    for (var i = 0; i < [keys count]; i++)
    {
        var value = [info objectForKey:keys[i]];

        [userInfo addChild:OISModelElement(@"entry", [@"key", keys[i], @"value", value.isa ? [value description] : String(value)])];
    }

    [parent addChild:userInfo];
};

@implementation ODataModelBuilder : CPObject

// odata:<16 hex digits>: a hash of everything in the schema the model is
// made from (entity types, properties, keys, navigation, enumerations,
// entity sets), so it changes when, and only when, the model would.
+ (CPString)versionIdentifierForSchema:(ODataSchema)schema
{
    // A canonical text of what the model is made from, hashed (FNV-1a, 64
    // bits: this identifies a version, it does not protect anything).
    var canonical = @"",
        names = OISSortedKeysOf([schema entityTypes]);

    for (var i = 0; i < [names count]; i++)
    {
        var name = names[i],
            type = [[schema entityTypes] objectForKey:name],
            properties = OISSortedKeysOf([type declaredProperties]),
            navigations = OISSortedKeysOf([type declaredNavigationProperties]);

        canonical += [CPString stringWithFormat:@"E %@ %@ %d %@%@\n", name, [type baseType] || @"", [type isAbstract] ? 1 : 0,
                               [([type declaredKey] || []) componentsJoinedByString:@","], [type isOpen] ? @" open" : @""];

        for (var j = 0; j < [properties count]; j++)
        {
            var property = [[type declaredProperties] objectForKey:properties[j]];

            canonical += [CPString stringWithFormat:@"P %@ %@ %d\n", properties[j], [property type], [property nullable] ? 1 : 0];
        }

        for (var j = 0; j < [navigations count]; j++)
        {
            var navigation = [[type declaredNavigationProperties] objectForKey:navigations[j]];

            canonical += [CPString stringWithFormat:@"N %@ %@ %d %@\n", navigations[j], [navigation type], [navigation isCollection] ? 1 : 0, [navigation partner] || @""];
        }
    }

    names = OISSortedKeysOf([schema complexTypes]);

    for (var i = 0; i < [names count]; i++)
    {
        var type = [[schema complexTypes] objectForKey:names[i]],
            properties = OISSortedKeysOf([type declaredProperties]);

        canonical += [CPString stringWithFormat:@"C %@ %@ %d %d\n", names[i], [type baseType] || @"", [type isAbstract] ? 1 : 0, [type isOpen] ? 1 : 0];

        for (var j = 0; j < [properties count]; j++)
        {
            var property = [[type declaredProperties] objectForKey:properties[j]];

            canonical += [CPString stringWithFormat:@"P %@ %@ %d\n", properties[j], [property type], [property nullable] ? 1 : 0];
        }
    }

    names = OISSortedKeysOf([schema enumTypes]);

    for (var i = 0; i < [names count]; i++)
    {
        var type = [[schema enumTypes] objectForKey:names[i]],
            members = [type memberNames] || [];

        canonical += [CPString stringWithFormat:@"M %@ %d", names[i], [type isFlags] ? 1 : 0];

        for (var j = 0; j < [members count]; j++)
            canonical += [CPString stringWithFormat:@" %@=%@", members[j], [[type values] objectForKey:members[j]]];

        canonical += @"\n";
    }

    names = OISSortedKeysOf([schema entitySets]);

    for (var i = 0; i < [names count]; i++)
        canonical += [CPString stringWithFormat:@"S %@ %@\n", names[i], [[schema entitySets] objectForKey:names[i]]];

    // PORT: the 64 bits are a BigInt's; the bytes are the text's UTF-8.
    var bytes = unescape(encodeURIComponent(canonical)),
        hash = BigInt("14695981039346656037"),
        prime = BigInt("1099511628211");

    for (var i = 0; i < bytes.length; i++)
    {
        hash ^= BigInt(bytes.charCodeAt(i));
        hash = BigInt.asUintN(64, hash * prime);
    }

    var hex = hash.toString(16);

    while (hex.length < 16)
        hex = @"0" + hex;

    return ODataModelVersionPrefix + hex;
}

// The model's odata: version identifier, or nil for a model not built
// from a schema.
+ (CPString)versionIdentifierOfModel:(CPManagedObjectModel)model
{
    var identifiers = [[model versionIdentifiers] allObjects] || [];

    for (var i = 0; i < [identifiers count]; i++)
        if ([identifiers[i] isKindOfClass:[CPString class]] && [identifiers[i] hasPrefix:ODataModelVersionPrefix])
            return identifiers[i];

    return nil;
}

// The model a schema describes, with the schema's fingerprint as its one
// version identifier.
+ (CPManagedObjectModel)modelWithSchema:(ODataSchema)schema
{
    var version = [self versionIdentifierForSchema:schema],
        types = [schema entityTypes],
        typeNames = OISSortedKeysOf(types);

    // Entity names: the type's name, unless two namespaces share it.
    var entities = {},  // qualified type -> entity
        simpleNames = {};  // PORT: a name's count, under "$" and the name: a type may be named as a property every object has

    for (var i = 0; i < [typeNames count]; i++)
    {
        var simple = @"$" + [[types objectForKey:typeNames[i]] name];

        simpleNames[simple] = (simpleNames[simple] || 0) + 1;
    }

    for (var i = 0; i < [typeNames count]; i++)
    {
        var qualified = typeNames[i],
            type = [types objectForKey:qualified],
            name = simpleNames[@"$" + [type name]] > 1 ? qualified.split(@".").join(@"_") : [type name];

        if ([name length])
            name = name.substring(0, 1).toUpperCase() + name.substring(1);

        var entity = [[CPEntityDescription alloc] init];

        [entity setName:name];
        // PORT: NSManagedObject's name here.
        [entity setManagedObjectClassName:@"CPManagedObject"];
        [entity setAbstract:!![type isAbstract]];

        var info = [CPMutableDictionary dictionaryWithObject:qualified forKey:ODataUserInfoType],
            // Its own set: a derived type is found through its base's.
            sets = [],
            allSets = [[schema entitySets] allKeys];

        for (var j = 0; j < [allSets count]; j++)
            if ([[[schema entitySets] objectForKey:allSets[j]] isEqualToString:qualified])
                sets.push(allSets[j]);

        if (sets.length == 1)
            [info setObject:sets[0] forKey:ODataUserInfoEntitySet];

        OISApplyVocabularies([schema annotationsForTarget:qualified], nil, nil, info);
        [entity setUserInfo:info];
        entities[qualified] = entity;
    }

    var hasEntity = function(qualified)
    {
        return qualified != nil && Object.prototype.hasOwnProperty.call(entities, qualified);
    };

    // Attributes, and a place for relationships, entity by entity; base
    // types first, so a derived type knows the names it inherits.
    var taken = {},          // qualified type -> the names, an object's keys
        relationships = {},  // "Type/Nav" -> relationship
        properties = {},     // qualified type -> Array
        ordered = [],
        placed = {};

    while (ordered.length < [typeNames count])
    {
        var before = ordered.length;

        for (var i = 0; i < [typeNames count]; i++)
        {
            var qualified = typeNames[i];

            if (placed[qualified] === YES)
                continue;

            var base = [[types objectForKey:qualified] baseType];

            if (base && hasEntity(base) && placed[base] !== YES)
                continue;

            ordered.push(qualified);
            placed[qualified] = YES;
        }

        if (ordered.length == before)
            break;  // a base type cycle: leave the rest out
    }

    for (var o = 0; o < ordered.length; o++)
    {
        var qualified = ordered[o],
            type = [types objectForKey:qualified],
            base = [type baseType] && hasEntity([type baseType]) ? [type baseType] : nil,
            names = {},
            own = [],
            unmapped = [],
            key = [type declaredKey] || [],
            wires = OISSortedKeysOf([type declaredProperties]);

        if (base)
            for (var inherited in taken[base])
                if (Object.prototype.hasOwnProperty.call(taken[base], inherited))
                    names[inherited] = YES;

        taken[qualified] = names;

        for (var i = 0; i < [wires count]; i++)
        {
            var wire = wires[i],
                property = [[type declaredProperties] objectForKey:wire],
                typed = OISAttributeType([property type], schema);

            if (!typed)
            {
                unmapped.push(wire);
                continue;
            }

            var attributeType = typed[0],
                marked = typed[1],
                isKey = [key containsObject:wire],
                attr = [[CPAttributeDescription alloc] init];

            [attr setName:OISPropertyName(wire, names)];
            [attr setAttributeType:attributeType];

            // Files and images: kept beside the store, not in its rows (a SQLite
            // store's, past 128 KiB), so reading a row does not read them.
            if (attributeType == CPBinaryDataAttributeType && !isKey)
                [attr setAllowsExternalBinaryDataStorage:YES];

            [attr setOptional:!![property nullable] && !isKey];

            var info = [CPMutableDictionary dictionaryWithObject:wire forKey:ODataUserInfoProperty];

            if (isKey)
                [info setObject:@"YES" forKey:ODataUserInfoKey];

            if (marked)
                [info setObject:marked forKey:ODataUserInfoType];

            OISApplyVocabularies([schema annotationsForTarget:qualified + @"/" + wire], property, attr, info);
            [attr setUserInfo:info];

            if (attributeType == CPTransformableAttributeType)
            {
                // PORT: the names a model file has, which FreeCoreData reads as Cocoa's.
                [attr setValueTransformerName:@"NSSecureUnarchiveFromData"];
                [attr setAttributeValueClassName:marked === @"Org.OData.JSON.V1.JSON" ? nil
                                               : [property isCollection] ? @"NSArray" : @"NSDictionary"];

                // Points are no property-list values: a transformer of their own.
                if ([marked hasSuffix:@"Edm.GeographyPoint"] || [marked hasSuffix:@"Edm.GeographyPoint)"])
                {
                    [attr setValueTransformerName:ODataGeographyPointTransformerName];

                    if (![property isCollection])
                        [attr setAttributeValueClassName:@"ODataGeographyPoint"];
                }
            }

            own.push(attr);
        }

        // An open type's dynamic properties: a bag of them, which its derived
        // types inherit.
        if ([type isOpen] && !(base && [schema entityTypeIsOpen:[types objectForKey:base]]))
        {
            var bag = [[CPAttributeDescription alloc] init];

            [bag setName:OISPropertyName(@"DynamicProperties", names)];
            [bag setAttributeType:CPTransformableAttributeType];
            [bag setOptional:YES];
            [bag setValueTransformerName:@"NSSecureUnarchiveFromData"];
            [bag setAttributeValueClassName:@"NSDictionary"];
            [bag setUserInfo:[CPDictionary dictionaryWithObject:@"YES" forKey:ODataUserInfoDynamicProperties]];
            own.push(bag);
        }

        wires = OISSortedKeysOf([type declaredNavigationProperties]);

        for (var i = 0; i < [wires count]; i++)
        {
            var wire = wires[i],
                navigation = [[type declaredNavigationProperties] objectForKey:wire],
                destination = hasEntity([navigation type]) ? entities[[navigation type]] : nil;

            if (!destination)
            {
                unmapped.push(wire);
                continue;
            }

            var rel = [[CPRelationshipDescription alloc] init];

            [rel setName:OISPropertyName(wire, names)];
            [rel setDestinationEntity:destination];
            [rel setMinCount:0];
            [rel setMaxCount:[navigation isCollection] ? 0 : 1];
            [rel setOptional:YES];
            [rel setDeleteRule:CPNullifyDeleteRule];

            var relInfo = [CPMutableDictionary dictionaryWithObject:wire forKey:ODataUserInfoProperty],
                relAnnotations = [schema annotationsForTarget:qualified + @"/" + wire];

            OISApplyVocabularies(relAnnotations, nil, nil, relInfo);

            if ([navigation isCollection])
            {
                var least = [relAnnotations objectForKey:@"Org.OData.Validation.V1.MinItems"],
                    most = [relAnnotations objectForKey:@"Org.OData.Validation.V1.MaxItems"];

                if (OISIsNumber(least))
                    [rel setMinCount:[least unsignedIntegerValue]];

                if (OISIsNumber(most))
                    [rel setMaxCount:[most unsignedIntegerValue]];
            }

            [rel setUserInfo:relInfo];
            relationships[qualified + @"/" + wire] = rel;
            own.push(rel);
        }

        if (unmapped.length)
        {
            var entity = entities[qualified],
                info = [[entity userInfo] mutableCopy];

            [info setObject:unmapped.join(@",") forKey:ODataUserInfoUnmapped];
            [entity setUserInfo:info];
        }

        properties[qualified] = own;
    }

    // Application time: a timeline set's period and object key
    // (Temporal.ApplicationTimeSupport), in the userInfo the server reads.
    for (var o = 0; o < ordered.length; o++)
    {
        var qualified = ordered[o],
            entity = entities[qualified],
            set = [[entity userInfo] objectForKey:ODataUserInfoEntitySet],
            support = set ? [schema capability:@"Temporal.ApplicationTimeSupport" forEntitySet:set] : nil,
            timeline = [support isKindOfClass:[CPDictionary class]] ? [support objectForKey:@"Timeline"] : nil;

        if (![timeline isKindOfClass:[CPDictionary class]] || ![[timeline objectForKey:@"@type"] hasSuffix:@"TimelineVisible"])
            continue;

        var byWire = {},
            mine = properties[qualified];

        for (var i = 0; i < mine.length; i++)
            if ([mine[i] isKindOfClass:[CPAttributeDescription class]])
                byWire[[[mine[i] userInfo] objectForKey:ODataUserInfoProperty]] = [mine[i] name];

        var path = function(value)
        {
            var wire = [value isKindOfClass:[CPDictionary class]] ? [value objectForKey:@"$PropertyPath"] : nil;

            return wire != nil && Object.prototype.hasOwnProperty.call(byWire, wire) ? byWire[wire] : nil;
        };

        var start = path([timeline objectForKey:@"PeriodStart"]),
            end = path([timeline objectForKey:@"PeriodEnd"]);

        if (!start || !end)
            continue;

        var info = [[entity userInfo] mutableCopy],
            objectKey = [],
            items = [[timeline objectForKey:@"ObjectKey"] isKindOfClass:[CPArray class]] ? [timeline objectForKey:@"ObjectKey"] : [];

        [info setObject:start forKey:ODataUserInfoPeriodStart];
        [info setObject:end forKey:ODataUserInfoPeriodEnd];

        for (var i = 0; i < [items count]; i++)
            if (path(items[i]))
                objectKey.push(path(items[i]));

        if (objectKey.length)
            [info setObject:objectKey.join(@",") forKey:ODataUserInfoObjectKey];

        var unit = [support objectForKey:@"UnitOfTime"];

        if ([unit isKindOfClass:[CPDictionary class]] && [unit objectForKey:@"ClosedClosedPeriods"] === YES)
            [info setObject:@"YES" forKey:ODataUserInfoClosedClosedPeriods];

        [entity setUserInfo:info];
    }

    // Partners are inverses.
    for (var o = 0; o < ordered.length; o++)
    {
        var qualified = ordered[o],
            type = [types objectForKey:qualified],
            wires = [[type declaredNavigationProperties] allKeys] || [];

        for (var i = 0; i < [wires count]; i++)
        {
            var navigation = [[type declaredNavigationProperties] objectForKey:wires[i]],
                rel = relationships[qualified + @"/" + wires[i]];

            if (!rel || ![navigation partner])
                continue;

            var partner = nil;

            for (var t = [types objectForKey:[navigation type]]; t && !partner; t = [t baseType] ? [types objectForKey:[t baseType]] : nil)
                partner = relationships[[t qualifiedName] + @"/" + [navigation partner]];

            if (partner)
            {
                [rel setInverseRelationship:partner];
                [partner setInverseRelationship:rel];
            }
        }
    }

    var all = [];

    for (var o = 0; o < ordered.length; o++)
    {
        var entity = entities[ordered[o]];

        [entity setProperties:properties[ordered[o]]];
        all.push(entity);
    }

    for (var o = 0; o < ordered.length; o++)
    {
        var children = [];

        for (var i = 0; i < ordered.length; i++)
            if ([[[types objectForKey:ordered[i]] baseType] isEqualToString:ordered[o]])
                children.push(entities[ordered[i]]);

        if (children.length)
            [entities[ordered[o]] setSubentities:children];
    }

    var model = [[CPManagedObjectModel alloc] init];

    [model setEntities:all];
    [model setVersionIdentifiers:[CPSet setWithObject:version]];

    return model;
}

// MARK: - Writing a model

// The xcdatamodel "contents" document for a model.
+ (CPString)modelDocumentForModel:(CPManagedObjectModel)model
{
    var version = [self versionIdentifierOfModel:model],
        root = OISModelElement(@"model", [
            @"type", @"com.apple.IDECoreDataModeler.DataModel", @"documentVersion", @"1.0", @"lastSavedToolsVersion", @"1",
            @"systemVersion", @"1", @"minimumToolsVersion", @"Automatic", @"sourceLanguage", @"Objective-C",
            @"userDefinedModelVersionIdentifier", version || @""]),
        entities = [[model entities] sortedArrayUsingFunction:function(a, b)
        {
            return [[a name] compare:[b name]];
        }];

    for (var e = 0; e < [entities count]; e++)
    {
        var entity = entities[e],
            element = OISModelElement(@"entity", [@"name", [entity name]]),
            cls = [entity managedObjectClassName];

        if ([cls length] && cls !== @"NSManagedObject" && cls !== @"CPManagedObject")
            [element addAttribute:[OISXMLNode attributeWithName:@"representedClassName" stringValue:cls]];

        if ([entity superentity])
            [element addAttribute:[OISXMLNode attributeWithName:@"parentEntity" stringValue:[[entity superentity] name]]];

        if ([entity isAbstract])
            [element addAttribute:[OISXMLNode attributeWithName:@"isAbstract" stringValue:@"YES"]];

        [element addAttribute:[OISXMLNode attributeWithName:@"syncable" stringValue:@"YES"]];

        var inherited = [[entity superentity] propertiesByName],
            names = OISSortedKeysOf([entity propertiesByName]);

        for (var i = 0; i < [names count]; i++)
        {
            var name = names[i];

            if ([inherited objectForKey:name])
                continue;

            var property = [[entity propertiesByName] objectForKey:name],
                child;

            if ([property isKindOfClass:[CPAttributeDescription class]])
            {
                var attr = property,
                    type = [attr attributeType],
                    attributes = [@"name", name, @"optional", [attr isOptional] ? @"YES" : @"NO",
                                  @"attributeType", OISAttributeTypeName(type)];

                if ([[attr valueTransformerName] length])
                    attributes.push(@"valueTransformerName", [attr valueTransformerName]);

                if ([[attr attributeValueClassName] length])
                    attributes.push(@"customClassName", [attr attributeValueClassName]);

                // Part of the attribute's version hash: a model written without it
                // is not the version of the one built from the schema.
                if ([attr allowsExternalBinaryDataStorage])
                    attributes.push(@"allowsExternalBinaryDataStorage", @"YES");

                if (type == CPInteger16AttributeType || type == CPInteger32AttributeType ||
                    type == CPInteger64AttributeType || type == CPDoubleAttributeType ||
                    type == CPFloatAttributeType || type == CPBooleanAttributeType ||
                    type == CPDateAttributeType)
                    attributes.push(@"usesScalarValueType", @"NO");

                child = OISModelElement(@"attribute", attributes);
            }
            else if ([property isKindOfClass:[CPRelationshipDescription class]])
            {
                var rel = property,
                    attributes = [@"name", name, @"optional", @"YES"];

                if ([rel isToMany])
                    attributes.push(@"toMany", @"YES");
                else
                    attributes.push(@"maxCount", @"1");

                attributes.push(@"deletionRule", @"Nullify", @"destinationEntity", [[rel destinationEntity] name] || @"");

                if ([rel inverseRelationship])
                    attributes.push(@"inverseName", [[rel inverseRelationship] name],
                                    @"inverseEntity", [[[rel inverseRelationship] entity] name] || @"");

                child = OISModelElement(@"relationship", attributes);
            }
            else
                continue;

            OISAddUserInfo(child, [property userInfo]);
            [element addChild:child];
        }

        OISAddUserInfo(element, [entity userInfo]);
        [root addChild:element];
    }

    var document = [[OISXMLDocument alloc] initWithRootElement:root];

    [document setVersion:@"1.0"];
    [document setCharacterEncoding:@"UTF-8"];
    [document setStandalone:YES];

    return [document XMLDataWithOptions:ODataXMLNodePrettyPrint | ODataXMLNodeCompactEmptyElement];
}

@end
