/*
 * ODataPropertyMapper.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataKit/ODataPropertyMapper.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>

@import "ODataValue.j"
@import "ODataSchema.j"
@import "ODataExpression.j"


@global ODataUserInfoType
@global ODataIsIdentifier
@global ODataTypeNameFromControlInformation

ODataPropertyNamingAsIs = 0;
ODataPropertyNamingPascalCase = 1;

ODataUserInfoEntitySet = @"OData.entitySet";
ODataUserInfoProperty = @"OData.property";
ODataUserInfoKey = @"OData.key";
// The Core vocabulary in userInfo: OData.description and
// OData.longDescription (text), OData.computed and OData.immutable (YES),
// OData.permissions (Read, ReadWrite, None); and OData.annotations, any
// annotations at all, by term, as a dictionary of JSON CSDL values or JSON
// text of one ({"Validation.Pattern": "^[A-Z]", "Core.Description#fr":
// "Nom"}). A service writes them into $metadata; a model built from
// $metadata has them from its annotations.
ODataUserInfoDescription = @"OData.description";
ODataUserInfoLongDescription = @"OData.longDescription";
ODataUserInfoComputed = @"OData.computed";
// userInfo on a transient attribute: OData.keyPath, a key path from the row
// to what it stands for (processInstance.businessKey): a property served as
// any other, but read only (Core.Computed), its value the key path's, and
// filtered and sorted by it as the store reaches it, in the same fetch. A
// value kept once, where it is, and served beside the rows that reach it,
// with no copy to keep in step and no migration.
ODataUserInfoKeyPath = @"OData.keyPath";
ODataUserInfoImmutable = @"OData.immutable";
ODataUserInfoPermissions = @"OData.permissions";
// The Measures vocabulary in userInfo: OData.unit (Measures.Unit, "kg"),
// OData.isoCurrency (Measures.ISOCurrency: an ISO 4217 code, "EUR", or the
// name of the attribute that holds one), OData.scale (Measures.Scale: the
// decimal places that are significant).
ODataUserInfoUnit = @"OData.unit";
ODataUserInfoISOCurrency = @"OData.isoCurrency";
ODataUserInfoScale = @"OData.scale";
ODataUserInfoAnnotations = @"OData.annotations";
// Application time (the Temporal vocabulary), userInfo on an entity whose
// rows are time slices, each valid for a period (Temporal.TimelineVisible):
// OData.periodStart and OData.periodEnd name its Date attributes, the
// period's start and end (none or 9999-12-31: no end); OData.objectKey the
// attributes, comma-separated, that say which object a slice belongs to
// (none: one object); OData.closedClosedPeriods YES when the end is the
// last day of the period rather than the first after it (Edm.Date only).
ODataUserInfoPeriodStart = @"OData.periodStart";
ODataUserInfoPeriodEnd = @"OData.periodEnd";
ODataUserInfoObjectKey = @"OData.objectKey";
ODataUserInfoClosedClosedPeriods = @"OData.closedClosedPeriods";
// An open type's dynamic properties (JSON Format section 4.6.3), which the
// model does not declare: OData.dynamicProperties YES on a Transformable
// attribute (a CPDictionary) marks it as the property bag that holds them,
// by name, each value as ODataValueCoder's -dynamicPropertiesInJSON:...
// reads it. It is no property on the wire: its entries are, each by its
// own name, read from what the entity's JSON has that nothing declares,
// written back as members of their own (a removed one as null), and a key
// path into it (dynamicProperties.Nickname) is the property's name
// (Nickname). Assign a new dictionary to change it: Core Data does not see
// a dictionary change in place.
ODataUserInfoDynamicProperties = @"OData.dynamicProperties";
// OData.served NO on an attribute or a relationship leaves it out of what
// a service serves: it is no property of its entity type, in $metadata or
// a payload, and naming it -- in a path, a query option or a body -- is an
// error as for any unknown name. What an application keeps for itself
// beside what it serves. A key cannot be left out. A client's store, over
// the same model, leaves it out of what it sends and asks for, refuses to
// filter or sort by it, and keeps what a save gives it in memory, for as
// long as the store is open: the service never has it.
ODataUserInfoServed = @"OData.served";

// PORT: JSON text read as ODataKit reads it with NSJSONSerialization:
// dictionaries, arrays and CPNull where JSON.parse gives objects, arrays
// and null.
var OISObjectFromJSON = function(value)
{
    if (value === null || value === undefined)
        return [CPNull null];

    if (Array.isArray(value))
    {
        var array = [];

        for (var i = 0; i < value.length; i++)
            array.push(OISObjectFromJSON(value[i]));

        return array;
    }

    if (typeof value === "object")
    {
        var dictionary = [CPMutableDictionary dictionary];

        for (var key in value)
            if (Object.prototype.hasOwnProperty.call(value, key))
                [dictionary setObject:OISObjectFromJSON(value[key]) forKey:key];

        return dictionary;
    }

    return value;
};

// PORT: ODataRegex is not translated (LATER: ODataRegex), and here its
// +matchesPatternFindingECMAScript:error: needs none of it: OData's
// pattern is ECMAScript's, and Cappuccino's MATCHES reads its pattern as a
// JavaScript RegExp, so no dialect is written into another. The pattern
// that finds it anywhere, whether MATCHES tests the whole text (as
// Cocoa's) or finds the pattern in it (as Cappuccino's does now); nil for
// what is no pattern.
var OISMatchesPatternFindingECMAScript = function(pattern)
{
    try
    {
        new RegExp(pattern);
    }
    catch (exception)
    {
        return nil;
    }

    return @"[\\s\\S]*(?:" + pattern + @")[\\s\\S]*";
};

// CAPPUCCINO: CPNumber's -decimalValue is not implemented ("NOT YET
// IMPLEMENTED"), so ODataKit's [NSDecimalNumber decimalNumberWithDecimal:
// [number decimalValue]] is written through the number's text, as
// CPDecimalNumber's own -compare: does. To be -decimalValue again when
// Cappuccino has it.
var OISDecimalNumber = function(number)
{
    if ([number isKindOfClass:[CPDecimalNumber class]])
        return number;

    return [CPDecimalNumber decimalNumberWithString:number.toString()];
};

var OISViolation = function(object, key, message)
{
    var info = [CPMutableDictionary dictionaryWithObject:message forKey:CPLocalizedDescriptionKey];

    [info setObject:object forKey:CPValidationObjectErrorKey];

    if (key != nil)
        [info setObject:key forKey:CPValidationKeyErrorKey];

    return [CPError errorWithDomain:CPCocoaErrorDomain code:CPManagedObjectValidationError userInfo:info];
};

// Whether an attribute of this Core Data type can hold a property of this
// Edm type.
var OISCanHold = function(core, edm, schema)
{
    // Complex values and collections: a CPDictionary or a CPArray.
    if ([edm hasPrefix:@"Collection("] || [schema complexTypeNamed:edm])
        return core == CPTransformableAttributeType;

    if ([schema enumTypeNamed:edm])
    {
        return core == CPStringAttributeType || core == CPInteger16AttributeType ||
               core == CPInteger32AttributeType || core == CPInteger64AttributeType;
    }

    var integers = [CPInteger16AttributeType, CPInteger32AttributeType, CPInteger64AttributeType],
        holders = {
            "Edm.String": [CPStringAttributeType],
            "Edm.Boolean": [CPBooleanAttributeType],
            "Edm.Byte": integers,
            "Edm.SByte": integers,
            "Edm.Int16": integers,
            "Edm.Int32": [CPInteger32AttributeType, CPInteger64AttributeType],
            "Edm.Int64": [CPInteger64AttributeType],
            "Edm.Decimal": [CPDecimalAttributeType, CPDoubleAttributeType],
            "Edm.Double": [CPDoubleAttributeType, CPDecimalAttributeType],
            "Edm.Single": [CPFloatAttributeType, CPDoubleAttributeType, CPDecimalAttributeType],
            "Edm.DateTimeOffset": [CPDateAttributeType],
            "Edm.Date": [CPDateAttributeType],
            "Edm.TimeOfDay": [CPStringAttributeType],
            "Edm.Duration": [CPDoubleAttributeType],
            "Edm.Guid": [CPUUIDAttributeType, CPStringAttributeType],
            "Edm.Binary": [CPBinaryDataAttributeType]
        },
        allowed = Object.prototype.hasOwnProperty.call(holders, edm) ? holders[edm] : nil;

    return allowed ? allowed.indexOf(core) !== -1 : NO;
};

var OISJoinedSorted = function(names)
{
    return [[[names allObjects] sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","];
};

// OData.entitySet and OData.property overrides that are no OData
// identifier: the expression builders refuse them (ODataExpression.j), so
// each request naming one fails.
var OISAddNameProblems = function(entities, problems)
{
    for (var i = 0; i < entities.length; i++)
    {
        var entity = entities[i],
            set = [[entity userInfo] objectForKey:ODataUserInfoEntitySet];

        if ([set isKindOfClass:[CPString class]] && !ODataIsIdentifier(set))
            [problems addObject:[CPString stringWithFormat:@"%@: its %@ \"%@\" is no OData identifier", [entity name], ODataUserInfoEntitySet, set]];

        var properties = [[entity properties] sortedArrayUsingDescriptors:[[CPSortDescriptor sortDescriptorWithKey:@"name" ascending:YES]]];

        for (var j = 0; j < properties.length; j++)
        {
            var property = properties[j],
                name = [[property userInfo] objectForKey:ODataUserInfoProperty];

            if ([name isKindOfClass:[CPString class]] && !ODataIsIdentifier(name))
                [problems addObject:[CPString stringWithFormat:@"%@.%@: its %@ \"%@\" is no OData identifier", [entity name], [property name],
                                                               ODataUserInfoProperty, name]];
        }
    }
};

@implementation ODataPropertyMapper : CPObject
{
    int             _naming;
    // How values are written and read; see ODataValue.j.
    ODataValueCoder _values @accessors(property=values);
    // The root entities a service serves, by name (each with its
    // sub-entities); nil, the default: every one. A relationship to an entity
    // not served is no property of its entity: propertyForWireName: does not
    // find it.
    CPSet           _servedEntityNames;
    // The service's $metadata, when it could be read. With it the mapper finds
    // what the model leaves unsaid: an entity's type and entity set (Person
    // is in People), a key with no OData.key, a property's Edm type (an
    // Edm.Date on a Date attribute, an enumeration), a name whose case differs
    // from the attribute's. userInfo in the model always wins.
    ODataSchema     _schema;

    // Wire names, worked out once each (a read writes them for every row):
    // property -> its name, and entity -> its properties by name. What
    // names them (the naming, the schema, the served entities) setting
    // anew forgets them, and the entities' schema types with them.
    // PORT: each by the UID of the property or the entity, where ODataKit
    // has a map table by the object itself; and no lock, there being one
    // thread.
    Object          _wireNames;
    Object          _propertiesByWireName;
    // entity -> its type in the schema (CPNull: none), asked for every value
    // a read writes.
    Object          _entityTypes;
}

- (id)init
{
    self = [super init];

    if (!self)
        return nil;

    _naming = ODataPropertyNamingPascalCase;
    _values = [[ODataValueCoder alloc] init];
    [self forgetNames];

    return self;
}

- (void)forgetNames
{
    _wireNames = {};
    _propertiesByWireName = {};
    _entityTypes = {};
}

- (int)naming
{
    return _naming;
}

- (void)setNaming:(int)naming
{
    _naming = naming;
    [self forgetNames];
}

- (CPSet)servedEntityNames
{
    return _servedEntityNames;
}

- (void)setServedEntityNames:(CPSet)servedEntityNames
{
    _servedEntityNames = [servedEntityNames copy];
    [self forgetNames];
}

- (ODataSchema)schema
{
    return _schema;
}

- (void)setSchema:(ODataSchema)schema
{
    [self forgetNames];
    _schema = schema;
    [_values setSchema:schema];
    [_values setDeclaredTypeForAttribute:schema ? function(attribute)
    {
        return [self declaredTypeForAttribute:attribute];
    } : nil];
}

#pragma mark - Types and sets

// The entity type an entity stands for: userInfo[@"OData.type"] on the
// entity, else the schema's entity type of the entity's name.
- (ODataSchemaEntityType)entityTypeForEntity:(CPEntityDescription)entity
{
    if (![self schema] || !entity)
        return nil;

    var known = _entityTypes[[entity UID]];

    if (known != nil)
        return known == [CPNull null] ? nil : known;

    var type,
        declared = [[entity userInfo] objectForKey:ODataUserInfoType];

    if ([declared isKindOfClass:[CPString class]])
        type = [[self schema] entityTypeNamed:declared];
    else
        type = [[self schema] entityTypeWithSimpleName:[entity name] || @""];

    _entityTypes[[entity UID]] = type != nil ? type : [CPNull null];

    return type;
}

// Its qualified name, from the schema or from userInfo alone.
- (CPString)qualifiedTypeForEntity:(CPEntityDescription)entity
{
    var type = [self entityTypeForEntity:entity];

    if (type)
        return [type qualifiedName];

    var declared = [[entity userInfo] objectForKey:ODataUserInfoType];

    return [declared isKindOfClass:[CPString class]] ? declared : nil;
}

// A term's value for an attribute: its userInfo's, else the schema's.
- (id)annotation:(CPString)term userInfo:(CPString)key ofAttribute:(CPAttributeDescription)attribute
{
    var local = key ? [[attribute userInfo] objectForKey:key] : nil;

    if (local != nil)
        return local;

    var type = [self entityTypeForEntity:[attribute entity]];

    return type ? [[self schema] annotation:term forProperty:[self propertyForAttribute:attribute] ofEntityType:type] : nil;
}

// A transient attribute's OData.keyPath: the key path it is served as; nil
// for any other attribute.
- (CPString)keyPathOfAttribute:(CPAttributeDescription)attribute
{
    if (![attribute isTransient])
        return nil;

    var path = [[attribute userInfo] objectForKey:ODataUserInfoKeyPath];

    return [path isKindOfClass:[CPString class]] && [path length] ? path : nil;
}

// An attribute a client does not write: Core.Computed, or Core.Permissions
// Read (or None), in its userInfo or the schema's annotations of its
// property.
- (BOOL)attributeIsComputed:(CPAttributeDescription)attribute
{
    if ([self keyPathOfAttribute:attribute] != nil)
        return YES;

    var computed = [self annotation:@"Core.Computed" userInfo:ODataUserInfoComputed ofAttribute:attribute];

    if ([computed respondsToSelector:@selector(boolValue)] && [computed boolValue])
        return YES;

    var permissions = [self annotation:@"Core.Permissions" userInfo:ODataUserInfoPermissions ofAttribute:attribute];

    return !![permissions isEqual:@"Read"] || !![permissions isEqual:@"None"];
}

// Written when the entity is made, and not after: Core.Immutable.
- (BOOL)attributeIsImmutable:(CPAttributeDescription)attribute
{
    var immutable = [self annotation:@"Core.Immutable" userInfo:ODataUserInfoImmutable ofAttribute:attribute];

    return !!([immutable respondsToSelector:@selector(boolValue)] && [immutable boolValue]);
}

#pragma mark - Measures

// Measures: the attribute's unit (Measures.Unit, else UNECEUnit), its
// significant decimal places (Measures.Scale; nil for none said), and
// the ISO 4217 currency of an amount (Measures.ISOCurrency), read from
// the object when the currency is another of its properties.
- (CPString)unitOfAttribute:(CPAttributeDescription)attribute
{
    var unit = [self annotation:@"Measures.Unit" userInfo:ODataUserInfoUnit ofAttribute:attribute];

    if (unit == nil)
        unit = [self annotation:@"Measures.UNECEUnit" userInfo:nil ofAttribute:attribute];

    return [unit isKindOfClass:[CPString class]] ? unit : nil;
}

- (CPNumber)scaleOfAttribute:(CPAttributeDescription)attribute
{
    var scale = [self annotation:@"Measures.Scale" userInfo:ODataUserInfoScale ofAttribute:attribute];

    // Text that is no number is 0, as NSString's integerValue has it.
    if ([scale isKindOfClass:[CPString class]])
        scale = [scale integerValue] || 0;

    return [scale isKindOfClass:[CPNumber class]] ? scale : nil;
}

- (CPString)currencyOfAttribute:(CPAttributeDescription)attribute inObject:(CPManagedObject)object
{
    var currency = [self annotation:@"Measures.ISOCurrency" userInfo:ODataUserInfoISOCurrency ofAttribute:attribute],
        path = [currency isKindOfClass:[CPDictionary class]] ? [currency objectForKey:@"$Path"] : nil;

    // In userInfo, the name of the attribute that holds it; in $metadata, a path.
    if ([currency isKindOfClass:[CPString class]] && [[[attribute entity] attributesByName] objectForKey:currency])
        return [[object valueForKey:currency] description];

    if (path != nil)
    {
        var holder = [self propertyForWireName:path entity:[attribute entity]],
            value = holder ? [object valueForKey:[holder name]] : nil;

        return [value isKindOfClass:[CPString class]] ? value : nil;
    }

    return [currency isKindOfClass:[CPString class]] ? currency : nil;
}

#pragma mark - Validation beyond Core Data's

// The annotations of a property of an entity, or (property nil) of the
// entity type, by full term (Org.OData.Aggregation.V1.RecursiveHierarchy#Q),
// as JSON CSDL has their values: the schema's, else userInfo's
// (OData.annotations).
- (CPDictionary)annotationsOfProperty:(CPPropertyDescription)property entity:(CPEntityDescription)entity
{
    var type = [self entityTypeForEntity:entity],
        found = [CPMutableDictionary dictionary];

    if (type)
    {
        // The declaring type's own target, through the base types.
        for (var t = type; t; t = [t baseType] ? [[self schema] entityTypeNamed:[t baseType]] : nil)
        {
            var target = [t qualifiedName];

            if (property)
            {
                var wire = [property isKindOfClass:[CPAttributeDescription class]] ? [self propertyForAttribute:property]
                                                                                   : [self propertyForRelationship:property];

                target = [target stringByAppendingFormat:@"/%@", wire];
            }

            var annotations = [[self schema] annotationsForTarget:target],
                terms = [annotations allKeys];

            for (var i = 0; i < [terms count]; i++)
                if ([found objectForKey:terms[i]] == nil)
                    [found setObject:[annotations objectForKey:terms[i]] forKey:terms[i]];

            if (!property)
                break;
        }
    }

    if ([found count])
        return found;

    var local = (property || entity) ? [[(property ? property : entity) userInfo] objectForKey:ODataUserInfoAnnotations] : nil;

    if ([local isKindOfClass:[CPString class]])
    {
        try
        {
            local = OISObjectFromJSON(JSON.parse(local));
        }
        catch (exception)
        {
            local = nil;
        }
    }

    if (![local isKindOfClass:[CPDictionary class]])
        return found;

    var localTerms = [local allKeys],
        vocabularies = [@"Core", @"Validation", @"Capabilities", @"Aggregation"];

    for (var i = 0; i < localTerms.length; i++)
    {
        var term = localTerms[i],
            full = term;

        for (var j = 0; j < vocabularies.length; j++)
        {
            var vocabulary = vocabularies[j],
                prefix = [vocabulary stringByAppendingString:@"."];

            if ([term hasPrefix:prefix])
                full = [CPString stringWithFormat:@"Org.OData.%@.V1.%@", vocabulary, [term substringFromIndex:[prefix length]]];
        }

        [found setObject:[local objectForKey:term] forKey:full];
    }

    return found;
}

// A CSDL expression, as JSON CSDL writes it, as a CPExpression: a path
// from the entity, or a constant.
- (CPExpression)expressionForOperand:(id)operand entity:(CPEntityDescription)entity
{
    if ([operand isKindOfClass:[CPDictionary class]])
    {
        var path = [operand objectForKey:@"$Path"];

        if (path == nil)
            path = [operand objectForKey:@"$PropertyPath"];

        if (![path isKindOfClass:[CPString class]])
            return nil;

        var keys = [CPMutableArray array],
            current = entity,
            wires = [path componentsSeparatedByString:@"/"];

        for (var i = 0; i < wires.length; i++)
        {
            var wire = wires[i],
                found = nil,
                properties = [current properties];

            for (var j = 0; j < [properties count]; j++)
            {
                var property = properties[j],
                    name = [property isKindOfClass:[CPAttributeDescription class]] ? [self propertyForAttribute:property]
                                                                                   : [self propertyForRelationship:property];

                if ([name isEqualToString:wire])
                    found = property;
            }

            if (!found)
                return nil;

            [keys addObject:[found name]];
            current = [found isKindOfClass:[CPRelationshipDescription class]] ? [found destinationEntity] : nil;
        }

        return [CPExpression expressionForKeyPath:[keys componentsJoinedByString:@"."]];
    }

    if (operand == [CPNull null])
        return [CPExpression expressionForConstantValue:nil];

    if ([operand isKindOfClass:[CPString class]] || [operand isKindOfClass:[CPNumber class]])
        return [CPExpression expressionForConstantValue:operand];

    return nil;
}

// A condition as a predicate of an entity's objects; nil for an expression
// it cannot write.
- (CPPredicate)predicateForCondition:(id)condition entity:(CPEntityDescription)entity
{
    if ([condition isKindOfClass:[CPNumber class]])
        return [CPPredicate predicateWithValue:[condition boolValue]];

    if (![condition isKindOfClass:[CPDictionary class]])
        return nil;

    var comparisons = [[@"$Eq", CPEqualToPredicateOperatorType], [@"$Ne", CPNotEqualToPredicateOperatorType],
                       [@"$Gt", CPGreaterThanPredicateOperatorType], [@"$Ge", CPGreaterThanOrEqualToPredicateOperatorType],
                       [@"$Lt", CPLessThanPredicateOperatorType], [@"$Le", CPLessThanOrEqualToPredicateOperatorType]];

    for (var i = 0; i < comparisons.length; i++)
    {
        var operands = [condition objectForKey:comparisons[i][0]];

        if (![operands isKindOfClass:[CPArray class]])
            continue;

        if ([operands count] != 2)
            return nil;

        var left = [self expressionForOperand:operands[0] entity:entity],
            right = [self expressionForOperand:operands[1] entity:entity];

        if (!left || !right)
            return nil;

        return [CPComparisonPredicate predicateWithLeftExpression:left rightExpression:right modifier:CPDirectPredicateModifier
                                                             type:comparisons[i][1] options:0];
    }

    var junctions = [@"$And", @"$Or"];

    for (var i = 0; i < junctions.length; i++)
    {
        var op = junctions[i],
            operands = [condition objectForKey:op];

        if (![operands isKindOfClass:[CPArray class]])
            continue;

        var parts = [CPMutableArray array];

        for (var j = 0; j < [operands count]; j++)
        {
            var part = [self predicateForCondition:operands[j] entity:entity];

            if (!part)
                return nil;

            [parts addObject:part];
        }

        return [op isEqualToString:@"$And"] ? [CPCompoundPredicate andPredicateWithSubpredicates:parts]
                                            : [CPCompoundPredicate orPredicateWithSubpredicates:parts];
    }

    var negated = [condition objectForKey:@"$Not"];

    if ([negated isKindOfClass:[CPArray class]])
    {
        var inner = [negated count] == 1 ? [self predicateForCondition:negated[0] entity:entity] : nil;

        return inner ? [CPCompoundPredicate notPredicateWithSubpredicate:inner] : nil;
    }

    var branches = [condition objectForKey:@"$If"];

    if ([branches isKindOfClass:[CPArray class]])
    {
        if ([branches count] != 3)
            return nil;

        var test = [self predicateForCondition:branches[0] entity:entity],
            then = [self predicateForCondition:branches[1] entity:entity],
            otherwise = [self predicateForCondition:branches[2] entity:entity];

        if (!test || !then || !otherwise)
            return nil;

        return [CPCompoundPredicate orPredicateWithSubpredicates:[
            [CPCompoundPredicate andPredicateWithSubpredicates:[test, then]],
            [CPCompoundPredicate andPredicateWithSubpredicates:[[CPCompoundPredicate notPredicateWithSubpredicate:test], otherwise]]]];
    }

    var among = [condition objectForKey:@"$In"];

    if ([among isKindOfClass:[CPArray class]] && [among count] == 2 && [among[1] isKindOfClass:[CPArray class]])
    {
        var left = [self expressionForOperand:among[0] entity:entity];

        if (!left)
            return nil;

        return [CPComparisonPredicate predicateWithLeftExpression:left rightExpression:[CPExpression expressionForConstantValue:among[1]]
                                                         modifier:CPDirectPredicateModifier type:CPInPredicateOperatorType options:0];
    }

    var apply = [condition objectForKey:@"$Apply"];

    if ([apply isKindOfClass:[CPArray class]] && [[condition objectForKey:@"$Function"] isEqual:@"odata.matchesPattern"] && [apply count] == 2 &&
        [apply[1] isKindOfClass:[CPString class]])
    {
        var text = [self expressionForOperand:apply[0] entity:entity];

        if (!text)
            return nil;

        // ECMAScript's, found anywhere, as MATCHES reads it (a RegExp; see
        // OISMatchesPatternFindingECMAScript above).
        var anywhere = OISMatchesPatternFindingECMAScript(apply[1]);

        if (anywhere == nil)
            return nil;

        return [CPComparisonPredicate predicateWithLeftExpression:text rightExpression:[CPExpression expressionForConstantValue:anywhere]
                                                         modifier:CPDirectPredicateModifier type:CPMatchesPredicateOperatorType options:0];
    }

    return nil;
}

// Each Validation.Constraint (qualified or not) of these annotations that
// the object breaks.
- (CPError)constraintViolation:(CPDictionary)annotations object:(CPManagedObject)object key:(CPString)key
{
    var constraint = @"Org.OData.Validation.V1.Constraint",
        terms = [[annotations allKeys] sortedArrayUsingSelector:@selector(compare:)];

    for (var i = 0; i < [terms count]; i++)
    {
        var term = terms[i];

        if (![term isEqualToString:constraint] && ![term hasPrefix:[constraint stringByAppendingString:@"#"]])
            continue;

        var record = [annotations objectForKey:term];

        if (![record isKindOfClass:[CPDictionary class]])
            continue;

        var condition = [self predicateForCondition:[record objectForKey:@"Condition"] entity:[object entity]];

        if (!condition)
            continue;  // one it cannot read is the service's to check

        var holds = NO;

        try
        {
            holds = [condition evaluateWithObject:object];
        }
        catch (exception)
        {
            holds = NO;
        }

        if (!holds)
        {
            var message = [[record objectForKey:@"FailureMessage"] isKindOfClass:[CPString class]] ? [record objectForKey:@"FailureMessage"]
                : [CPString stringWithFormat:@"%@ breaks a constraint", key != nil ? key : [[object entity] name]];

            return OISViolation(object, key, message);
        }
    }

    return nil;
}

// What of the Validation vocabulary Core Data cannot hold an object
// breaks: Validation.MultipleOf of an attribute, Validation.Constraint of
// its entity type or a property (a condition, a CSDL expression over the
// entity's properties: Eq, Ne, Gt, Ge, Lt, Le, And, Or, Not, If, In, Path,
// Null, constants, and Apply of odata.matchesPattern; a property's only
// while it has a value). A
// CPManagedObjectValidationError naming the object, and the property, with
// the constraint's FailureMessage; nil when it breaks none. From the
// schema's annotations, else userInfo's (OData.annotations).
- (CPError)vocabularyViolationOfObject:(CPManagedObject)object
{
    var entity = [object entity],
        violation = [self constraintViolation:[self annotationsOfProperty:nil entity:entity] object:object key:nil];

    if (violation)
        return violation;

    var properties = [entity properties];

    for (var i = 0; i < [properties count]; i++)
    {
        var property = properties[i],
            annotations = [self annotationsOfProperty:property entity:entity];

        if (![annotations count])
            continue;

        if ([property isKindOfClass:[CPAttributeDescription class]])
        {
            var step = [annotations objectForKey:@"Org.OData.Validation.V1.MultipleOf"],
                value = [object valueForKey:[property name]];

            if ([step isKindOfClass:[CPNumber class]] && [value isKindOfClass:[CPNumber class]] && [step doubleValue] != 0)
            {
                var v = OISDecimalNumber(value),
                    m = OISDecimalNumber(step),
                    quotient = [v decimalNumberByDividingBy:m],
                    whole = [CPDecimalNumberHandler decimalNumberHandlerWithRoundingMode:CPRoundPlain scale:0 raiseOnExactness:NO
                                                                         raiseOnOverflow:NO raiseOnUnderflow:NO raiseOnDivideByZero:NO];

                if ([[quotient decimalNumberByRoundingAccordingToBehavior:whole] compare:quotient] != CPOrderedSame)
                {
                    var wire = [self propertyForAttribute:property];

                    return OISViolation(object, [property name], [CPString stringWithFormat:@"%@ is a multiple of %@", wire, step]);
                }
            }
        }

        // A property's constraint is of its value: none while it has none (as
        // Core Data's own validation of a property; Nullable says whether it
        // may have none).
        if ([object valueForKey:[property name]] == nil)
            continue;

        violation = [self constraintViolation:annotations object:object key:[property name]];

        if (violation)
            return violation;
    }

    return nil;
}

- (CPString)entitySetForEntity:(CPEntityDescription)entity
{
    var override = [[entity userInfo] objectForKey:ODataUserInfoEntitySet];

    if ([override isKindOfClass:[CPString class]])
        return ODataSchemaSpelling(override, [[self schema] entitySets]);

    var type = [self entityTypeForEntity:entity],
        set = type ? [[self schema] entitySetForEntityType:type] : nil;

    if (set != nil)
        return set;

    // A sub-entity lives in its super-entity's set.
    if ([entity superentity])
        return [self entitySetForEntity:[entity superentity]];

    var name = [entity name] || @"Entity";

    if ([name hasSuffix:@"s"])
        return name;

    if ([name hasSuffix:@"y"] && [name length] > 1)
        return [[name substringToIndex:[name length] - 1] stringByAppendingString:@"ies"];

    return [name stringByAppendingString:@"s"];
}

// Whether a new object of this entity is a derived type in its set, and so
// needs @odata.type in the POST body.
- (BOOL)entityIsDerivedInItsSet:(CPEntityDescription)entity
{
    var qualified = [self qualifiedTypeForEntity:entity];

    if (qualified == nil)
        return NO;

    var setType = [[[self schema] entitySets] objectForKey:[self entitySetForEntity:entity]];

    if (setType != nil)
        return ![setType isEqualToString:qualified];

    // No schema: a sub-entity that names its type is derived.
    return [entity superentity] != nil;
}

// The path an entity's rows are read from: its entity set, followed by a
// type cast (People/NS.Employee) when the entity is a derived type in a
// set of its base type (Part 2 section 4.11).
- (CPString)collectionPathForEntity:(CPEntityDescription)entity
{
    var set = [self entitySetForEntity:entity];

    if (![self entityIsDerivedInItsSet:entity])
        return set;

    return [CPString stringWithFormat:@"%@/%@", set, [self qualifiedTypeForEntity:entity]];
}

// The entity, or one of its sub-entities, for an entity type named in a
// row's @odata.type.
- (CPEntityDescription)entity:(CPEntityDescription)entity forTypeName:(CPString)typeName
{
    if (![typeName isKindOfClass:[CPString class]] || ![typeName length])
        return entity;

    var name = ODataTypeNameFromControlInformation(typeName);

    if ([self schema])
        name = [[self schema] qualifiedName:name];

    var queue = [CPMutableArray arrayWithObject:entity];

    while ([queue count])
    {
        var candidate = [queue firstObject];

        [queue removeObjectAtIndex:0];

        if ([[self qualifiedTypeForEntity:candidate] isEqualToString:name])
            return candidate;

        [queue addObjectsFromArray:[candidate subentities]];
    }

    return entity;
}

#pragma mark - Names

// The schema's name for a property when it differs from ours only in case
// (Id against ID): a name made from the attribute's is a guess.
- (CPString)schemaName:(CPString)guess inEntity:(CPEntityDescription)entity navigation:(BOOL)navigation
{
    var type = [self entityTypeForEntity:entity];

    if (!type)
        return guess;

    var exists = navigation ? [[self schema] navigationProperty:guess ofEntityType:type] != nil
                            : [[self schema] property:guess ofEntityType:type] != nil;

    if (exists)
        return guess;

    for (var t = type; t; t = [t baseType] ? [[self schema] entityTypeNamed:[t baseType]] : nil)
    {
        var names = navigation ? [[t declaredNavigationProperties] allKeys] : [[t declaredProperties] allKeys];

        for (var i = 0; i < [names count]; i++)
            if ([names[i] caseInsensitiveCompare:guess] == CPOrderedSame)
                return names[i];
    }

    return guess;
}

// A property's wire name, worked out the first time it is asked for.
- (CPString)nameOf:(CPPropertyDescription)property navigation:(BOOL)navigation
{
    if (!property)
        return nil;

    var name = _wireNames[[property UID]];

    if (name != nil)
        return name;

    var override = [[property userInfo] objectForKey:ODataUserInfoProperty];

    name = [self schemaName:[override isKindOfClass:[CPString class]] ? override : [self wireName:[property name]] inEntity:[property entity]
                 navigation:navigation];

    if (name != nil)
        _wireNames[[property UID]] = name;

    return name;
}

- (CPString)propertyForAttribute:(CPAttributeDescription)attribute
{
    return [self nameOf:attribute navigation:NO];
}

- (CPString)propertyForRelationship:(CPRelationshipDescription)relationship
{
    return [self nameOf:relationship navigation:YES];
}

- (BOOL)attributeHoldsDynamicProperties:(CPAttributeDescription)attribute
{
    var flag = [[attribute userInfo] objectForKey:ODataUserInfoDynamicProperties];

    return flag === @"YES" || flag === YES;
}

// The property bag of an open type's entity (OData.dynamicProperties), its
// own or inherited; nil for none.
- (CPAttributeDescription)dynamicPropertiesAttributeOfEntity:(CPEntityDescription)entity
{
    var attributes = [[entity attributesByName] allValues];

    for (var i = 0; i < [attributes count]; i++)
        if ([self attributeHoldsDynamicProperties:attributes[i]])
            return attributes[i];

    return nil;
}

// Whether the relationship leads to an entity that is served.
- (BOOL)servesRelationship:(CPRelationshipDescription)relationship
{
    if (![self servedEntityNames])
        return YES;

    var root = [relationship destinationEntity];

    while ([root superentity])
        root = [root superentity];

    return !!root && [[self servedEntityNames] containsObject:[root name]];
}

// Whether the property is served: not OData.served NO, and a relationship
// to an entity that is served.
- (BOOL)servesProperty:(CPPropertyDescription)property
{
    // A model's userInfo holds strings: NO, false or 0.
    var served = [[property userInfo] objectForKey:ODataUserInfoServed];

    if ([served respondsToSelector:@selector(boolValue)] && ![served boolValue])
        return NO;

    if ([property isKindOfClass:[CPRelationshipDescription class]])
        return [self servesRelationship:property];

    return YES;
}

// The other way: the attribute or relationship of an entity (its own or
// inherited) that a service calls this; nil when there is none.
- (CPPropertyDescription)propertyForWireName:(CPString)name entity:(CPEntityDescription)entity
{
    if (!entity || name == nil)
        return nil;

    var byName = _propertiesByWireName[[entity UID]];

    if (!byName)
    {
        // The first served property of a name, as the scan in order found it.
        var built = [CPMutableDictionary dictionary],
            properties = [entity properties];

        for (var i = 0; i < [properties count]; i++)
        {
            var property = properties[i],
                wire = nil;

            if (![self servesProperty:property])
                continue;

            if ([property isKindOfClass:[CPAttributeDescription class]])
            {
                if ([self attributeHoldsDynamicProperties:property])
                    continue;

                wire = [self propertyForAttribute:property];
            }
            else if ([property isKindOfClass:[CPRelationshipDescription class]])
                wire = [self propertyForRelationship:property];

            if (wire != nil && ![built objectForKey:wire])
                [built setObject:property forKey:wire];
        }

        byName = built;
        _propertiesByWireName[[entity UID]] = byName;
    }

    return [byName objectForKey:name];
}

// The Edm type the schema declares for an attribute, qualified; nil
// without a schema or without the property.
- (CPString)declaredTypeForAttribute:(CPAttributeDescription)attribute
{
    var type = [self entityTypeForEntity:[attribute entity]];

    if (!type)
        return nil;

    return [[[self schema] property:[self propertyForAttribute:attribute] ofEntityType:type] type];
}

#pragma mark - Keys

- (CPArray)keyAttributesForEntity:(CPEntityDescription)entity
{
    var flagged = [CPMutableArray array],
        attributes = [[entity attributesByName] allValues];

    for (var i = 0; i < [attributes count]; i++)
    {
        var attr = attributes[i],
            flag = [[attr userInfo] objectForKey:ODataUserInfoKey];

        if (flag === @"YES" || flag === YES)
            [flagged addObject:attr];
    }

    if ([flagged count])
        return flagged;

    // The schema's key, where every part of it is an attribute.
    var type = [self entityTypeForEntity:entity],
        schemaKey = type ? [[self schema] keyOfEntityType:type] : [];

    if ([schemaKey count])
    {
        var found = [CPMutableArray array];

        for (var i = 0; i < [schemaKey count]; i++)
        {
            for (var j = 0; j < [attributes count]; j++)
            {
                if ([[self propertyForAttribute:attributes[j]] isEqualToString:schemaKey[i]])
                {
                    [found addObject:attributes[j]];
                    break;
                }
            }
        }

        if ([found count] == [schemaKey count])
            return found;
    }

    var candidates = [@"id", @"ID", @"Id", [CPString stringWithFormat:@"%@ID", [entity name] || @""]];

    for (var i = 0; i < candidates.length; i++)
    {
        var attr = [[entity attributesByName] objectForKey:candidates[i]];

        if (attr)
            return [attr];
    }

    return [];
}

// A Core Data key path as an OData property path: each step by its wire
// name, through relationships, joined with '/' (Part 2 section 5.1.1.15).
// A key path that goes on past an attribute holding a complex value
// (address.city) goes on into its members: Address/City.
- (CPString)propertyPathForKeyPath:(CPString)keyPath entity:(CPEntityDescription)entity
{
    return [self propertyPathForKeyPath:keyPath entity:entity memberType:nil];
}

// The same, with the type the path ends at, when it ends in a complex
// value's member (qualified; nil otherwise).
- (CPString)propertyPathForKeyPath:(CPString)keyPath entity:(CPEntityDescription)entity memberType:(@ref)memberType
{
    if (memberType)
        @deref(memberType) = nil;

    var current = entity,
        mapped = [CPMutableArray array],
        parts = [keyPath componentsSeparatedByString:@"."];

    for (var i = 0; i < [parts count]; i++)
    {
        var part = parts[i],
            attr = [[current attributesByName] objectForKey:part],
            rel = attr ? nil : [[current relationshipsByName] objectForKey:part];

        if (attr && [self attributeHoldsDynamicProperties:attr])
        {
            // A dynamic property: by its own name, and on into its members.
            [mapped addObjectsFromArray:[parts subarrayWithRange:CPMakeRange(i + 1, [parts count] - i - 1)]];
            break;
        }

        if (attr)
        {
            [mapped addObject:[self propertyForAttribute:attr]];

            if (i + 1 < [parts count])
            {
                var members = [parts subarrayWithRange:CPMakeRange(i + 1, [parts count] - i - 1)];

                [mapped addObject:[self memberPath:members ofType:[[self values] typeNameOfAttribute:attr] memberType:memberType]];
                break;
            }

            current = nil;
        }
        else if (rel)
        {
            [mapped addObject:[self propertyForRelationship:rel]];
            current = [rel destinationEntity];
        }
        else
        {
            [mapped addObject:[self wireName:part]];
            current = nil;
        }
    }

    return [mapped componentsJoinedByString:@"/"];
}

// Members of a value of this type (a complex type, or a collection of
// one): each by the schema's name for it, which may differ in case from
// the one given, joined with '/'; the last one's type through memberType.
- (CPString)memberPath:(CPArray)members ofType:(CPString)typeName memberType:(@ref)memberType
{
    var mapped = [CPMutableArray array],
        type = typeName;

    for (var i = 0; i < [members count]; i++)
    {
        var member = members[i];

        if ([type hasPrefix:@"Collection("] && [type hasSuffix:@")"])
            type = [type substringWithRange:CPMakeRange(11, [type length] - 12)];

        var complex = [[self schema] complexTypeNamed:type],
            property = complex ? [[self schema] property:member ofComplexType:complex] : nil;

        if (complex && !property)
        {
            var all = [[self schema] propertiesOfComplexType:complex],
                names = [all allKeys];

            for (var j = 0; j < [names count]; j++)
                if ([names[j] caseInsensitiveCompare:member] == CPOrderedSame)
                    property = [all objectForKey:names[j]];
        }

        [mapped addObject:property ? [property name] : [self wireName:member]];
        type = property ? [property type] : nil;
    }

    if (memberType)
        @deref(memberType) = type;

    return [mapped componentsJoinedByString:@"/"];
}

- (CPString)wireName:(CPString)coreDataName
{
    if ([self naming] == ODataPropertyNamingAsIs || ![coreDataName length])
        return coreDataName;

    var first = [[coreDataName substringToIndex:1] uppercaseString];

    return [first stringByAppendingString:[coreDataName substringFromIndex:1]];
}

#pragma mark - Checking a model

// (OISCanHold, OISJoinedSorted and OISAddNameProblems, which ODataKit has
// here, are above the class: a function is not declared inside one.)

// What does not match between a model and the schema, one sentence each:
// an entity with no entity type or entity set, an attribute or
// relationship with no property, a type that cannot hold the other, a key
// that differs. Without a schema, and before those: an OData.entitySet or
// OData.property override that is no OData identifier (ODataIsIdentifier),
// which no request can name.
- (CPArray)problemsWithModel:(CPManagedObjectModel)model
{
    return [self problemsWithModel:model configuration:nil];
}

// The same, of a configuration's entities only (nil: all of them), and of
// their relationships within it: a store that holds one configuration
// answers for its entities, the rest being another store's, or the
// application's own.
- (CPArray)problemsWithModel:(CPManagedObjectModel)model configuration:(CPString)configuration
{
    var problems = [CPMutableArray array],
        all = configuration != nil ? ([model entitiesForConfiguration:configuration] || []) : [model entities],
        checked = [CPSet setWithArray:all],
        entities = [all sortedArrayUsingFunction:function(a, b)
        {
            return [[a name] compare:[b name]];
        }];

    OISAddNameProblems(entities, problems);

    if (![self schema])
        return problems;

    for (var e = 0; e < [entities count]; e++)
    {
        var entity = entities[e],
            type = [self entityTypeForEntity:entity];

        if (!type)
        {
            [problems addObject:[CPString stringWithFormat:@"%@: no entity type %@ in $metadata", [entity name],
                                                           [self qualifiedTypeForEntity:entity] || [entity name]]];
            continue;
        }

        var set = [self entitySetForEntity:entity],
            setType = [[self schema] entityTypeNamed:[[[self schema] entitySets] objectForKey:set] || @""];

        if (!setType)
        {
            // A contained entity has no set; its container's navigation reaches it.
            if (![[self schema] entityTypeIsContained:type])
                [problems addObject:[CPString stringWithFormat:@"%@: no entity set %@", [entity name], set]];
        }
        else if (![[self schema] entityType:type isOrDerivesFrom:setType])
        {
            [problems addObject:[CPString stringWithFormat:@"%@: entity set %@ holds %@, not %@", [entity name], set,
                                                           [setType qualifiedName], [type qualifiedName]]];
        }

        // What a sub-entity inherits is checked where it is declared.
        var parent = [entity superentity],
            attributeNames = [[[entity attributesByName] allKeys] sortedArrayUsingSelector:@selector(compare:)];

        for (var i = 0; i < [attributeNames count]; i++)
        {
            var name = attributeNames[i],
                attr = [[entity attributesByName] objectForKey:name];

            if (([attr isTransient] && [self keyPathOfAttribute:attr] == nil) || [[parent attributesByName] objectForKey:name] || ![self servesProperty:attr])
                continue;

            if ([self attributeHoldsDynamicProperties:attr])
            {
                if (![[self schema] entityTypeIsOpen:type])
                    [problems addObject:[CPString stringWithFormat:@"%@.%@: dynamic properties, but %@ is not an open type", [entity name], name, [type qualifiedName]]];

                continue;
            }

            var wire = [self propertyForAttribute:attr],
                property = [[self schema] property:wire ofEntityType:type];

            if (!property)
            {
                [problems addObject:[CPString stringWithFormat:@"%@.%@: no property %@ in %@", [entity name], name, wire, [type qualifiedName]]];
            }
            else if (![[[attr userInfo] objectForKey:ODataUserInfoType] isKindOfClass:[CPString class]] &&
                     !OISCanHold([attr attributeType], [property type], [self schema]))
            {
                [problems addObject:[CPString stringWithFormat:@"%@.%@: %@ is %@, which this attribute cannot hold",
                                                               [entity name], name, wire, [property type]]];
            }
        }

        var ours = [CPMutableSet set],
            keyAttributes = [self keyAttributesForEntity:entity];

        for (var i = 0; i < [keyAttributes count]; i++)
            [ours addObject:[self propertyForAttribute:keyAttributes[i]]];

        var theirs = [CPSet setWithArray:[[self schema] keyOfEntityType:type]];

        if ([theirs count] && ![ours isEqualToSet:theirs])
        {
            [problems addObject:[CPString stringWithFormat:@"%@: key %@, but %@ is keyed by %@", [entity name],
                                                           OISJoinedSorted(ours), [type qualifiedName], OISJoinedSorted(theirs)]];
        }

        var relationshipNames = [[[entity relationshipsByName] allKeys] sortedArrayUsingSelector:@selector(compare:)];

        for (var i = 0; i < [relationshipNames count]; i++)
        {
            var name = relationshipNames[i],
                rel = [[entity relationshipsByName] objectForKey:name];

            if ([[parent relationshipsByName] objectForKey:name] || ![self servesProperty:rel])
                continue;

            // One out of the configuration leads to what the service does not serve.
            if (configuration != nil && ![checked containsObject:[rel destinationEntity]])
                continue;

            var wire = [self propertyForRelationship:rel],
                navigation = [[self schema] navigationProperty:wire ofEntityType:type];

            if (!navigation)
            {
                [problems addObject:[CPString stringWithFormat:@"%@.%@: no navigation property %@ in %@", [entity name], name, wire, [type qualifiedName]]];
            }
            else if (!![navigation isCollection] != !![rel isToMany])
            {
                [problems addObject:[CPString stringWithFormat:@"%@.%@: %@ is %@, the relationship %@", [entity name], name, wire,
                                                               [navigation isCollection] ? @"a collection" : @"single-valued",
                                                               [rel isToMany] ? @"to-many" : @"to-one"]];
            }
        }
    }

    return problems;
}

@end
