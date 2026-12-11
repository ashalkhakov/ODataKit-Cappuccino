/*
 * ODataPropertyMapperTest.j
 * ODataKit for Cappuccino
 *
 * This port's own: ODataKit has no test file for the mapper alone (its
 * tests of the query builder, the predicate translator, the model builder
 * and the schema use it). What a model alone decides, with no schema: the
 * expected values are read from ODataKit's
 * Source/ODataKit/ODataPropertyMapper.m and from those tests
 * (ODataModelBuilderTests.m's testWireNamesFollowTheMappersSettings is
 * translated here as it is).
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>
@import <CoreData/CoreData.j>
@import <ODataKit/ODataPropertyMapper.j>

var OISAttribute = function(name, type, userInfo)
{
    var attribute = [[CPAttributeDescription alloc] init];

    [attribute setName:name];
    [attribute setAttributeType:type];

    if (userInfo)
        [attribute setUserInfo:userInfo];

    return attribute;
};

var OISEntity = function(name, properties, userInfo)
{
    var entity = [[CPEntityDescription alloc] init];

    [entity setName:name];
    [entity setProperties:properties];

    if (userInfo)
        [entity setUserInfo:userInfo];

    return entity;
};

var OISNames = function(properties)
{
    var names = [];

    for (var i = 0; i < [properties count]; i++)
        names.push([properties[i] name]);

    return names;
};

@implementation ODataPropertyMapperTest : OJTestCase
{
    CPManagedObjectModel _model;
    ODataPropertyMapper  _mapper;
}

- (void)setUp
{
    _model = [[CPManagedObjectModel alloc] initWithContentsOfURL:[CPURL URLWithString:@"file://" + encodeURI(process.cwd()) + @"/Tests/Fixtures/Catalog.momd"]];
    _mapper = [[ODataPropertyMapper alloc] init];
}

- (CPEntityDescription)entity:(CPString)name
{
    return [[_model entitiesByName] objectForKey:name];
}

- (CPAttributeDescription)attribute:(CPString)name of:(CPString)entity
{
    return [[[self entity:entity] attributesByName] objectForKey:name];
}

- (CPRelationshipDescription)relationship:(CPString)name of:(CPString)entity
{
    return [[[self entity:entity] relationshipsByName] objectForKey:name];
}

#pragma mark - What a new mapper is

- (void)testANewMapperNamesInPascalCaseAndHasItsValues
{
    [self assert:ODataPropertyNamingPascalCase equals:[_mapper naming]];
    [self assertNotNull:[_mapper values]];
    [self assertTrue:[[_mapper values] isKindOfClass:[ODataValueCoder class]]];
    [self assertNull:[_mapper schema]];
    [self assertNull:[_mapper servedEntityNames]];
}

- (void)testTheUserInfoKeys
{
    [self assert:@"OData.entitySet" equals:ODataUserInfoEntitySet];
    [self assert:@"OData.property" equals:ODataUserInfoProperty];
    [self assert:@"OData.key" equals:ODataUserInfoKey];
    [self assert:@"OData.description" equals:ODataUserInfoDescription];
    [self assert:@"OData.longDescription" equals:ODataUserInfoLongDescription];
    [self assert:@"OData.computed" equals:ODataUserInfoComputed];
    [self assert:@"OData.keyPath" equals:ODataUserInfoKeyPath];
    [self assert:@"OData.immutable" equals:ODataUserInfoImmutable];
    [self assert:@"OData.permissions" equals:ODataUserInfoPermissions];
    [self assert:@"OData.unit" equals:ODataUserInfoUnit];
    [self assert:@"OData.isoCurrency" equals:ODataUserInfoISOCurrency];
    [self assert:@"OData.scale" equals:ODataUserInfoScale];
    [self assert:@"OData.annotations" equals:ODataUserInfoAnnotations];
    [self assert:@"OData.periodStart" equals:ODataUserInfoPeriodStart];
    [self assert:@"OData.periodEnd" equals:ODataUserInfoPeriodEnd];
    [self assert:@"OData.objectKey" equals:ODataUserInfoObjectKey];
    [self assert:@"OData.closedClosedPeriods" equals:ODataUserInfoClosedClosedPeriods];
    [self assert:@"OData.dynamicProperties" equals:ODataUserInfoDynamicProperties];
    [self assert:@"OData.served" equals:ODataUserInfoServed];
    [self assert:0 equals:ODataPropertyNamingAsIs];
    [self assert:1 equals:ODataPropertyNamingPascalCase];
}

#pragma mark - Entity sets

- (void)testAnEntitySetIsTheModelsOverride
{
    [self assert:@"Products" equals:[_mapper entitySetForEntity:[self entity:@"Product"]]];
    [self assert:@"Categories" equals:[_mapper entitySetForEntity:[self entity:@"Category"]]];
    [self assert:@"Suppliers" equals:[_mapper entitySetForEntity:[self entity:@"Supplier"]]];
    [self assert:@"Stocks" equals:[_mapper entitySetForEntity:[self entity:@"Stock"]]];
    [self assert:@"Locations" equals:[_mapper entitySetForEntity:[self entity:@"Location"]]];
}

- (void)testAnEntitySetWithNoOverrideIsThePluralOfTheName
{
    [self assert:@"Persons" equals:[_mapper entitySetForEntity:OISEntity(@"Person", [], nil)]];
    [self assert:@"Categories" equals:[_mapper entitySetForEntity:OISEntity(@"Category", [], nil)]];
    [self assert:@"News" equals:[_mapper entitySetForEntity:OISEntity(@"News", [], nil)] message:@"one that ends in s is its own"];
    [self assert:@"ys" equals:[_mapper entitySetForEntity:OISEntity(@"y", [], nil)] message:@"y alone has no stem"];
    [self assert:@"People" equals:[_mapper entitySetForEntity:OISEntity(@"Person", [], @{ @"OData.entitySet": @"People" })]];
}

- (void)testASubentityLivesInItsSuperentitysSet
{
    var employee = OISEntity(@"Employee", [], nil),
        manager = OISEntity(@"Manager", [], nil),
        person = OISEntity(@"Person", [], @{ @"OData.entitySet": @"People" });

    [employee setSubentities:[manager]];
    [person setSubentities:[employee]];

    [self assert:@"People" equals:[_mapper entitySetForEntity:employee]];
    [self assert:@"People" equals:[_mapper entitySetForEntity:manager]];
}

- (void)testTheCollectionPathIsTheEntitySetWithNoTypeSaid
{
    [self assertNull:[_mapper entityTypeForEntity:[self entity:@"Product"]] message:@"no schema"];
    [self assertNull:[_mapper qualifiedTypeForEntity:[self entity:@"Product"]]];
    [self assertFalse:[_mapper entityIsDerivedInItsSet:[self entity:@"Product"]]];
    [self assert:@"Products" equals:[_mapper collectionPathForEntity:[self entity:@"Product"]]];
    [self assert:@"Stocks" equals:[_mapper collectionPathForEntity:[self entity:@"Stock"]]];
}

- (void)testASubentityThatNamesItsTypeIsReadThroughACast
{
    var employee = OISEntity(@"Employee", [], @{ @"OData.type": @"NS.Employee" }),
        guest = OISEntity(@"Guest", [], nil),
        person = OISEntity(@"Person", [], @{ @"OData.entitySet": @"People", @"OData.type": @"NS.Person" });

    [person setSubentities:[employee, guest]];

    [self assert:@"NS.Person" equals:[_mapper qualifiedTypeForEntity:person]];
    [self assertFalse:[_mapper entityIsDerivedInItsSet:person] message:@"a root is of its set's type"];
    [self assert:@"People" equals:[_mapper collectionPathForEntity:person]];

    [self assertTrue:[_mapper entityIsDerivedInItsSet:employee]];
    [self assert:@"People/NS.Employee" equals:[_mapper collectionPathForEntity:employee]];

    [self assertFalse:[_mapper entityIsDerivedInItsSet:guest] message:@"one that names no type"];
    [self assert:@"People" equals:[_mapper collectionPathForEntity:guest]];
}

- (void)testAnEntityForATypeNameIsItOrASubentity
{
    var manager = OISEntity(@"Manager", [], @{ @"OData.type": @"NS.Manager" }),
        employee = OISEntity(@"Employee", [], @{ @"OData.type": @"NS.Employee" }),
        person = OISEntity(@"Person", [], @{ @"OData.type": @"NS.Person" });

    [employee setSubentities:[manager]];
    [person setSubentities:[employee]];

    [self assert:person same:[_mapper entity:person forTypeName:nil]];
    [self assert:person same:[_mapper entity:person forTypeName:@""]];
    [self assert:person same:[_mapper entity:person forTypeName:@"#NS.Person"]];
    [self assert:employee same:[_mapper entity:person forTypeName:@"#NS.Employee"]];
    [self assert:manager same:[_mapper entity:person forTypeName:@"NS.Manager"] message:@"4.01 writes no #"];
    [self assert:manager same:[_mapper entity:person forTypeName:@"http://host/service/$metadata#NS.Manager"]];
    [self assert:person same:[_mapper entity:person forTypeName:@"#NS.Stranger"] message:@"one it does not know"];
    [self assert:employee same:[_mapper entity:employee forTypeName:@"#NS.Person"] message:@"only downwards"];
}

#pragma mark - Wire names

- (void)testAnAttributesWireNameIsItsOverrideElseItsNameInPascalCase
{
    [self assert:@"ProductID" equals:[_mapper propertyForAttribute:[self attribute:@"id" of:@"Product"]]];
    [self assert:@"ProductName" equals:[_mapper propertyForAttribute:[self attribute:@"name" of:@"Product"]]];
    [self assert:@"QuantityPerUnit" equals:[_mapper propertyForAttribute:[self attribute:@"quantityPerUnit" of:@"Product"]]];
    [self assert:@"UnitPrice" equals:[_mapper propertyForAttribute:[self attribute:@"unitPrice" of:@"Product"]]];
    [self assert:@"Discontinued" equals:[_mapper propertyForAttribute:[self attribute:@"discontinued" of:@"Product"]]];
    [self assert:@"CategoryName" equals:[_mapper propertyForAttribute:[self attribute:@"name" of:@"Category"]]];
    [self assert:@"CompanyName" equals:[_mapper propertyForAttribute:[self attribute:@"companyName" of:@"Supplier"]]];
    [self assert:@"Quantity" equals:[_mapper propertyForAttribute:[self attribute:@"quantity" of:@"Stock"]]];
    [self assert:@"LocationID" equals:[_mapper propertyForAttribute:[self attribute:@"id" of:@"Location"]]];
    [self assertNull:[_mapper propertyForAttribute:nil]];
}

- (void)testARelationshipsWireNameIsItsNameInPascalCase
{
    [self assert:@"Category" equals:[_mapper propertyForRelationship:[self relationship:@"category" of:@"Product"]]];
    [self assert:@"Suppliers" equals:[_mapper propertyForRelationship:[self relationship:@"suppliers" of:@"Product"]]];
    [self assert:@"Stocks" equals:[_mapper propertyForRelationship:[self relationship:@"stocks" of:@"Product"]]];
    [self assert:@"Products" equals:[_mapper propertyForRelationship:[self relationship:@"products" of:@"Category"]]];
    [self assert:@"Location" equals:[_mapper propertyForRelationship:[self relationship:@"location" of:@"Stock"]]];
    [self assertNull:[_mapper propertyForRelationship:nil]];
}

- (void)testNamedAsTheyAreOnlyOverridesDiffer
{
    [_mapper setNaming:ODataPropertyNamingAsIs];

    [self assert:@"ProductID" equals:[_mapper propertyForAttribute:[self attribute:@"id" of:@"Product"]]];
    [self assert:@"ProductName" equals:[_mapper propertyForAttribute:[self attribute:@"name" of:@"Product"]]];
    [self assert:@"quantityPerUnit" equals:[_mapper propertyForAttribute:[self attribute:@"quantityPerUnit" of:@"Product"]]];
    [self assert:@"unitPrice" equals:[_mapper propertyForAttribute:[self attribute:@"unitPrice" of:@"Product"]]];
    [self assert:@"companyName" equals:[_mapper propertyForAttribute:[self attribute:@"companyName" of:@"Supplier"]]];
    [self assert:@"category" equals:[_mapper propertyForRelationship:[self relationship:@"category" of:@"Product"]]];
    [self assert:@"suppliers" equals:[_mapper propertyForRelationship:[self relationship:@"suppliers" of:@"Product"]]];
    [self assert:@"Products" equals:[_mapper entitySetForEntity:[self entity:@"Product"]] message:@"a set is not a property"];
}

- (void)testAWireNameOfAName
{
    [self assert:@"UnitPrice" equals:[_mapper wireName:@"unitPrice"]];
    [self assert:@"URL" equals:[_mapper wireName:@"uRL"]];
    [self assert:@"A" equals:[_mapper wireName:@"a"]];
    [self assert:@"" equals:[_mapper wireName:@""]];
    [self assertNull:[_mapper wireName:nil]];

    [_mapper setNaming:ODataPropertyNamingAsIs];
    [self assert:@"unitPrice" equals:[_mapper wireName:@"unitPrice"]];
}

// ODataModelBuilderTests.m's: the mapper keeps the wire names it worked
// out (a read asks for them for every row); what names them, set again,
// renames them.
- (void)testWireNamesFollowTheMappersSettings
{
    var product = [[CPEntityDescription alloc] init],
        category = [[CPEntityDescription alloc] init];

    [product setName:@"Product"];
    [category setName:@"Category"];

    var price = [[CPAttributeDescription alloc] init];

    [price setName:@"unitPrice"];
    [price setAttributeType:CPDoubleAttributeType];

    var kind = [[CPRelationshipDescription alloc] init];

    [kind setName:@"category"];
    [kind setDestinationEntity:category];
    [kind setMaxCount:1];
    [product setProperties:[price, kind]];

    var mapper = [[ODataPropertyMapper alloc] init];

    [self assert:@"UnitPrice" equals:[mapper propertyForAttribute:price]];
    [self assert:price same:[mapper propertyForWireName:@"UnitPrice" entity:product]];
    [self assert:kind same:[mapper propertyForWireName:@"Category" entity:product]];

    [mapper setNaming:ODataPropertyNamingAsIs];
    [self assert:@"unitPrice" equals:[mapper propertyForAttribute:price] message:@"renamed"];
    [self assertNull:[mapper propertyForWireName:@"UnitPrice" entity:product]];
    [self assert:price same:[mapper propertyForWireName:@"unitPrice" entity:product]];

    [mapper setServedEntityNames:[CPSet setWithObject:@"Product"]];
    [self assertNull:[mapper propertyForWireName:@"category" entity:product] message:@"to an entity not served: no navigation"];
    [self assert:price same:[mapper propertyForWireName:@"unitPrice" entity:product]];
}

#pragma mark - The other way

- (void)testAPropertyIsFoundByItsWireName
{
    var product = [self entity:@"Product"];

    [self assert:[self attribute:@"id" of:@"Product"] same:[_mapper propertyForWireName:@"ProductID" entity:product]];
    [self assert:[self attribute:@"name" of:@"Product"] same:[_mapper propertyForWireName:@"ProductName" entity:product]];
    [self assert:[self attribute:@"unitPrice" of:@"Product"] same:[_mapper propertyForWireName:@"UnitPrice" entity:product]];
    [self assert:[self relationship:@"category" of:@"Product"] same:[_mapper propertyForWireName:@"Category" entity:product]];
    [self assert:[self relationship:@"stocks" of:@"Product"] same:[_mapper propertyForWireName:@"Stocks" entity:product]];

    [self assertNull:[_mapper propertyForWireName:@"name" entity:product] message:@"its Core Data name is not its wire name"];
    [self assertNull:[_mapper propertyForWireName:@"Name" entity:product]];
    [self assertNull:[_mapper propertyForWireName:@"unitprice" entity:product] message:@"case counts"];
    [self assertNull:[_mapper propertyForWireName:@"CategoryName" entity:product] message:@"another entity's"];
    [self assertNull:[_mapper propertyForWireName:nil entity:product]];
    [self assertNull:[_mapper propertyForWireName:@"ProductID" entity:nil]];
}

- (void)testAnInheritedPropertyIsFoundByItsWireName
{
    var name = OISAttribute(@"name", CPStringAttributeType, nil),
        salary = OISAttribute(@"salary", CPDecimalAttributeType, nil),
        employee = OISEntity(@"Employee", [salary], nil),
        person = OISEntity(@"Person", [name], nil);

    [person setSubentities:[employee]];

    [self assert:name same:[_mapper propertyForWireName:@"Name" entity:employee]];
    [self assert:salary same:[_mapper propertyForWireName:@"Salary" entity:employee]];
    [self assertNull:[_mapper propertyForWireName:@"Salary" entity:person]];
}

#pragma mark - Served and not

- (void)testEveryPropertyIsServedUnlessSaid
{
    [self assertTrue:[_mapper servesProperty:[self attribute:@"name" of:@"Product"]]];
    [self assertTrue:[_mapper servesProperty:[self relationship:@"category" of:@"Product"]]];
    [self assertTrue:[_mapper servesRelationship:[self relationship:@"category" of:@"Product"]]];
}

- (void)testAPropertyNotServedIsNoPropertyOnTheWire
{
    var values = [@"NO", @"false", @"0", NO];

    for (var i = 0; i < values.length; i++)
    {
        var note = OISAttribute(@"note", CPStringAttributeType, @{ @"OData.served": values[i] }),
            name = OISAttribute(@"name", CPStringAttributeType, nil),
            entity = OISEntity(@"Thing", [note, name], nil),
            mapper = [[ODataPropertyMapper alloc] init];

        [self assertFalse:[mapper servesProperty:note] message:@"OData.served " + values[i]];
        [self assertTrue:[mapper servesProperty:name]];
        [self assertNull:[mapper propertyForWireName:@"Note" entity:entity]];
        [self assert:name same:[mapper propertyForWireName:@"Name" entity:entity]];
        [self assert:@"Note" equals:[mapper propertyForAttribute:note] message:@"it still has a name"];
    }

    [self assertTrue:[_mapper servesProperty:OISAttribute(@"note", CPStringAttributeType, @{ @"OData.served": @"YES" })]];
}

- (void)testARelationshipToAnEntityNotServedIsNotServed
{
    var product = [self entity:@"Product"],
        category = [self relationship:@"category" of:@"Product"],
        suppliers = [self relationship:@"suppliers" of:@"Product"];

    [self assert:category same:[_mapper propertyForWireName:@"Category" entity:product]];

    [_mapper setServedEntityNames:[CPSet setWithObjects:@"Product", @"Supplier"]];

    [self assertFalse:[_mapper servesRelationship:category]];
    [self assertFalse:[_mapper servesProperty:category]];
    [self assertTrue:[_mapper servesRelationship:suppliers]];
    [self assertTrue:[_mapper servesProperty:suppliers]];
    [self assertTrue:[_mapper servesProperty:[self attribute:@"name" of:@"Product"]] message:@"an attribute is its entity's"];
    [self assertNull:[_mapper propertyForWireName:@"Category" entity:product]];
    [self assert:suppliers same:[_mapper propertyForWireName:@"Suppliers" entity:product]];
    [self assertNull:[_mapper propertyForWireName:@"Stocks" entity:product]];

    [_mapper setServedEntityNames:nil];
    [self assert:category same:[_mapper propertyForWireName:@"Category" entity:product] message:@"every one again"];
}

- (void)testARelationshipToASubentityIsServedWithItsRoot
{
    var employee = OISEntity(@"Employee", [], nil),
        person = OISEntity(@"Person", [], nil),
        boss = [[CPRelationshipDescription alloc] init];

    [person setSubentities:[employee]];
    [boss setName:@"boss"];
    [boss setDestinationEntity:employee];
    [boss setMaxCount:1];

    var team = OISEntity(@"Team", [boss], nil);

    [_mapper setServedEntityNames:[CPSet setWithObject:@"Person"]];
    [self assertTrue:[_mapper servesRelationship:boss]];
    [self assert:boss same:[_mapper propertyForWireName:@"Boss" entity:team]];

    [_mapper setServedEntityNames:[CPSet setWithObject:@"Employee"]];
    [self assertFalse:[_mapper servesRelationship:boss] message:@"roots are named"];
}

#pragma mark - Keys

- (void)testTheKeyIsTheAttributeFlagged
{
    var names = [@"Product", @"Category", @"Supplier", @"Stock", @"Location"];

    for (var i = 0; i < names.length; i++)
    {
        var key = [_mapper keyAttributesForEntity:[self entity:names[i]]];

        [self assert:[@"id"] equals:OISNames(key) message:names[i]];
        [self assert:[self attribute:@"id" of:names[i]] same:key[0]];
    }
}

- (void)testAKeyOfSeveralAttributes
{
    var order = OISAttribute(@"order", CPInteger32AttributeType, @{ @"OData.key": @"YES" }),
        line = OISAttribute(@"line", CPInteger32AttributeType, @{ @"OData.key": YES }),
        text = OISAttribute(@"text", CPStringAttributeType, @{ @"OData.key": @"NO" }),
        key = [_mapper keyAttributesForEntity:OISEntity(@"OrderLine", [order, text, line], nil)];

    [self assert:[@"line", @"order"] equals:OISNames(key).sort()];
}

- (void)testWithNoneFlaggedTheKeyIsAnAttributeNamedAsOne
{
    var text = OISAttribute(@"text", CPStringAttributeType, nil);

    [self assert:[@"id"] equals:OISNames([_mapper keyAttributesForEntity:OISEntity(@"Thing", [text, OISAttribute(@"id", CPInteger32AttributeType, nil)], nil)])];
    [self assert:[@"ID"] equals:OISNames([_mapper keyAttributesForEntity:OISEntity(@"Thing", [text, OISAttribute(@"ID", CPInteger32AttributeType, nil)], nil)])];
    [self assert:[@"Id"] equals:OISNames([_mapper keyAttributesForEntity:OISEntity(@"Thing", [text, OISAttribute(@"Id", CPInteger32AttributeType, nil)], nil)])];
    [self assert:[@"ThingID"] equals:OISNames([_mapper keyAttributesForEntity:OISEntity(@"Thing", [text, OISAttribute(@"ThingID", CPInteger32AttributeType, nil)], nil)])];
    [self assert:[@"id"] equals:OISNames([_mapper keyAttributesForEntity:OISEntity(@"Thing", [OISAttribute(@"ThingID", CPInteger32AttributeType, nil), OISAttribute(@"id", CPInteger32AttributeType, nil)], nil)])
         message:@"id before ThingID"];
    [self assert:[] equals:[_mapper keyAttributesForEntity:OISEntity(@"Thing", [text], nil)]];
    [self assert:[] equals:[_mapper keyAttributesForEntity:OISEntity(@"Thing", [OISAttribute(@"thingID", CPInteger32AttributeType, nil)], nil)]];
}

#pragma mark - Property paths

- (void)testAKeyPathIsAPropertyPath
{
    var product = [self entity:@"Product"];

    [self assert:@"ProductName" equals:[_mapper propertyPathForKeyPath:@"name" entity:product]];
    [self assert:@"UnitPrice" equals:[_mapper propertyPathForKeyPath:@"unitPrice" entity:product]];
    [self assert:@"Category" equals:[_mapper propertyPathForKeyPath:@"category" entity:product]];
    [self assert:@"Category/CategoryName" equals:[_mapper propertyPathForKeyPath:@"category.name" entity:product]];
    [self assert:@"Category/CategoryID" equals:[_mapper propertyPathForKeyPath:@"category.id" entity:product]];
    [self assert:@"Stocks/Location/City" equals:[_mapper propertyPathForKeyPath:@"stocks.location.city" entity:product]];
    [self assert:@"Stocks/Location/LocationName" equals:[_mapper propertyPathForKeyPath:@"stocks.location.name" entity:product]];
    [self assert:@"Product/Suppliers/CompanyName" equals:[_mapper propertyPathForKeyPath:@"product.suppliers.companyName" entity:[self entity:@"Stock"]]];
}

- (void)testAKeyPathTheModelDoesNotKnowIsNamedAsItIs
{
    var product = [self entity:@"Product"];

    [self assert:@"Colour" equals:[_mapper propertyPathForKeyPath:@"colour" entity:product]];
    [self assert:@"Colour/Shade" equals:[_mapper propertyPathForKeyPath:@"colour.shade" entity:product]];
    [self assert:@"Category/Colour/Name" equals:[_mapper propertyPathForKeyPath:@"category.colour.name" entity:product]
         message:@"past what it does not know, nothing is an entity's"];
    [self assert:@"Name" equals:[_mapper propertyPathForKeyPath:@"name" entity:nil]];
    [self assert:@"Category/Name" equals:[_mapper propertyPathForKeyPath:@"category.name" entity:nil]];
}

- (void)testAKeyPathPastAnAttributeGoesIntoItsMembers
{
    var product = [self entity:@"Product"],
        memberType = @"unset";

    // Address/City, of a complex value; with no schema each member is named
    // as a property the model does not know, and has no type.
    [self assert:@"UnitPrice/Amount/Currency" equals:[_mapper propertyPathForKeyPath:@"unitPrice.amount.currency" entity:product memberType:@ref(memberType)]];
    [self assertNull:memberType];

    memberType = @"unset";
    [self assert:@"Category/CategoryName" equals:[_mapper propertyPathForKeyPath:@"category.name" entity:product memberType:@ref(memberType)]];
    [self assertNull:memberType message:@"it ends in no member"];

    memberType = @"unset";
    [self assert:@"Address/City" equals:[_mapper memberPath:[@"address", @"city"] ofType:@"Collection(NS.Place)" memberType:@ref(memberType)]];
    [self assertNull:memberType];
    [self assert:@"" equals:[_mapper memberPath:[] ofType:@"NS.Place" memberType:@ref(memberType)]];
    [self assert:@"NS.Place" equals:memberType message:@"of no members: the type itself"];
    [self assert:@"City" equals:[_mapper memberPath:[@"city"] ofType:nil memberType:nil]];
}

- (void)testPropertyPathsFollowTheNaming
{
    var product = [self entity:@"Product"];

    [_mapper setNaming:ODataPropertyNamingAsIs];

    [self assert:@"category/CategoryName" equals:[_mapper propertyPathForKeyPath:@"category.name" entity:product]];
    [self assert:@"stocks/location/city" equals:[_mapper propertyPathForKeyPath:@"stocks.location.city" entity:product]];
    [self assert:@"colour/shade" equals:[_mapper propertyPathForKeyPath:@"colour.shade" entity:product]];
}

#pragma mark - Dynamic properties

- (void)testThePropertyBagIsNoPropertyOnTheWire
{
    var bag = OISAttribute(@"dynamicProperties", CPTransformableAttributeType, @{ @"OData.dynamicProperties": @"YES" }),
        name = OISAttribute(@"name", CPStringAttributeType, @{ @"OData.dynamicProperties": @"NO" }),
        person = OISEntity(@"Person", [name, bag], nil),
        employee = OISEntity(@"Employee", [], nil);

    [person setSubentities:[employee]];

    [self assertTrue:[_mapper attributeHoldsDynamicProperties:bag]];
    [self assertFalse:[_mapper attributeHoldsDynamicProperties:name]];
    [self assertFalse:[_mapper attributeHoldsDynamicProperties:nil]];
    [self assertFalse:[_mapper attributeHoldsDynamicProperties:[self attribute:@"name" of:@"Product"]]];
    [self assertTrue:[_mapper attributeHoldsDynamicProperties:OISAttribute(@"bag", CPTransformableAttributeType, @{ @"OData.dynamicProperties": YES })]];

    [self assert:bag same:[_mapper dynamicPropertiesAttributeOfEntity:person]];
    [self assert:bag same:[_mapper dynamicPropertiesAttributeOfEntity:employee] message:@"inherited"];
    [self assertNull:[_mapper dynamicPropertiesAttributeOfEntity:[self entity:@"Product"]]];

    [self assert:@"Nickname" equals:[_mapper propertyPathForKeyPath:@"dynamicProperties.Nickname" entity:person]];
    [self assert:@"Nickname/first" equals:[_mapper propertyPathForKeyPath:@"dynamicProperties.Nickname.first" entity:person]
         message:@"by its own name, and on into its members as they are"];
    [self assert:@"" equals:[_mapper propertyPathForKeyPath:@"dynamicProperties" entity:person]];
    [self assertNull:[_mapper propertyForWireName:@"DynamicProperties" entity:person] message:@"no property on the wire"];
    [self assert:name same:[_mapper propertyForWireName:@"Name" entity:person]];
}

#pragma mark - The Core and Measures vocabularies in userInfo

- (void)testATransientAttributesKeyPath
{
    var served = OISAttribute(@"businessKey", CPStringAttributeType, @{ @"OData.keyPath": @"processInstance.businessKey" }),
        kept = OISAttribute(@"kept", CPStringAttributeType, @{ @"OData.keyPath": @"processInstance.businessKey" }),
        empty = OISAttribute(@"empty", CPStringAttributeType, @{ @"OData.keyPath": @"" }),
        plain = OISAttribute(@"plain", CPStringAttributeType, nil);

    [served setTransient:YES];
    [empty setTransient:YES];
    [plain setTransient:YES];

    [self assert:@"processInstance.businessKey" equals:[_mapper keyPathOfAttribute:served]];
    [self assertNull:[_mapper keyPathOfAttribute:kept] message:@"only a transient attribute's"];
    [self assertNull:[_mapper keyPathOfAttribute:empty]];
    [self assertNull:[_mapper keyPathOfAttribute:plain]];
    [self assertNull:[_mapper keyPathOfAttribute:[self attribute:@"name" of:@"Product"]]];

    [self assertTrue:[_mapper attributeIsComputed:served] message:@"read only"];
    [self assertFalse:[_mapper attributeIsComputed:kept]];
    [self assertFalse:[_mapper attributeIsComputed:plain]];
}

- (void)testAnAttributeAClientDoesNotWrite
{
    [self assertFalse:[_mapper attributeIsComputed:[self attribute:@"id" of:@"Product"]]];
    [self assertFalse:[_mapper attributeIsComputed:[self attribute:@"name" of:@"Product"]]];
    [self assertTrue:[_mapper attributeIsComputed:OISAttribute(@"a", CPStringAttributeType, @{ @"OData.computed": @"YES" })]];
    [self assertTrue:[_mapper attributeIsComputed:OISAttribute(@"a", CPStringAttributeType, @{ @"OData.computed": YES })]];
    [self assertFalse:[_mapper attributeIsComputed:OISAttribute(@"a", CPStringAttributeType, @{ @"OData.computed": @"NO" })]];
    [self assertTrue:[_mapper attributeIsComputed:OISAttribute(@"a", CPStringAttributeType, @{ @"OData.permissions": @"Read" })]];
    [self assertTrue:[_mapper attributeIsComputed:OISAttribute(@"a", CPStringAttributeType, @{ @"OData.permissions": @"None" })]];
    [self assertFalse:[_mapper attributeIsComputed:OISAttribute(@"a", CPStringAttributeType, @{ @"OData.permissions": @"ReadWrite" })]];
    [self assertFalse:[_mapper attributeIsComputed:OISAttribute(@"a", CPStringAttributeType, @{ @"OData.immutable": @"YES" })]];
}

- (void)testAnAttributeWrittenOnce
{
    [self assertFalse:[_mapper attributeIsImmutable:[self attribute:@"id" of:@"Product"]]];
    [self assertTrue:[_mapper attributeIsImmutable:OISAttribute(@"a", CPStringAttributeType, @{ @"OData.immutable": @"YES" })]];
    [self assertFalse:[_mapper attributeIsImmutable:OISAttribute(@"a", CPStringAttributeType, @{ @"OData.immutable": @"NO" })]];
    [self assertFalse:[_mapper attributeIsImmutable:OISAttribute(@"a", CPStringAttributeType, @{ @"OData.computed": @"YES" })]];
}

- (void)testMeasures
{
    var weight = OISAttribute(@"weight", CPDecimalAttributeType, @{ @"OData.unit": @"kg", @"OData.scale": @"2" }),
        price = OISAttribute(@"price", CPDecimalAttributeType, @{ @"OData.isoCurrency": @"EUR", @"OData.scale": 3 }),
        amount = OISAttribute(@"amount", CPDecimalAttributeType, @{ @"OData.isoCurrency": @"currency" }),
        currency = OISAttribute(@"currency", CPStringAttributeType, nil);

    OISEntity(@"Item", [weight, price, amount, currency], nil);

    [self assert:@"kg" equals:[_mapper unitOfAttribute:weight]];
    [self assertNull:[_mapper unitOfAttribute:price]];
    [self assert:2 equals:[_mapper scaleOfAttribute:weight]];
    [self assert:3 equals:[_mapper scaleOfAttribute:price]];
    [self assertNull:[_mapper scaleOfAttribute:amount] message:@"none said"];
    [self assertNull:[_mapper scaleOfAttribute:[self attribute:@"unitPrice" of:@"Product"]]];

    [self assert:@"EUR" equals:[_mapper currencyOfAttribute:price inObject:nil] message:@"a code"];
    [self assertNull:[_mapper currencyOfAttribute:weight inObject:nil]];

    // The name of the attribute that holds it: read from the object.
    var holder = [CPDictionary dictionaryWithObject:@"CHF" forKey:@"currency"];

    [self assert:@"CHF" equals:[_mapper currencyOfAttribute:amount inObject:holder]];
    [self assertNull:[_mapper currencyOfAttribute:amount inObject:nil]];
}

#pragma mark - Annotations and the Validation vocabulary

- (void)testAnnotationsInUserInfoAreByFullTerm
{
    var text = @"{\"Validation.Pattern\": \"^[A-Z]\", \"Core.Description#fr\": \"Nom\", \"Capabilities.X\": true, \"Aggregation.Y\": null, \"My.Term\": [1, {\"a\": [2]}]}",
        name = OISAttribute(@"name", CPStringAttributeType, @{ @"OData.annotations": text }),
        code = OISAttribute(@"code", CPStringAttributeType, @{ @"OData.annotations": @{ @"Validation.MultipleOf": 5 } }),
        broken = OISAttribute(@"broken", CPStringAttributeType, @{ @"OData.annotations": @"{ not JSON" }),
        list = OISAttribute(@"list", CPStringAttributeType, @{ @"OData.annotations": @"[1, 2]" }),
        entity = OISEntity(@"Thing", [name, code, broken, list], @{ @"OData.annotations": @"{\"Core.Description\": \"A thing\"}" }),
        found = [_mapper annotationsOfProperty:name entity:entity];

    [self assert:5 equals:[found count]];
    [self assert:@"^[A-Z]" equals:[found objectForKey:@"Org.OData.Validation.V1.Pattern"]];
    [self assert:@"Nom" equals:[found objectForKey:@"Org.OData.Core.V1.Description#fr"]];
    [self assert:YES equals:[found objectForKey:@"Org.OData.Capabilities.V1.X"]];
    [self assert:[CPNull null] same:[found objectForKey:@"Org.OData.Aggregation.V1.Y"]];

    var mine = [found objectForKey:@"My.Term"];

    [self assert:1 equals:mine[0] message:@"a term of no vocabulary named here is as it is"];
    [self assertTrue:[mine[1] isKindOfClass:[CPDictionary class]] message:@"JSON text is read into dictionaries and arrays"];
    [self assert:[2] equals:[mine[1] objectForKey:@"a"]];

    [self assert:5 equals:[[_mapper annotationsOfProperty:code entity:entity] objectForKey:@"Org.OData.Validation.V1.MultipleOf"] message:@"a dictionary as it is"];
    [self assert:0 equals:[[_mapper annotationsOfProperty:broken entity:entity] count]];
    [self assert:0 equals:[[_mapper annotationsOfProperty:list entity:entity] count]];
    [self assert:@"A thing" equals:[[_mapper annotationsOfProperty:nil entity:entity] objectForKey:@"Org.OData.Core.V1.Description"] message:@"the entity's own"];
    [self assert:0 equals:[[_mapper annotationsOfProperty:[self attribute:@"name" of:@"Product"] entity:[self entity:@"Product"]] count]];
    [self assert:0 equals:[[_mapper annotationsOfProperty:nil entity:[self entity:@"Product"]] count]];
}

- (id)JSON:(CPString)text
{
    // As the mapper reads OData.annotations: through an attribute's userInfo.
    var holder = OISAttribute(@"holder", CPStringAttributeType, @{ @"OData.annotations": @"{\"X\": " + text + @"}" });

    return [[_mapper annotationsOfProperty:holder entity:OISEntity(@"Holder", [holder], nil)] objectForKey:@"X"];
}

- (void)testAConditionIsAPredicateOfTheEntitysObjects
{
    var product = [self entity:@"Product"],
        cheap = @{ @"name": @"Chai", @"unitPrice": 5, @"discontinued": NO, @"category": @{ @"name": @"Beverages" } },
        dear = @{ @"name": @"ikura", @"unitPrice": 31, @"discontinued": YES, @"category": @{ @"name": @"Seafood" } },
        conditions = [
            // condition, of cheap, of dear
            [@"true", YES, YES],
            [@"false", NO, NO],
            [@"{\"$Eq\": [{\"$Path\": \"ProductName\"}, \"Chai\"]}", YES, NO],
            [@"{\"$Ne\": [{\"$Path\": \"ProductName\"}, \"Chai\"]}", NO, YES],
            [@"{\"$Gt\": [{\"$Path\": \"UnitPrice\"}, 5]}", NO, YES],
            [@"{\"$Ge\": [{\"$Path\": \"UnitPrice\"}, 5]}", YES, YES],
            [@"{\"$Lt\": [{\"$Path\": \"UnitPrice\"}, 31]}", YES, NO],
            [@"{\"$Le\": [{\"$PropertyPath\": \"UnitPrice\"}, 31]}", YES, YES],
            [@"{\"$Eq\": [{\"$Path\": \"Category/CategoryName\"}, \"Seafood\"]}", NO, YES],
            [@"{\"$Eq\": [{\"$Path\": \"QuantityPerUnit\"}, null]}", YES, YES],
            [@"{\"$And\": [{\"$Gt\": [{\"$Path\": \"UnitPrice\"}, 1]}, {\"$Lt\": [{\"$Path\": \"UnitPrice\"}, 10]}]}", YES, NO],
            [@"{\"$Or\": [{\"$Lt\": [{\"$Path\": \"UnitPrice\"}, 1]}, {\"$Gt\": [{\"$Path\": \"UnitPrice\"}, 10]}]}", NO, YES],
            [@"{\"$Not\": [{\"$Eq\": [{\"$Path\": \"ProductName\"}, \"Chai\"]}]}", NO, YES],
            [@"{\"$If\": [{\"$Path\": \"Discontinued\"}, true, false]}", nil, nil],
            [@"{\"$If\": [{\"$Eq\": [{\"$Path\": \"Discontinued\"}, true]}, {\"$Gt\": [{\"$Path\": \"UnitPrice\"}, 30]}, {\"$Lt\": [{\"$Path\": \"UnitPrice\"}, 10]}]}", YES, YES],
            [@"{\"$If\": [{\"$Eq\": [{\"$Path\": \"Discontinued\"}, true]}, {\"$Lt\": [{\"$Path\": \"UnitPrice\"}, 30]}, {\"$Gt\": [{\"$Path\": \"UnitPrice\"}, 10]}]}", NO, NO],
            [@"{\"$In\": [{\"$Path\": \"ProductName\"}, [\"Chai\", \"Chang\"]]}", YES, NO],
            [@"{\"$Apply\": [{\"$Path\": \"ProductName\"}, \"^[A-Z]\"], \"$Function\": \"odata.matchesPattern\"}", YES, NO],
            [@"{\"$Apply\": [{\"$Path\": \"ProductName\"}, \"a\"], \"$Function\": \"odata.matchesPattern\"}", YES, YES],
            [@"{\"$Apply\": [{\"$Path\": \"ProductName\"}, \"ra$\"], \"$Function\": \"odata.matchesPattern\"}", NO, YES],
            // What it cannot write.
            [@"{\"$Apply\": [{\"$Path\": \"ProductName\"}, \"(\"], \"$Function\": \"odata.matchesPattern\"}", nil, nil],
            [@"{\"$Apply\": [{\"$Path\": \"ProductName\"}, \"a\"], \"$Function\": \"odata.concat\"}", nil, nil],
            [@"{\"$Eq\": [{\"$Path\": \"Colour\"}, 1]}", nil, nil],
            [@"{\"$Eq\": [{\"$Path\": \"name\"}, 1]}", nil, nil],
            [@"{\"$Eq\": [{\"$Path\": \"ProductName/Length\"}, 1]}", nil, nil],
            [@"{\"$Eq\": [1]}", nil, nil],
            [@"{\"$Eq\": [1, [2]]}", nil, nil],
            [@"{\"$And\": [true, {\"$Has\": []}]}", nil, nil],
            [@"{\"$Not\": [true, false]}", nil, nil],
            [@"{\"$If\": [true, false]}", nil, nil],
            [@"{\"$In\": [{\"$Path\": \"ProductName\"}, \"Chai\"]}", nil, nil],
            [@"{\"$Has\": []}", nil, nil],
            [@"\"text\"", nil, nil],
            [@"[true]", nil, nil]
        ];

    for (var i = 0; i < conditions.length; i++)
    {
        var text = conditions[i][0],
            predicate = [_mapper predicateForCondition:[self JSON:text] entity:product];

        if (conditions[i][1] === nil)
        {
            [self assertNull:predicate message:text];
            continue;
        }

        [self assertNotNull:predicate message:text];
        [self assert:conditions[i][1] equals:!![predicate evaluateWithObject:cheap] message:text + @" of Chai"];
        [self assert:conditions[i][2] equals:!![predicate evaluateWithObject:dear] message:text + @" of ikura"];
    }

    [self assertNull:[_mapper predicateForCondition:nil entity:product]];
}

- (CPManagedObject)objectOfEntity:(CPEntityDescription)entity
{
    var model = [[CPManagedObjectModel alloc] init];

    [model setEntities:[entity]];

    return [[CPManagedObject alloc] initWithEntity:entity insertIntoManagedObjectContext:nil];
}

- (void)testWhatOfTheValidationVocabularyAnObjectBreaks
{
    var constraint = @"{\"Validation.Constraint\": {\"Condition\": {\"$Le\": [{\"$Path\": \"From\"}, {\"$Path\": \"Until\"}]}, \"FailureMessage\": \"From is before Until\"}}",
        pattern = @"{\"Validation.Constraint#Capital\": {\"Condition\": {\"$Apply\": [{\"$Path\": \"Code\"}, \"^[A-Z]+$\"], \"$Function\": \"odata.matchesPattern\"}},"
                + @" \"Validation.Constraint#Unread\": {\"Condition\": {\"$Has\": []}, \"FailureMessage\": \"never\"}}",
        from = OISAttribute(@"from", CPInteger32AttributeType, nil),
        until = OISAttribute(@"until", CPInteger32AttributeType, nil),
        step = OISAttribute(@"step", CPDecimalAttributeType, @{ @"OData.annotations": @"{\"Validation.MultipleOf\": 0.25}" }),
        code = OISAttribute(@"code", CPStringAttributeType, @{ @"OData.annotations": pattern }),
        entity = OISEntity(@"Span", [from, until, step, code], @{ @"OData.annotations": constraint }),
        object = [self objectOfEntity:entity];

    [from setOptional:YES];
    [until setOptional:YES];
    [step setOptional:YES];
    [code setOptional:YES];

    [object setValue:1 forKey:@"from"];
    [object setValue:2 forKey:@"until"];
    [self assertNull:[_mapper vocabularyViolationOfObject:object] message:@"a property with no value breaks none of its own"];

    [object setValue:3 forKey:@"from"];

    var violation = [_mapper vocabularyViolationOfObject:object];

    [self assertNotNull:violation message:@"the entity's constraint"];
    [self assert:CPCocoaErrorDomain equals:[violation domain]];
    [self assert:CPManagedObjectValidationError equals:[violation code]];
    [self assert:@"From is before Until" equals:[violation localizedDescription]];
    [self assert:object same:[[violation userInfo] objectForKey:CPValidationObjectErrorKey]];
    [self assertNull:[[violation userInfo] objectForKey:CPValidationKeyErrorKey] message:@"of no one property"];

    [object setValue:1 forKey:@"from"];
    [object setValue:[CPDecimalNumber decimalNumberWithString:@"1.75"] forKey:@"step"];
    [self assertNull:[_mapper vocabularyViolationOfObject:object]];

    [object setValue:[CPDecimalNumber decimalNumberWithString:@"1.8"] forKey:@"step"];
    violation = [_mapper vocabularyViolationOfObject:object];
    [self assertNotNull:violation message:@"MultipleOf"];
    [self assert:@"Step is a multiple of 0.25" equals:[violation localizedDescription]];
    [self assert:@"step" equals:[[violation userInfo] objectForKey:CPValidationKeyErrorKey]];

    [object setValue:nil forKey:@"step"];
    [object setValue:@"ABC" forKey:@"code"];
    [self assertNull:[_mapper vocabularyViolationOfObject:object] message:@"a condition it cannot read is the service's to check"];

    [object setValue:@"AbC" forKey:@"code"];
    violation = [_mapper vocabularyViolationOfObject:object];
    [self assertNotNull:violation message:@"the property's constraint"];
    [self assert:@"code breaks a constraint" equals:[violation localizedDescription] message:@"with no FailureMessage"];
    [self assert:@"code" equals:[[violation userInfo] objectForKey:CPValidationKeyErrorKey]];
}

#pragma mark - Checking a model

- (void)testTheCatalogModelHasNoProblems
{
    [self assert:[] equals:[_mapper problemsWithModel:_model]];
    [self assert:[] equals:[_mapper problemsWithModel:_model configuration:nil]];
    [self assert:[] equals:[_mapper problemsWithModel:_model configuration:@"No such configuration"]];
}

- (void)testAnOverrideThatIsNoIdentifierIsAProblem
{
    var zebra = OISEntity(@"Zebra", [OISAttribute(@"stripes", CPInteger32AttributeType, @{ @"OData.property": @"Stripe Count" }),
                                     OISAttribute(@"name", CPStringAttributeType, @{ @"OData.property": @"1Name" }),
                                     OISAttribute(@"age", CPInteger32AttributeType, @{ @"OData.property": @"Age" })], nil),
        animal = OISEntity(@"Animal", [], @{ @"OData.entitySet": @"All Animals" }),
        model = [[CPManagedObjectModel alloc] init];

    [model setEntities:[zebra, animal]];

    // Entities by name, each one's set and then its properties by name.
    [self assert:[@"Animal: its OData.entitySet \"All Animals\" is no OData identifier",
                  @"Zebra.name: its OData.property \"1Name\" is no OData identifier",
                  @"Zebra.stripes: its OData.property \"Stripe Count\" is no OData identifier"]
          equals:[_mapper problemsWithModel:model]];

    [model setEntities:[zebra] forConfiguration:@"Served"];
    [self assert:2 equals:[[_mapper problemsWithModel:model configuration:@"Served"] count] message:@"of a configuration's entities only"];
}

#pragma mark - With no schema

- (void)testWithNoSchemaNothingIsDeclared
{
    [_mapper setSchema:nil];

    [self assertNull:[_mapper schema]];
    [self assertNull:[_mapper declaredTypeForAttribute:[self attribute:@"unitPrice" of:@"Product"]]];
    [self assertNull:[_mapper entityTypeForEntity:[self entity:@"Product"]]];
    [self assertNull:[[_mapper values] typeNameOfAttribute:[self attribute:@"unitPrice" of:@"Product"]]];
    [self assert:@"ProductID" equals:[_mapper propertyForAttribute:[self attribute:@"id" of:@"Product"]]];
}

@end
