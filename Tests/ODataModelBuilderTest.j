/*
 * ODataModelBuilderTest.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Tests/ODataModelBuilderTests.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// A Core Data model from $metadata: built at runtime, written as a model
// document, and checked against the service like any model against its
// store.
//
// PORT: -testWireNamesFollowTheMappersSettings is in ODataPropertyMapperTest.j.
// The tests of packages (+writeModel:toPackage:changed:error:, which is
// not here: see ODataModelBuilder.j) say of the model's document what
// ODataKit's say of the package's file.

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>
@import <CoreData/CoreData.j>

@import "../ODataKit/ODataKit.j"
@import "ODataSnapshotTransport.j"
@import "OISCatalogModel.j"

// A service whose $metadata is whatever the test says; nothing else.
@implementation OISMetadataTransport : CPObject
{
    CPString _xml @accessors(property=xml);
}

- (void)startExchange:(ODataExchange)exchange
{
    var metadata = [[[[exchange request] URL] absoluteString] hasSuffix:@"$metadata"];

    [exchange setURLResponse:[[ODataURLResponse alloc] initWithURL:[[exchange request] URL] statusCode:metadata ? 200 : 404
                                                       HTTPVersion:@"HTTP/1.1" headerFields:@{ @"Content-Type": @"application/xml" }]];
    [exchange setData:metadata ? _xml : @""];
    [exchange finish];
}

@end

@implementation ODataModelBuilderTest : OJTestCase
{
    CPString    _zooXML;
    ODataSchema _zoo;
}

- (void)setUp
{
    [ODataIncrementalStore registerStore];

    var snapshot = JSON.parse(require("fs").readFileSync(OISSnapshotDirectory() + @"/Zoo/metadata.json", "utf8"));

    _zooXML = snapshot["response"]["bodyXML"];
    _zoo = [ODataSchema schemaWithData:_zooXML error:nil];
    [self assertNotNull:_zoo];
}

// The Zoo schema, with the keepers' phone numbers added: a new version.
- (CPString)zooV2
{
    return _zooXML.split(@"<Property Name=\"Code\" Type=\"Edm.String\" Nullable=\"false\"/>")
                  .join(@"<Property Name=\"Code\" Type=\"Edm.String\" Nullable=\"false\"/><Property Name=\"Phone\" Type=\"Edm.String\"/>");
}

- (ODataSchema)schemaFrom:(CPString)xml
{
    return [ODataSchema schemaWithData:xml error:nil];
}

// PORT: a store is added with a description, and answers when $metadata
// has come; [store, error].
- (Array)open:(CPManagedObjectModel)model transport:(id)transport
{
    var psc = [[CPPersistentStoreCoordinator alloc] initWithManagedObjectModel:model],
        description = [CPPersistentStoreDescription persistentStoreDescriptionWithURL:[CPURL URLWithString:@"https://zoo.test/Zoo.svc/"]],
        added = NO,
        failure = nil;

    [description setType:[ODataIncrementalStore storeType]];
    [description setOption:transport forKey:ODataIncrementalStoreTransportOption];
    [psc addPersistentStoreWithDescription:description completionHandler:function(aDescription, addError)
    {
        added = YES;
        failure = addError;
    }];

    if ([transport respondsToSelector:@selector(deliver)])
        [transport deliver];

    [self assertTrue:added message:@"the store did not answer"];

    return [failure ? nil : [[psc persistentStores] firstObject], failure, psc];
}

- (void)testBuildsTheModelTheSchemaDescribes
{
    var model = [ODataModelBuilder modelWithSchema:_zoo],
        animal = [[model entitiesByName] objectForKey:@"Animal"],
        lion = [[model entitiesByName] objectForKey:@"Lion"],
        keeper = [[model entitiesByName] objectForKey:@"Keeper"];

    [self assertNotNull:animal];
    [self assert:@"Animal" equals:[[lion superentity] name]];
    [self assert:@"Animals" equals:[[animal userInfo] objectForKey:ODataUserInfoEntitySet]];
    [self assert:@"Staff" equals:[[keeper userInfo] objectForKey:ODataUserInfoEntitySet]];
    [self assertNull:[[lion userInfo] objectForKey:ODataUserInfoEntitySet] message:@"a derived type is in its base's set"];
    [self assert:@"Zoo.Lion" equals:[[lion userInfo] objectForKey:ODataUserInfoType]];

    var identifier = [[animal attributesByName] objectForKey:@"id"];

    [self assert:CPInteger32AttributeType equals:[identifier attributeType]];
    [self assertFalse:[identifier isOptional]];
    [self assert:@"Id" equals:[[identifier userInfo] objectForKey:ODataUserInfoProperty]];
    [self assert:@"YES" equals:[[identifier userInfo] objectForKey:ODataUserInfoKey]];
    [self assert:CPDateAttributeType equals:[[[animal attributesByName] objectForKey:@"born"] attributeType]];
    [self assert:@"Edm.Date" equals:[[[[animal attributesByName] objectForKey:@"born"] userInfo] objectForKey:ODataUserInfoType]];
    [self assert:@"Zoo.Diet" equals:[[[[animal attributesByName] objectForKey:@"diet"] userInfo] objectForKey:ODataUserInfoType]];

    var home = [[animal attributesByName] objectForKey:@"home"];

    [self assert:CPTransformableAttributeType equals:[home attributeType]];
    [self assert:@"Zoo.Enclosure" equals:[[home userInfo] objectForKey:ODataUserInfoType]];
    [self assert:@"NSDictionary" equals:[home attributeValueClassName]];

    var pastHomes = [[animal attributesByName] objectForKey:@"pastHomes"];

    [self assert:@"Collection(Zoo.Enclosure)" equals:[[pastHomes userInfo] objectForKey:ODataUserInfoType]];
    [self assert:@"NSArray" equals:[pastHomes attributeValueClassName]];
    [self assertFalse:[[[animal attributesByName] objectForKey:@"nicknames"] isOptional] message:@"Nullable=false"];
    [self assertNull:[[animal userInfo] objectForKey:ODataUserInfoUnmapped]];
    [self assertNotNull:[[lion attributesByName] objectForKey:@"maxRoar"]];
    [self assertNotNull:[[lion attributesByName] objectForKey:@"name"] message:@"inherited"];

    var keeperOf = [[animal relationshipsByName] objectForKey:@"keeper"];

    [self assertFalse:[keeperOf isToMany]];
    [self assert:@"animals" equals:[[keeperOf inverseRelationship] name] message:@"partners are inverses"];
    [self assertTrue:[[keeperOf inverseRelationship] isToMany]];
    [self assert:[ODataModelBuilder versionIdentifierForSchema:_zoo] equals:[ODataModelBuilder versionIdentifierOfModel:model]];
}

// An open type, TripPin's Person: its dynamic properties in a bag, a
// dictionary, which a derived type inherits.
- (void)testAnOpenTypeHasAPropertyBag
{
    var xml = @"<edmx:Edmx xmlns:edmx=\"http://docs.oasis-open.org/odata/ns/edmx\" Version=\"4.0\"><edmx:DataServices>" +
              @"<Schema xmlns=\"http://docs.oasis-open.org/odata/ns/edm\" Namespace=\"Trips\">" +
              @"<EntityType Name=\"Person\" OpenType=\"true\"><Key><PropertyRef Name=\"UserName\"/></Key>" +
              @"<Property Name=\"UserName\" Type=\"Edm.String\" Nullable=\"false\"/><Property Name=\"DynamicProperties\" Type=\"Edm.String\"/></EntityType>" +
              @"<EntityType Name=\"Employee\" BaseType=\"Trips.Person\"><Property Name=\"Cost\" Type=\"Edm.Int64\"/></EntityType>" +
              @"<EntityType Name=\"Airline\"><Key><PropertyRef Name=\"Code\"/></Key><Property Name=\"Code\" Type=\"Edm.String\" Nullable=\"false\"/></EntityType>" +
              @"<EntityContainer Name=\"Container\"><EntitySet Name=\"People\" EntityType=\"Trips.Person\"/>" +
              @"<EntitySet Name=\"Airlines\" EntityType=\"Trips.Airline\"/></EntityContainer></Schema></edmx:DataServices></edmx:Edmx>",
        schema = [self schemaFrom:xml],
        personType = [[schema entityTypes] objectForKey:@"Trips.Person"],
        employeeType = [[schema entityTypes] objectForKey:@"Trips.Employee"];

    [self assertTrue:[personType isOpen]];
    [self assertFalse:[employeeType isOpen]];
    [self assertTrue:[schema entityTypeIsOpen:employeeType] message:@"through its base"];

    var model = [ODataModelBuilder modelWithSchema:schema],
        person = [[model entitiesByName] objectForKey:@"Person"],
        // A declared DynamicProperties keeps its name: the bag takes another.
        declared = [[person attributesByName] objectForKey:@"dynamicProperties"];

    [self assert:CPStringAttributeType equals:[declared attributeType]];

    var bag = [[person attributesByName] objectForKey:@"dynamicProperties2"];

    [self assert:CPTransformableAttributeType equals:[bag attributeType]];
    [self assert:@"NSDictionary" equals:[bag attributeValueClassName]];
    [self assert:@"YES" equals:[[bag userInfo] objectForKey:ODataUserInfoDynamicProperties]];

    var mapper = [[ODataPropertyMapper alloc] init];

    [mapper setSchema:schema];
    [self assert:[bag name] equals:[[mapper dynamicPropertiesAttributeOfEntity:[[model entitiesByName] objectForKey:@"Employee"]] name] message:@"inherited"];

    var employee = [[model entitiesByName] objectForKey:@"Employee"],
        attributes = [[employee attributesByName] allValues],
        bags = 0;

    for (var i = 0; i < [attributes count]; i++)
        bags += [mapper attributeHoldsDynamicProperties:attributes[i]] ? 1 : 0;

    [self assert:1 equals:bags message:@"and none of its own"];
    [self assertNull:[mapper dynamicPropertiesAttributeOfEntity:[[model entitiesByName] objectForKey:@"Airline"]]];
    [self assert:[] equals:[mapper problemsWithModel:model]];
    [self assert:@"Nickname" equals:[mapper propertyPathForKeyPath:@"dynamicProperties2.Nickname" entity:person]];
    [self assertNull:[mapper propertyForWireName:@"DynamicProperties2" entity:person] message:@"no property on the wire"];

    // Being open is part of the model's version, and survives a model file.
    var closed = xml.split(@" OpenType=\"true\"").join(@"");

    [self assertTrue:[ODataModelBuilder versionIdentifierForSchema:schema] !== [ODataModelBuilder versionIdentifierForSchema:[self schemaFrom:closed]]];

    var document = [ODataModelBuilder modelDocumentForModel:model];

    [self assertTrue:document.indexOf(@"<entry key=\"OData.dynamicProperties\" value=\"YES\"/>") != -1 message:document];

    var closedModel = [ODataModelBuilder modelWithSchema:[self schemaFrom:closed]];

    [self assertNull:[mapper dynamicPropertiesAttributeOfEntity:[[closedModel entitiesByName] objectForKey:@"Person"]]];
}

- (void)testVersionIdentifierFollowsTheSchema
{
    var v1 = [ODataModelBuilder versionIdentifierForSchema:_zoo];

    [self assertTrue:[v1 hasPrefix:@"odata:"]];
    [self assert:22 equals:v1.length message:@"odata: and 16 hex digits"];
    [self assert:v1 equals:[ODataModelBuilder versionIdentifierForSchema:[self schemaFrom:_zooXML]]];
    [self assertTrue:[ODataModelBuilder versionIdentifierForSchema:[self schemaFrom:[self zooV2]]] !== v1];
}

- (void)testGeneratedModelWorksAgainstTheService
{
    var error = nil,
        root = [CPURL URLWithString:@"https://zoo.test/Zoo.svc/"],
        transport = [[ODataSnapshotTransport alloc] initWithDirectory:OISSnapshotDirectory() + @"/Zoo" serviceRoot:root error:@ref(error)],
        options = [CPDictionary dictionaryWithObject:transport forKey:ODataIncrementalStoreTransportOption],
        model = nil;

    [ODataIncrementalStore modelForServiceAtURL:root options:options completionHandler:function(aModel, modelError)
    {
        model = aModel;
        error = modelError;
    }];
    [transport deliver];
    [self assertNotNull:model message:[error description]];

    var opened = [self open:model transport:transport],
        store = opened[0];

    [self assertNotNull:store message:[opened[1] description]];
    [self assert:[] equals:[store metadataProblems]];

    var context = [[CPManagedObjectContext alloc] initWithConcurrencyType:CPMainQueueConcurrencyType],
        animals = nil;

    [context setPersistentStoreCoordinator:opened[2]];

    // PORT: a fetch is answered when the service has been.
    [context executeRequest:[[CPAsynchronousFetchRequest alloc] initWithFetchRequest:[CPFetchRequest fetchRequestWithEntityName:@"Animal"]
                                                                       completionBlock:function(result)
    {
        animals = [result finalResult];
        error = [result operationError];
    }] error:nil];
    [transport deliver];

    [self assert:3 equals:[animals count] message:[error description]];

    var seen = 0;

    for (var i = 0; i < [animals count]; i++)
    {
        var animal = animals[i];

        if (![[animal valueForKey:@"name"] isEqual:@"Leo"])
            continue;

        [self assert:@"Lion" equals:[[animal entity] name]];
        [self assert:@"Mane" equals:[animal valueForKey:@"features"] message:@"a generated model holds enumerations as names"];
        [self assert:@"Pride Rock" equals:[[animal valueForKey:@"home"] objectForKey:@"Zone"]];
        seen++;
    }

    [self assert:1 equals:seen message:@"Leo"];

    [self assert:[] equals:[transport refusals]];
}

// PORT: -testPackagesGainAVersionWhenTheSchemaChanges, of the documents
// the packages' versions would hold.
- (void)testDocumentsFollowTheSchema
{
    var v1 = [ODataModelBuilder modelWithSchema:_zoo],
        v2 = [ODataModelBuilder modelWithSchema:[self schemaFrom:[self zooV2]]],
        old = [ODataModelBuilder modelDocumentForModel:v1],
        now = [ODataModelBuilder modelDocumentForModel:v2];

    [self assert:old equals:[ODataModelBuilder modelDocumentForModel:[ODataModelBuilder modelWithSchema:_zoo]] message:@"the same schema is the same document"];
    [self assertTrue:[old hasPrefix:@"<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"] message:old.substring(0, 80)];
    [self assertTrue:old.indexOf(@"phone") == -1];
    [self assertTrue:old.indexOf(@"userDefinedModelVersionIdentifier=\"" + [ODataModelBuilder versionIdentifierOfModel:v1] + @"\"") != -1];
    [self assertTrue:now.indexOf(@"name=\"phone\"") != -1];
    [self assertTrue:now.indexOf([ODataModelBuilder versionIdentifierOfModel:v2]) != -1];
    [self assertTrue:now.indexOf(@"parentEntity=\"Animal\"") != -1];
    [self assertTrue:now.indexOf(@"attributeType=\"Transformable\" valueTransformerName=\"NSSecureUnarchiveFromData\" customClassName=\"NSDictionary\"") != -1 message:now];

    // The document is XML a reader reads: every entity, by name.
    var document = [[OISXMLDocument alloc] initWithData:now options:0 error:nil],
        entities = [[document rootElement] elementsForName:@"entity"],
        names = [];

    for (var i = 0; i < [entities count]; i++)
        names.push([[entities[i] attributeForName:@"name"] stringValue]);

    [self assert:[[[v2 entitiesByName] allKeys] sortedArrayUsingSelector:@selector(compare:)] equals:names];
}

// A file or an image is kept beside the store (allows external storage),
// which is part of its version hash: the document says so, or the model
// compiled from it is not the version of the service's (Northwind's
// pictures and photos were).
- (void)testDocumentsKeepExternalStorage
{
    var xml = _zooXML.split(@"<Property Name=\"Code\" Type=\"Edm.String\" Nullable=\"false\"/>")
                     .join(@"<Property Name=\"Code\" Type=\"Edm.String\" Nullable=\"false\"/><Property Name=\"Photo\" Type=\"Edm.Binary\"/>"),
        model = [ODataModelBuilder modelWithSchema:[self schemaFrom:xml]],
        keeper = [[model entitiesByName] objectForKey:@"Keeper"],
        photo = [[keeper propertiesByName] objectForKey:@"photo"];

    [self assertTrue:[photo allowsExternalBinaryDataStorage]];

    var document = [ODataModelBuilder modelDocumentForModel:model],
        element = document.match(/<attribute name="photo"[^>]*>/);

    [self assertNotNull:element message:document];

    if (element)
        [self assertTrue:element[0].indexOf(@"allowsExternalBinaryDataStorage=\"YES\"") != -1 message:element[0]];
}

- (void)testAChangedServiceIsAVersionChange
{
    var root = [CPURL URLWithString:@"https://zoo.test/Zoo.svc/"],
        service = [[OISMetadataTransport alloc] init];

    [service setXml:[self zooV2]];

    var options = [CPDictionary dictionaryWithObject:service forKey:ODataIncrementalStoreTransportOption],
        // The versions an app ships: Core Data picks the one the service matches.
        v1 = [ODataModelBuilder modelWithSchema:_zoo],
        v2 = [ODataModelBuilder modelWithSchema:[self schemaFrom:[self zooV2]]],
        error = nil,
        metadata = nil;

    [ODataIncrementalStore metadataForServiceAtURL:root options:options completionHandler:function(storeMetadata, metadataError)
    {
        metadata = storeMetadata;
        error = metadataError;
    }];
    [self assertNotNull:metadata message:[error description]];
    [self assertTrue:[v2 isConfiguration:nil compatibleWithStoreMetadata:metadata]];
    [self assertFalse:[v1 isConfiguration:nil compatibleWithStoreMetadata:metadata]];

    // Opening with the old version fails as Core Data fails any store whose
    // model has moved on.
    var opened = [self open:v1 transport:service];

    [self assertNull:opened[0]];
    error = opened[1];

    var cause = [[error userInfo] objectForKey:CPUnderlyingErrorKey] || error;

    [self assert:CPPersistentStoreIncompatibleVersionHashError equals:[cause code] message:[error description]];

    opened = [self open:v2 transport:service];
    [self assertNotNull:opened[0] message:[opened[1] description]];
}

// LATER: ODataClassWriter (classes for a model's entities, with the
// service's operations as methods) and operation calls. FreeCoreData's
// momc writes the classes of a compiled model for Cappuccino; what
// ODataKit's test says of the files ODataClassWriter writes waits for it.
- (void)later_testClassesCarryTheOperationsAsMethods
{
    var model = [ODataModelBuilder modelWithSchema:_zoo],
        written = [ODataClassWriter writeClassesForModel:model schema:_zoo serviceName:@"ZooService" toDirectory:@"Classes" error:nil];

    [self assertNotNull:written];
    [self assert:@"Lion" equals:[[[model entitiesByName] objectForKey:@"Lion"] managedObjectClassName]];
}

@end
