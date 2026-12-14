/*
 * ODataSchemaTest.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Tests/ODataSchemaTests.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// $metadata, and what the store makes of it.
//
// OASIS OData CSDL XML 4.0; OData 4.01 Part 2 section 4.11 (derived types),
// JSON Format section 4.5.3 (@odata.type). Snapshots/Zoo is a small service
// with an alias, enumerations, a derived type, a key no naming rule
// guesses and an entity set that is not a plural. Its Core Data model,
// built below, says nothing about OData at all: no userInfo anywhere.
//
// PORT: ODataKit's store answers inside -executeRequest:...; this one is
// asked first and answers once the snapshot transport has delivered, as in
// ODataSnapshotStoreTest.j, whose helpers these are: the store is added
// with a description and a completion handler, a fetch is a
// CPAsynchronousFetchRequest and a save a -saveWithCompletionHandler:.
// $metadata is text (a CPString), so +schemaWithData:error: takes the
// string itself.

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>
@import <CoreData/CoreData.j>

@import "../ODataKit/ODataKit.j"
@import "ODataSnapshotTransport.j"
@import "OISCatalogModel.j"

var OISAttribute = function(/* CPString */ name, /* CPAttributeType */ type)
{
    var attr = [[CPAttributeDescription alloc] init];

    [attr setName:name];
    [attr setAttributeType:type];
    [attr setOptional:YES];

    return attr;
};

var OISZooModel = function(/* CPArray */ extraAnimalAttributes)
{
    var animal = [[CPEntityDescription alloc] init];

    [animal setName:@"Animal"];
    [animal setManagedObjectClassName:@"CPManagedObject"];

    var lion = [[CPEntityDescription alloc] init];

    [lion setName:@"Lion"];
    [lion setManagedObjectClassName:@"CPManagedObject"];

    var keeper = [[CPEntityDescription alloc] init];

    [keeper setName:@"Keeper"];
    [keeper setManagedObjectClassName:@"CPManagedObject"];

    var keeperOf = [[CPRelationshipDescription alloc] init];

    [keeperOf setName:@"keeper"];
    [keeperOf setDestinationEntity:keeper];
    [keeperOf setMinCount:0];
    [keeperOf setMaxCount:1];
    [keeperOf setOptional:YES];

    var animals = [[CPRelationshipDescription alloc] init];

    [animals setName:@"animals"];
    [animals setDestinationEntity:animal];
    [animals setMinCount:0];
    [animals setMaxCount:0];
    [animals setOptional:YES];
    [keeperOf setInverseRelationship:animals];
    [animals setInverseRelationship:keeperOf];

    var animalProperties = [OISAttribute(@"id", CPInteger32AttributeType), OISAttribute(@"name", CPStringAttributeType),
                            OISAttribute(@"diet", CPStringAttributeType), OISAttribute(@"features", CPInteger32AttributeType),
                            OISAttribute(@"born", CPDateAttributeType), OISAttribute(@"home", CPTransformableAttributeType),
                            OISAttribute(@"nicknames", CPTransformableAttributeType),
                            OISAttribute(@"pastHomes", CPTransformableAttributeType), keeperOf];

    [animalProperties addObjectsFromArray:extraAnimalAttributes || []];
    [animal setProperties:animalProperties];
    [lion setProperties:[OISAttribute(@"maxRoar", CPInteger32AttributeType)]];
    [keeper setProperties:[OISAttribute(@"code", CPStringAttributeType), OISAttribute(@"name", CPStringAttributeType), animals]];
    [animal setSubentities:[lion]];

    var model = [[CPManagedObjectModel alloc] init];

    [model setEntities:[animal, lion, keeper]];

    return model;
};

// PORT: the two documents ODataSchemaTests.m declares among its methods
// (OISAnnotatedCSDL before -testAnnotations, OIS401CSDL before
// -testReadsAny401CSDL) are declared here, ahead of the class.

// CSDL section 14: inline and targeted, under a vocabulary's own alias or
// another, with qualifiers, records, collections, paths and a dynamic
// expression.
var OISAnnotatedCSDL =
    @"<?xml version=\"1.0\"?>" +
    @"<edmx:Edmx xmlns:edmx=\"http://docs.oasis-open.org/odata/ns/edmx\" Version=\"4.01\">" +
    @"<edmx:Reference Uri=\"https://oasis-tcs.github.io/odata-vocabularies/vocabularies/Org.OData.Core.V1.xml\">" +
    @"<edmx:Include Namespace=\"Org.OData.Core.V1\" Alias=\"C\"/></edmx:Reference>" +
    @"<edmx:Reference Uri=\"https://oasis-tcs.github.io/odata-vocabularies/vocabularies/Org.OData.Validation.V1.xml\">" +
    @"<edmx:Include Namespace=\"Org.OData.Validation.V1\" Alias=\"Validation\"/></edmx:Reference>" +
    @"<edmx:DataServices><Schema xmlns=\"http://docs.oasis-open.org/odata/ns/edm\" Namespace=\"Shop\" Alias=\"Self\">" +
    @"<EntityType Name=\"Product\">" +
    @"<Annotation Term=\"C.Description\" String=\"Something for sale\"/>" +
    @"<Key><PropertyRef Name=\"ID\"/></Key>" +
    @"<Property Name=\"ID\" Type=\"Edm.Int32\" Nullable=\"false\"><Annotation Term=\"C.Computed\"/></Property>" +
    @"<Property Name=\"Name\" Type=\"Edm.String\" MaxLength=\"40\">" +
    @"<Annotation Term=\"C.Description\" String=\"The name\"/>" +
    @"<Annotation Term=\"C.Description\" Qualifier=\"fr\" String=\"Le nom\"/>" +
    @"<Annotation Term=\"Validation.Pattern\" String=\"^[A-Z]\"/>" +
    @"<Annotation Term=\"C.Permissions\" EnumMember=\"C.Permission/Read C.Permission/Write\"/>" +
    @"</Property>" +
    @"<Property Name=\"Price\" Type=\"Edm.Decimal\">" +
    @"<Annotation Term=\"Validation.Minimum\" Decimal=\"0\"><Annotation Term=\"Validation.Exclusive\" Bool=\"true\"/></Annotation>" +
    @"<Annotation Term=\"Validation.Maximum\"><Decimal>100.5</Decimal></Annotation>" +
    @"<Annotation Term=\"C.Description\" Qualifier=\"dyn\"><If><Path>IsNew</Path><String>new</String><String>old</String></If></Annotation>" +
    @"</Property>" +
    @"</EntityType>" +
    @"<EntityType Name=\"Special\" BaseType=\"Self.Product\"/>" +
    @"<EnumType Name=\"Colour\"><Member Name=\"Red\" Value=\"1\"><Annotation Term=\"C.Description\" String=\"Warm\"/></Member></EnumType>" +
    @"<EntityContainer Name=\"Container\">" +
    @"<Annotation Term=\"Org.OData.Capabilities.V1.KeyAsSegmentSupported\"/>" +
    @"<EntitySet Name=\"Products\" EntityType=\"Self.Product\"/>" +
    @"</EntityContainer>" +
    @"<Annotations Target=\"Self.Product/Name\"><Annotation Term=\"C.LongDescription\"><String>Long text</String></Annotation></Annotations>" +
    @"<Annotations Target=\"Self.Container/Products\">" +
    @"<Annotation Term=\"Org.OData.Capabilities.V1.InsertRestrictions\"><Record>" +
    @"<PropertyValue Property=\"Insertable\" Bool=\"false\"/>" +
    @"<PropertyValue Property=\"NonInsertableProperties\"><Collection><PropertyPath>ID</PropertyPath><PropertyPath>Name</PropertyPath></Collection></PropertyValue>" +
    @"</Record></Annotation>" +
    @"</Annotations>" +
    @"</Schema></edmx:DataServices></edmx:Edmx>";

// What 4.01 CSDL adds to 4.0: Edm.Untyped and the abstract Edm types as
// property types, Scale variable and floating, SRID, key aliases for a
// complex key member, a nullable singleton, entity sets left out of the
// service document, an enumeration over Edm.Int64, ContainsTarget with
// OnDelete, action overloads with EntitySetPath, terms of its own, and
// annotations built of UrlRef, LabeledElement and Apply.
var OIS401CSDL =
    @"<edmx:Edmx Version=\"4.01\" xmlns:edmx=\"http://docs.oasis-open.org/odata/ns/edmx\">" +
    @"<edmx:Reference Uri=\"https://oasis-tcs.github.io/odata-vocabularies/vocabularies/Org.OData.Core.V1.xml\">" +
    @"<edmx:Include Namespace=\"Org.OData.Core.V1\" Alias=\"Core\"/>" +
    @"<edmx:IncludeAnnotations TermNamespace=\"Org.OData.Core.V1\" Qualifier=\"Tablet\"/></edmx:Reference>" +
    @"<edmx:DataServices><Schema Namespace=\"Shop\" Alias=\"S\" xmlns=\"http://docs.oasis-open.org/odata/ns/edm\">" +
    @"<Term Name=\"Rating\" Type=\"Edm.Int32\" AppliesTo=\"EntityType Property\" Nullable=\"false\" DefaultValue=\"3\"/>" +
    @"<TypeDefinition Name=\"Weight\" UnderlyingType=\"Edm.Decimal\" Precision=\"10\" Scale=\"variable\">" +
    @"<Annotation Term=\"Core.Description\" String=\"kg\"/></TypeDefinition>" +
    @"<EnumType Name=\"Size\" UnderlyingType=\"Edm.Int64\" IsFlags=\"true\">" +
    @"<Member Name=\"Small\" Value=\"1\"/><Member Name=\"Large\" Value=\"4294967296\"/></EnumType>" +
    @"<ComplexType Name=\"Address\" OpenType=\"true\"><Property Name=\"Zip\" Type=\"Edm.String\" Nullable=\"false\"/>" +
    @"<Property Name=\"Where\" Type=\"Edm.GeographyPoint\" SRID=\"variable\"/></ComplexType>" +
    @"<EntityType Name=\"Store\"><Key><PropertyRef Name=\"Address/Zip\" Alias=\"Zip\"/></Key>" +
    @"<Property Name=\"Address\" Type=\"S.Address\" Nullable=\"false\"/>" +
    @"<Property Name=\"Extra\" Type=\"Edm.Untyped\"/>" +
    @"<Property Name=\"Anything\" Type=\"Edm.PrimitiveType\"/>" +
    @"<Property Name=\"Tags\" Type=\"Collection(Edm.String)\" Nullable=\"true\"/>" +
    @"<Property Name=\"Ratio\" Type=\"Edm.Decimal\" Scale=\"floating\" Precision=\"7\"/>" +
    @"<Property Name=\"Weight\" Type=\"S.Weight\"/>" +
    @"<Property Name=\"Size\" Type=\"S.Size\"/>" +
    @"<Property Name=\"Opened\" Type=\"Edm.DateTimeOffset\" Precision=\"3\"/>" +
    @"<NavigationProperty Name=\"Shelves\" Type=\"Collection(S.Shelf)\" ContainsTarget=\"true\"><OnDelete Action=\"Cascade\"/></NavigationProperty>" +
    @"<Annotation Term=\"S.Rating\" Int=\"5\"/>" +
    @"<Annotation Term=\"Core.LongDescription\"><Apply Function=\"odata.concat\"><String>Store </String><Path>Address/Zip</Path></Apply></Annotation>" +
    @"</EntityType>" +
    @"<EntityType Name=\"Shelf\"><Key><PropertyRef Name=\"Id\"/></Key><Property Name=\"Id\" Type=\"Edm.Int32\" Nullable=\"false\"/>" +
    @"<Property Name=\"Anything\" Type=\"Edm.ComplexType\"/></EntityType>" +
    @"<Action Name=\"Restock\" IsBound=\"true\" EntitySetPath=\"store/Shelves\"><Parameter Name=\"store\" Type=\"S.Store\"/>" +
    @"<ReturnType Type=\"Collection(S.Shelf)\" Nullable=\"false\"/></Action>" +
    @"<Action Name=\"Restock\" IsBound=\"true\"><Parameter Name=\"stores\" Type=\"Collection(S.Store)\"/>" +
    @"<Parameter Name=\"size\" Type=\"S.Size\" Nullable=\"true\"><Annotation Term=\"Core.OptionalParameter\"/></Parameter></Action>" +
    @"<Function Name=\"Nearest\" IsComposable=\"true\"><Parameter Name=\"at\" Type=\"Edm.GeographyPoint\"/>" +
    @"<ReturnType Type=\"S.Store\" Nullable=\"true\"/></Function>" +
    @"<EntityContainer Name=\"Container\">" +
    @"<EntitySet Name=\"Stores\" EntityType=\"S.Store\"/>" +
    @"<EntitySet Name=\"Hidden\" EntityType=\"S.Shelf\" IncludeInServiceDocument=\"false\"/>" +
    @"<Singleton Name=\"Flagship\" Type=\"S.Store\" Nullable=\"true\"/>" +
    @"<FunctionImport Name=\"Nearest\" Function=\"S.Nearest\" EntitySet=\"Stores\" IncludeInServiceDocument=\"true\"/>" +
    @"<Annotation Term=\"Core.ODataVersions\" String=\"4.0 4.01\"/>" +
    @"<Annotation Term=\"Core.Links\"><Collection><Record><PropertyValue Property=\"rel\" String=\"help\"/>" +
    @"<PropertyValue Property=\"href\"><UrlRef><String>https://example.test/help</String></UrlRef></PropertyValue></Record></Collection></Annotation>" +
    @"<Annotation Term=\"Core.Description\"><LabeledElement Name=\"Label\"><String>The shop</String></LabeledElement></Annotation>" +
    @"</EntityContainer></Schema></edmx:DataServices></edmx:Edmx>";

// What a schema knows, to compare two readings of one document.
var OISSchemaFacts = function(schema)
{
    var facts = [CPMutableDictionary dictionary],
        names = [[schema entityTypes] allKeys];

    [facts setObject:[schema version] || @"" forKey:@"version"];
    [facts setObject:[schema entitySets] || @{} forKey:@"sets"];
    [facts setObject:[schema containerName] || @"" forKey:@"container"];

    for (var i = 0; i < [names count]; i++)
    {
        var type = [[schema entityTypes] objectForKey:names[i]],
            t = [CPMutableDictionary dictionary],
            properties = [[type declaredProperties] allKeys],
            navigations = [[type declaredNavigationProperties] allKeys];

        [t setObject:[schema keyOfEntityType:type] forKey:@"key"];
        [t setObject:[type baseType] || @"" forKey:@"base"];
        [t setObject:!![type isAbstract] forKey:@"abstract"];
        [t setObject:!![type hasStream] forKey:@"stream"];

        for (var j = 0; j < [properties count]; j++)
        {
            var property = [[type declaredProperties] objectForKey:properties[j]];

            [t setObject:[CPString stringWithFormat:@"%@ %d %@", [property type], [property nullable] ? 1 : 0, [property maxLength]] forKey:properties[j]];
        }

        for (var j = 0; j < [navigations count]; j++)
        {
            var navigation = [[type declaredNavigationProperties] objectForKey:navigations[j]];

            [t setObject:[CPString stringWithFormat:@"%@ %d %@ %d", [navigation type], [navigation isCollection] ? 1 : 0, [navigation partner], [navigation containsTarget] ? 1 : 0]
                  forKey:navigations[j]];
        }

        [facts setObject:t forKey:names[i]];
    }

    names = [[schema enumTypes] allKeys];

    for (var i = 0; i < [names count]; i++)
        [facts setObject:[[[schema enumTypes] objectForKey:names[i]] values] forKey:names[i]];

    names = [[schema complexTypes] allKeys];

    for (var i = 0; i < [names count]; i++)
    {
        var t = [CPMutableDictionary dictionary],
            declared = [[[schema complexTypes] objectForKey:names[i]] declaredProperties],
            properties = [declared allKeys];

        for (var j = 0; j < [properties count]; j++)
            [t setObject:[[declared objectForKey:properties[j]] type] forKey:properties[j]];

        [facts setObject:t forKey:names[i]];
    }

    names = [[schema operations] allKeys];

    for (var i = 0; i < [names count]; i++)
    {
        var overloads = [],
            operations = [[schema operations] objectForKey:names[i]];

        for (var j = 0; j < [operations count]; j++)
        {
            var operation = operations[j];

            overloads.push([CPString stringWithFormat:@"%d %d %@ %@", [operation isAction] ? 1 : 0, [operation isBound] ? 1 : 0, [operation returnType],
                            [[[operation parameters] valueForKey:@"name"] componentsJoinedByString:@","]]);
        }

        [facts setObject:[overloads sortedArrayUsingSelector:@selector(compare:)] forKey:names[i]];
    }

    [facts setObject:[[[schema operationImports] allKeys] sortedArrayUsingSelector:@selector(compare:)] forKey:@"imports"];
    // CAPPUCCINO: a CPDecimalNumber and a plain number of the same value are
    // not -isEqual: (a Decimal="0" is the one read from XML, and the other
    // read from JSON's 0), so the annotations are compared as they describe
    // themselves.
    [facts setObject:[([schema annotations] || @{}) description] forKey:@"annotations"];

    return facts;
};

@implementation ODataSchemaTest : OJTestCase
{
    ODataSnapshotTransport _transport;
    ODataIncrementalStore  _store;
    CPManagedObjectContext _context;
    CPError                _lastError;
}

- (CPURL)zooRoot
{
    return [CPURL URLWithString:@"https://zoo.test/Zoo.svc/"];
}

// PORT: the store is added with a description; its answer comes once the
// transport has delivered $metadata.
- (ODataIncrementalStore)openZoo:(CPManagedObjectModel)model options:(CPDictionary)options error:(@ref)error
{
    var psc = [[CPPersistentStoreCoordinator alloc] initWithManagedObjectModel:model],
        description = [CPPersistentStoreDescription persistentStoreDescriptionWithURL:[self zooRoot]],
        keys = options ? [options allKeys] : [],
        added = NO,
        failure = nil;

    [description setType:[ODataIncrementalStore storeType]];
    [description setOption:_transport forKey:ODataIncrementalStoreTransportOption];

    for (var i = 0; i < keys.length; i++)
        [description setOption:[options objectForKey:keys[i]] forKey:keys[i]];

    [psc addPersistentStoreWithDescription:description completionHandler:function(aDescription, addError)
    {
        added = YES;
        failure = addError;
    }];
    [_transport deliver];
    [self assertTrue:added message:@"the store did not answer"];

    if (failure)
    {
        if (error)
            @deref(error) = failure;

        return nil;
    }

    var store = [[psc persistentStores] firstObject];

    if (store)
    {
        _context = [[CPManagedObjectContext alloc] initWithConcurrencyType:CPMainQueueConcurrencyType];
        [_context setPersistentStoreCoordinator:psc];
    }

    return store;
}

- (void)setUp
{
    [ODataIncrementalStore registerStore];

    var error = nil;

    _transport = [[ODataSnapshotTransport alloc] initWithDirectory:OISSnapshotDirectory() + @"/Zoo"
                                                       serviceRoot:[self zooRoot] error:@ref(error)];
    [self assertNotNull:_transport message:[error description]];
    _store = [self openZoo:OISZooModel(nil) options:nil error:@ref(error)];
    [self assertNotNull:_store message:[error description]];
    _lastError = nil;
}

- (void)tearDown
{
    if (_transport)
        [self assert:[] equals:[_transport refusals]];
}

/* --- port only: asking as ODataKit's tests ask ------------------------ */

- (void)assertHit:(CPString)name
{
    [self assertTrue:[[_transport hits] containsObject:name] message:name + @" not among " + [[_transport hits] description]];
}

/* nil when saved, or the error. */
- (CPError)trySave
{
    var answer = @"nothing";

    [_context saveWithCompletionHandler:function(error)
    {
        answer = error;
    }];
    [_transport deliver];
    [self assertFalse:answer === @"nothing" message:@"the save did not end"];

    return answer;
}

/* ---------------------------------------------------------------------- */

- (CPArray)fetch:(CPString)entity where:(CPPredicate)predicate
{
    var fetch = [CPFetchRequest fetchRequestWithEntityName:entity],
        rows = nil;

    [fetch setPredicate:predicate];
    [fetch setSortDescriptors:nil];
    _lastError = nil;
    [_context executeRequest:[[CPAsynchronousFetchRequest alloc] initWithFetchRequest:fetch completionBlock:function(result)
    {
        rows = [result finalResult];
        _lastError = [result operationError];
    }] error:nil];
    [_transport deliver];
    [self assertNotNull:rows message:[_lastError description]];

    return rows;
}

#pragma mark - Reading CSDL

- (void)testReadsTypesKeysSetsAndEnumerations
{
    var schema = [_store schema];

    [self assertNotNull:schema];

    var lion = [schema entityTypeNamed:@"Self.Lion"];

    [self assert:@"Zoo.Lion" equals:[lion qualifiedName]];
    [self assert:@"Zoo.Animal" equals:[lion baseType] message:@"the alias resolves"];
    [self assert:[@"Id"] equals:[schema keyOfEntityType:lion] message:@"a derived type has its base's key"];
    [self assert:@"Edm.String" equals:[[schema property:@"Name" ofEntityType:lion] type]];
    [self assert:@"Zoo.Diet" equals:[[schema property:@"Diet" ofEntityType:lion] type]];
    [self assert:@"Animals" equals:[schema entitySetForEntityType:lion]];
    [self assert:@"Zoo.Keeper" equals:[[schema entitySets] objectForKey:@"Staff"]];

    var animals = [schema navigationProperty:@"Animals" ofEntityType:[schema entityTypeNamed:@"Zoo.Keeper"]];

    [self assertTrue:[animals isCollection]];
    [self assert:@"Zoo.Animal" equals:[animals type]];

    var features = [schema enumTypeNamed:@"Zoo.Features"];

    [self assertTrue:[features isFlags]];
    [self assert:4 equals:[[features values] objectForKey:@"Mane"]];
    [self assertNull:[schema entityTypeNamed:@"Zoo.Enclosure"] message:@"a complex type is not an entity type"];
}

- (void)testReadsComplexTypesCollectionsAndTypeDefinitions
{
    var schema = [_store schema],
        aviary = [schema complexTypeNamed:@"Self.Aviary"];

    [self assert:@"Zoo.Enclosure" equals:[aviary baseType]];
    [self assert:@"Edm.String" equals:[[schema property:@"Zone" ofComplexType:aviary] type] message:@"inherited"];
    [self assert:@"Edm.Decimal" equals:[[schema property:@"Area" ofComplexType:aviary] type] message:@"a type definition is its underlying type"];
    [self assert:4 equals:[[schema propertiesOfComplexType:aviary] count]];

    var animal = [schema entityTypeNamed:@"Zoo.Animal"],
        pastHomes = [schema property:@"PastHomes" ofEntityType:animal];

    [self assertTrue:[pastHomes isCollection]];
    [self assert:@"Collection(Zoo.Enclosure)" equals:[pastHomes type] message:@"the alias resolves inside Collection()"];
    [self assert:@"Zoo.Enclosure" equals:[pastHomes elementType]];
}

- (void)testKeyAsSegmentSupportIsReadFromTheContainer
{
    [self assertFalse:[[_store schema] keyAsSegmentSupported]];
    [self assert:@"4.0" equals:[[_store schema] version]];

    var xml = @"<edmx:Edmx Version=\"4.0\" xmlns:edmx=\"http://docs.oasis-open.org/odata/ns/edmx\">" +
              @"<edmx:Reference Uri=\"https://oasis-tcs.github.io/odata-vocabularies/vocabularies/Org.OData.Capabilities.V1.xml\">" +
              @"<edmx:Include Namespace=\"Org.OData.Capabilities.V1\" Alias=\"Capabilities\"/></edmx:Reference>" +
              @"<edmx:DataServices><Schema Namespace=\"S\" xmlns=\"http://docs.oasis-open.org/odata/ns/edm\">" +
              @"<EntityType Name=\"T\"><Key><PropertyRef Name=\"Id\"/></Key><Property Name=\"Id\" Type=\"Edm.Int32\"/></EntityType>" +
              @"<EntityContainer Name=\"C\"><EntitySet Name=\"Ts\" EntityType=\"S.T\"/>" +
              @"<Annotation Term=\"Capabilities.KeyAsSegmentSupported\"/></EntityContainer></Schema></edmx:DataServices></edmx:Edmx>",
        schema = [ODataSchema schemaWithData:xml error:nil];

    [self assertTrue:[schema keyAsSegmentSupported]];

    var off = [xml stringByReplacingOccurrencesOfString:@"KeyAsSegmentSupported\"/>" withString:@"KeyAsSegmentSupported\" Bool=\"false\"/>"],
        offSchema = [ODataSchema schemaWithData:off error:nil];

    [self assertNotNull:offSchema];
    [self assertFalse:[offSchema keyAsSegmentSupported]];
}

// LATER: the store - a fetch of Animals fails before any row is read:
// ODataIncrementalStore.j hands the value coder a complex value (Home, an
// Edm.ComplexType known from the schema) as the plain JavaScript object
// JSON.parse gave it, and ODataValue.j's -decode:edm:typeName:... reads a
// CPDictionary there ("Cannot read properties of undefined (reading
// 'method_msgSend')"). Neither file is this test's.
- (void)testKeyAsSegmentAddressesEntitiesByKeySegments
{
    var error = nil,
        options = [CPDictionary dictionaryWithObject:YES forKey:ODataIncrementalStoreKeyAsSegmentOption],
        store = [self openZoo:OISZooModel(nil) options:options error:@ref(error)];

    [self assertNotNull:store message:[error description]];

    var zebra = [self animalNamed:@"Zebra" in:[self fetch:@"Animal" where:nil]];

    [zebra setValue:@"Zed" forKey:@"name"];
    error = [self trySave];
    [self assertNull:error message:[error description]];
    [self assertHit:@"zebra-rename-segment.json"];
}

- (void)testUnreadableMetadataIsNoSchema
{
    var error = nil;

    [self assertNull:[ODataSchema schemaWithData:@"<html>not metadata</html>" error:@ref(error)]];
    [self assertNotNull:error];
}

#pragma mark - What the model leaves unsaid

- (void)testKeysSetsAndTypesComeFromTheSchema
{
    var entities = [[[_context persistentStoreCoordinator] managedObjectModel] entitiesByName],
        keeper = [entities objectForKey:@"Keeper"],
        mapper = [[ODataPropertyMapper alloc] init];

    [mapper setSchema:[_store schema]];

    var keyAttributes = [mapper keyAttributesForEntity:keeper],
        keyNames = [];

    for (var i = 0; i < [keyAttributes count]; i++)
        keyNames.push([keyAttributes[i] name]);

    [self assert:[@"code"] equals:keyNames];
    [self assert:@"Staff" equals:[mapper entitySetForEntity:keeper]];

    var animal = [entities objectForKey:@"Animal"];

    [self assert:ODataEdmDate equals:[[mapper values] edmTypeOfAttribute:[[animal attributesByName] objectForKey:@"born"]]];
    [self assert:ODataEdmEnum equals:[[mapper values] edmTypeOfAttribute:[[animal attributesByName] objectForKey:@"diet"]]];
    [self assert:[] equals:[_store metadataProblems]];

    // The entity's type is kept, and a new schema forgets it.
    var first = [mapper qualifiedTypeForEntity:keeper];

    [self assertNotNull:first];
    [self assert:first equals:[mapper qualifiedTypeForEntity:keeper]];

    var other = @"<edmx:Edmx Version=\"4.0\" xmlns:edmx=\"http://docs.oasis-open.org/odata/ns/edmx\">" +
                @"<edmx:DataServices><Schema Namespace=\"Other\" xmlns=\"http://docs.oasis-open.org/odata/ns/edm\">" +
                @"<EntityType Name=\"Keeper\"><Key><PropertyRef Name=\"code\"/></Key><Property Name=\"code\" Type=\"Edm.String\"/></EntityType>" +
                @"<EntityContainer Name=\"C\"><EntitySet Name=\"Keepers\" EntityType=\"Other.Keeper\"/></EntityContainer>" +
                @"</Schema></edmx:DataServices></edmx:Edmx>";

    [mapper setSchema:[ODataSchema schemaWithData:other error:nil]];
    [self assert:@"Other.Keeper" equals:[mapper qualifiedTypeForEntity:keeper]];
    [mapper setSchema:[_store schema]];
    [self assert:first equals:[mapper qualifiedTypeForEntity:keeper]];

    var staff = [self fetch:@"Keeper" where:nil];

    [self assert:1 equals:[staff count]];
    [self assert:@"Ann" equals:[[staff firstObject] valueForKey:@"name"]];
}

// LATER: the store - a fetch of Animals fails before any row is read:
// ODataIncrementalStore.j hands the value coder a complex value (Home, an
// Edm.ComplexType known from the schema) as the plain JavaScript object
// JSON.parse gave it, and ODataValue.j's -decode:edm:typeName:... reads a
// CPDictionary there ("Cannot read properties of undefined (reading
// 'method_msgSend')"). Neither file is this test's.
- (void)testRowsOfADerivedTypeAreObjectsOfTheSubentity
{
    var animals = [self fetch:@"Animal" where:nil];

    [self assert:3 equals:[animals count]];

    var leo = nil,
        okapi = nil;

    for (var i = 0; i < [animals count]; i++)
    {
        var animal = animals[i];

        if ([[animal valueForKey:@"name"] isEqual:@"Leo"])
            leo = animal;

        if ([[animal valueForKey:@"name"] isEqual:@"Okapi"])
            okapi = animal;
    }

    [self assert:@"Lion" equals:[[leo entity] name]];
    [self assert:114 equals:[leo valueForKey:@"maxRoar"]];
    [self assert:@"Carnivore" equals:[leo valueForKey:@"diet"] message:@"an enumeration on a String attribute is its member name"];
    [self assert:4 equals:[leo valueForKey:@"features"] message:@"on an integer attribute, its value"];
    [self assert:3 equals:[okapi valueForKey:@"features"] message:@"flags: Stripes, Spots"];
    [self assert:@"2018-02-11" equals:ODataDateString([leo valueForKey:@"born"]) message:@"an Edm.Date, known from the schema"];
    /* PORT: the keeper's row is asked for when first read, and arrives. */
    [[leo valueForKey:@"keeper"] valueForKey:@"code"];
    [_transport deliver];
    [self assert:@"K1" equals:[[leo valueForKey:@"keeper"] valueForKey:@"code"] || @""];
    [self assertNull:[okapi valueForKey:@"keeper"]];
}

- (void)testFetchingASubentityCastsTheType
{
    var lions = [self fetch:@"Lion" where:nil];

    [self assert:2 equals:[lions count] message:@"two pages, the second from a 4.01 @nextLink"];
    [self assertHit:@"lions.json"];
    [self assertHit:@"lions-2.json"];

    for (var i = 0; i < [lions count]; i++)
        [self assert:@"Lion" equals:[[lions[i] entity] name]];
}

- (void)testEnumerationLiteralsAreQualified
{
    var carnivores = [self fetch:@"Animal" where:[CPPredicate predicateWithFormat:@"diet == %@", @"Carnivore"]];

    [self assert:1 equals:[carnivores count]];

    var manes = [self fetch:@"Animal" where:[CPPredicate predicateWithFormat:@"features == 4"]];

    [self assert:1 equals:[manes count]];
    [self assertHit:@"carnivores.json"];
    [self assertHit:@"manes.json"];
}

- (void)testANewObjectOfADerivedTypeSaysSo
{
    var nala = [CPEntityDescription insertNewObjectForEntityForName:@"Lion" inManagedObjectContext:_context];

    [nala setValue:@"Nala" forKey:@"name"];
    [nala setValue:@"Carnivore" forKey:@"diet"];
    [nala setValue:2 forKey:@"features"];
    [nala setValue:ODataDateFromString(@"2021-06-01") forKey:@"born"];
    [nala setValue:100 forKey:@"maxRoar"];

    var error = [self trySave];

    [self assertNull:error message:[error description]];
    [self assertHit:@"lion-create.json"];
    [self assert:@"Lion" equals:[[nala entity] name]];
}

#pragma mark - Complex values and collections

- (CPManagedObject)animalNamed:(CPString)name in:(CPArray)animals
{
    for (var i = 0; i < [animals count]; i++)
    {
        if ([[animals[i] valueForKey:@"name"] isEqual:name])
            return animals[i];
    }

    return nil;
}

// LATER: the store - a fetch of Animals fails before any row is read:
// ODataIncrementalStore.j hands the value coder a complex value (Home, an
// Edm.ComplexType known from the schema) as the plain JavaScript object
// JSON.parse gave it, and ODataValue.j's -decode:edm:typeName:... reads a
// CPDictionary there ("Cannot read properties of undefined (reading
// 'method_msgSend')"). Neither file is this test's.
- (void)testComplexValuesAndCollectionsAreDictionariesAndArrays
{
    var animals = [self fetch:@"Animal" where:nil],
        home = [[self animalNamed:@"Zebra" in:animals] valueForKey:@"home"];

    [self assertTrue:[home isKindOfClass:[CPDictionary class]]];
    [self assert:@"Savanna" equals:[home objectForKey:@"Zone"]];
    [self assert:@"2015-03-01" equals:ODataDateString([home objectForKey:@"Opened"]) message:@"members are read by their types"];
    [self assert:[CPDecimalNumber decimalNumberWithString:@"1200.5"] equals:[home objectForKey:@"Area"]];
    [self assertTrue:[[home objectForKey:@"Area"] isKindOfClass:[CPDecimalNumber class]]];
    [self assert:[@"Stripes"] equals:[[self animalNamed:@"Zebra" in:animals] valueForKey:@"nicknames"]];

    var leo = [self animalNamed:@"Leo" in:animals];

    [self assert:[@"King", @"Simba"] equals:[leo valueForKey:@"nicknames"]];

    var pastHomes = [leo valueForKey:@"pastHomes"];

    [self assert:1 equals:[pastHomes count]];
    [self assert:@"2018-03-01" equals:ODataDateString([[pastHomes firstObject] objectForKey:@"Opened"])];

    var okapi = [self animalNamed:@"Okapi" in:animals],
        aviary = [okapi valueForKey:@"home"];

    [self assert:@"#Zoo.Aviary" equals:[aviary objectForKey:@"@odata.type"] message:@"a derived complex value keeps its type"];
    [self assert:12.5 equals:[aviary objectForKey:@"Height"] message:@"and its own members"];
    [self assert:[CPNull null] equals:[aviary objectForKey:@"Opened"] message:@"null members stay"];
    [self assert:[] equals:[okapi valueForKey:@"nicknames"]];
    [self assertNull:[okapi valueForKey:@"pastHomes"]];
}

// LATER: the store - a fetch of Animals fails before any row is read:
// ODataIncrementalStore.j hands the value coder a complex value (Home, an
// Edm.ComplexType known from the schema) as the plain JavaScript object
// JSON.parse gave it, and ODataValue.j's -decode:edm:typeName:... reads a
// CPDictionary there ("Cannot read properties of undefined (reading
// 'method_msgSend')"). Neither file is this test's.
- (void)testPredicatesReachIntoComplexValuesAndCollections
{
    var predicate = [CPPredicate predicateWithFormat:@"home.zone == %@ AND ANY nicknames == %@ AND ANY pastHomes.opened < %@",
                                                     @"Pride Rock", @"King", ODataDateFromString(@"2018-06-01")],
        animals = [self fetch:@"Animal" where:predicate];

    [self assert:1 equals:[animals count]];
    [self assertHit:@"animals-structured-filter.json"];
}

// LATER: the store - a fetch of Animals fails before any row is read:
// ODataIncrementalStore.j hands the value coder a complex value (Home, an
// Edm.ComplexType known from the schema) as the plain JavaScript object
// JSON.parse gave it, and ODataValue.j's -decode:edm:typeName:... reads a
// CPDictionary there ("Cannot read properties of undefined (reading
// 'method_msgSend')"). Neither file is this test's.
- (void)testAChangedComplexValueIsWrittenWhole
{
    var zebra = [self animalNamed:@"Zebra" in:[self fetch:@"Animal" where:nil]],
        home = [[zebra valueForKey:@"home"] mutableCopy];

    [home setObject:@"Savanna North" forKey:@"Zone"];
    [home setObject:[CPDecimalNumber decimalNumberWithString:@"1250"] forKey:@"Area"];
    [zebra setValue:home forKey:@"home"];
    [zebra setValue:[@"Stripes", @"Zed"] forKey:@"nicknames"];

    var error = [self trySave];

    [self assertNull:error message:[error description]];
    [self assertHit:@"zebra-rehome.json"];
}

#pragma mark - A model that does not match

- (void)testMismatchesAreReported
{
    var error = nil,
        wingspan = OISAttribute(@"wingspan", CPDoubleAttributeType),
        store = [self openZoo:OISZooModel([wingspan]) options:nil error:@ref(error)];

    [self assertNotNull:store message:[error description]];
    // Once, on Animal, though Lion inherits it.
    [self assert:1 equals:[[store metadataProblems] count] message:[[store metadataProblems] description]];
    [self assertTrue:[[store metadataProblems] firstObject].indexOf(@"Animal.wingspan") >= 0 message:[[store metadataProblems] description]];
}

- (void)testRequireMatchingModelFailsTheOpen
{
    var error = nil,
        options = [CPDictionary dictionaryWithObject:YES forKey:ODataIncrementalStoreRequireMatchingModelOption],
        store = [self openZoo:OISZooModel([OISAttribute(@"wingspan", CPDoubleAttributeType)]) options:options error:@ref(error)];

    [self assertNull:store];

    var cause = [[error userInfo] objectForKey:CPUnderlyingErrorKey] || error;

    [self assertTrue:([cause localizedDescription] || @"").indexOf(@"wingspan") >= 0 message:[error description]];
}

#pragma mark Annotations

- (void)testAnnotations
{
    var error = nil,
        schema = [ODataSchema schemaWithData:OISAnnotatedCSDL error:@ref(error)];

    [self assertNotNull:schema message:[error description]];

    [self assert:@"Something for sale" equals:[schema annotation:@"Core.Description" forTarget:@"Shop.Product"]];
    [self assert:YES equals:[schema annotation:@"Org.OData.Core.V1.Computed" forTarget:@"Shop.Product/ID"] message:@"a tag is true"];
    [self assert:@"The name" equals:[schema annotation:@"C.Description" forTarget:@"Self.Product/Name"] message:@"the document's alias, both places"];
    [self assert:@"Le nom" equals:[schema annotation:@"Core.Description#fr" forTarget:@"Shop.Product/Name"]];
    [self assert:@"^[A-Z]" equals:[schema annotation:@"Validation.Pattern" forTarget:@"Shop.Product/Name"]];
    [self assert:@"Read,Write" equals:[schema annotation:@"Core.Permissions" forTarget:@"Shop.Product/Name"]];
    [self assert:@"Long text" equals:[schema annotation:@"Core.LongDescription" forTarget:@"Shop.Product/Name"] message:@"targeted"];
    [self assert:[CPDecimalNumber decimalNumberWithString:@"0"] equals:[schema annotation:@"Validation.Minimum" forTarget:@"Shop.Product/Price"]];
    [self assert:[CPDecimalNumber decimalNumberWithString:@"100.5"] equals:[schema annotation:@"Validation.Maximum" forTarget:@"Shop.Product/Price"]];

    var dynamic = [schema annotation:@"Core.Description#dyn" forTarget:@"Shop.Product/Price"];

    [self assert:@{ @"$If": [@{ @"$Path": @"IsNew" }, @"new", @"old"] } equals:dynamic];
    [self assert:@"Warm" equals:[schema annotation:@"Core.Description" forTarget:@"Shop.Colour/Red"]];

    var insert = [schema annotation:@"Capabilities.InsertRestrictions" forTarget:@"Shop.Container/Products"];

    [self assertTrue:[insert objectForKey:@"Insertable"] === NO];
    [self assert:[@{ @"$PropertyPath": @"ID" }, @{ @"$PropertyPath": @"Name" }] equals:[insert objectForKey:@"NonInsertableProperties"]];
    [self assertTrue:[schema keyAsSegmentSupported] message:@"read as any other annotation now"];

    var special = [schema entityTypeNamed:@"Shop.Special"];

    [self assert:YES equals:[schema annotation:@"Core.Computed" forProperty:@"ID" ofEntityType:special] message:@"through the base type"];
    [self assertNull:[schema annotation:@"Core.Computed" forProperty:@"Name" ofEntityType:special]];
    [self assert:YES equals:[schema annotation:@"Validation.Minimum@Validation.Exclusive" forTarget:@"Shop.Product/Price"]
         message:@"an annotation of an annotation, as JSON CSDL keys it"];
    [self assert:4 equals:[[schema annotationsForTarget:@"Shop.Product/Price"] count]];

    var product = [schema entityTypeNamed:@"Shop.Product"];

    [self assert:40 equals:[[schema property:@"Name" ofEntityType:product] maxLength]];
    [self assertNull:[[schema property:@"Price" ofEntityType:product] maxLength]];
}

- (void)testModelsCarryTheVocabularies
{
    // Core in userInfo, Validation as Core Data's own validation: an object
    // that breaks it fails at -save:, before the service is asked.
    var schema = [ODataSchema schemaWithData:OISAnnotatedCSDL error:nil],
        model = [ODataModelBuilder modelWithSchema:schema],
        product = [[model entitiesByName] objectForKey:@"Product"];

    [self assert:@"Something for sale" equals:[[product userInfo] objectForKey:ODataUserInfoDescription]];

    var identifier = [[product attributesByName] objectForKey:@"id"];

    [self assert:@"YES" equals:[[identifier userInfo] objectForKey:ODataUserInfoComputed]];

    var name = [[product attributesByName] objectForKey:@"name"];

    [self assert:@"The name" equals:[[name userInfo] objectForKey:ODataUserInfoDescription]];
    [self assert:@"Read,Write" equals:[[name userInfo] objectForKey:ODataUserInfoPermissions]];
    [self assertNotNull:[[name userInfo] objectForKey:ODataUserInfoAnnotations] message:@"every annotation, for the application"];

    var mapper = [[ODataPropertyMapper alloc] init];

    [self assertTrue:[mapper attributeIsComputed:identifier]];
    [self assertFalse:[mapper attributeIsComputed:name]];

    var coordinator = [[CPPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];

    [coordinator addPersistentStoreWithType:CPInMemoryStoreType configuration:nil URL:nil options:nil error:nil];

    var context = [[CPManagedObjectContext alloc] initWithConcurrencyType:CPMainQueueConcurrencyType];

    [context setPersistentStoreCoordinator:coordinator];

    var item = [CPEntityDescription insertNewObjectForEntityForName:@"Product" inManagedObjectContext:context];

    [item setValue:1 forKey:@"id"];

    var error = nil,
        good = @"Anvil";

    [self assertTrue:[item validateValue:@ref(good) forKey:@"name" error:@ref(error)] message:[error description]];

    var lowercase = @"anvil";

    [self assertFalse:[item validateValue:@ref(lowercase) forKey:@"name" error:nil] message:@"Validation.Pattern ^[A-Z]"];

    var longName = @"A" + new Array(41).join("a");

    [self assertFalse:[item validateValue:@ref(longName) forKey:@"name" error:nil] message:@"MaxLength 40"];

    var zero = [CPDecimalNumber zero],
        some = [CPDecimalNumber decimalNumberWithString:@"50"],
        most = [CPDecimalNumber decimalNumberWithString:@"100.5"],
        more = [CPDecimalNumber decimalNumberWithString:@"100.6"];

    [self assertFalse:[item validateValue:@ref(zero) forKey:@"price" error:nil] message:@"Minimum 0, exclusive"];
    [self assertTrue:[item validateValue:@ref(some) forKey:@"price" error:nil]];
    [self assertTrue:[item validateValue:@ref(most) forKey:@"price" error:nil] message:@"Maximum 100.5, inclusive"];
    [self assertFalse:[item validateValue:@ref(more) forKey:@"price" error:nil]];
}

#pragma mark - OData 4.01 (Part 1 section 13.3, items 16-18)

- (void)testReadsAny401CSDL
{
    var error = nil,
        schema = [ODataSchema schemaWithData:OIS401CSDL error:@ref(error)];

    [self assertNotNull:schema message:[error description]];
    [self assert:@"4.01" equals:[schema version]];

    var store = [schema entityTypeNamed:@"S.Store"];

    [self assert:@"Edm.Untyped" equals:[[schema property:@"Extra" ofEntityType:store] type]];
    [self assert:@"Edm.Decimal" equals:[[schema property:@"Weight" ofEntityType:store] type]];
    [self assert:4294967296 equals:[[[schema enumTypeNamed:@"S.Size"] values] objectForKey:@"Large"]];
    [self assertTrue:[[schema navigationProperty:@"Shelves" ofEntityType:store] containsTarget]];
    [self assert:@"Shop.Shelf" equals:[[schema entitySets] objectForKey:@"Hidden"]];
    [self assert:2 equals:[[[schema operations] objectForKey:@"Shop.Restock"] count] message:@"two overloads"];
    [self assert:5 equals:[schema annotation:@"Shop.Rating" forTarget:@"Shop.Store"]];

    // And a model can be made of it: what Core Data has no type for is left
    // out or kept whole, never a failure.
    var model = [ODataModelBuilder modelWithSchema:schema],
        entity = [[model entitiesByName] objectForKey:@"Store"];

    [self assertNotNull:entity];
    [self assertNotNull:[[entity attributesByName] objectForKey:@"size"]];
    [self assertNotNull:[[model entitiesByName] objectForKey:@"Shelf"]];
}

- (void)testTheServiceSaysWhichVersionsItSpeaks
{
    var csdl = function(/* CPString */ edmx, /* CPString */ annotation)
    {
        return @"<edmx:Edmx Version=\"" + edmx + @"\" xmlns:edmx=\"http://docs.oasis-open.org/odata/ns/edmx\">" +
               @"<edmx:DataServices><Schema Namespace=\"S\" xmlns=\"http://docs.oasis-open.org/odata/ns/edm\">" +
               @"<EntityType Name=\"T\"><Key><PropertyRef Name=\"Id\"/></Key><Property Name=\"Id\" Type=\"Edm.Int32\"/></EntityType>" +
               @"<EntityContainer Name=\"C\"><EntitySet Name=\"Ts\" EntityType=\"S.T\"/>" + annotation + @"</EntityContainer>" +
               @"</Schema></edmx:DataServices></edmx:Edmx>";
    };
    var read = function(/* CPString */ xml)
    {
        return [ODataSchema schemaWithData:xml error:nil];
    };

    [self assert:@"4.0" equals:[read(csdl(@"4.0", @"")) version]];
    [self assert:@"4.01" equals:[read(csdl(@"4.0", @"<Annotation Term=\"Org.OData.Core.V1.ODataVersions\" String=\"4.0 4.01\"/>")) version]
         message:@"4.0 CSDL, and the service speaks 4.01 too"];
    [self assert:@"4.0" equals:[read(csdl(@"4.01", @"<Annotation Term=\"Org.OData.Core.V1.ODataVersions\" String=\"4.0\"/>")) version]
         message:@"what it advertises wins"];

    // ODataService advertises both.
    var configuration = [[ODataConfiguration alloc] initWithURL:[CPURL URLWithString:@"https://example.test/"] options:nil];

    [self assert:@"4.01"
          equals:[configuration versionForService:[read(csdl(@"4.0", @"<Annotation Term=\"Org.OData.Core.V1.ODataVersions\" String=\"4.0 4.01\"/>")) version]]];
}

// CSDL JSON (4.01): the same schema as the XML it is turned from, and back.
- (void)testCSDLInJSON
{
    var zoo = JSON.parse(require("fs").readFileSync(OISSnapshotDirectory() + @"/Zoo/metadata.json", "utf8")),
        zooXML = zoo["response"]["bodyXML"],
        documents = [OIS401CSDL, OISAnnotatedCSDL, zooXML];

    for (var i = 0; i < documents.length; i++)
    {
        var data = documents[i],
            error = nil,
            json = [ODataCSDL JSONDataForXMLData:data error:@ref(error)];

        [self assertNotNull:json message:[error description]];

        var direct = [ODataSchema schemaWithData:data error:@ref(error)],
            throughJSON = [ODataSchema schemaWithData:json error:@ref(error)];

        [self assertNotNull:throughJSON message:error + @"\n" + json];

        var a = OISSchemaFacts(direct),
            b = OISSchemaFacts(throughJSON),
            keys = [a allKeys];

        for (var k = 0; k < [keys count]; k++)
            [self assert:[a objectForKey:keys[k]] equals:[b objectForKey:keys[k]] message:keys[k]];

        [self assert:[CPSet setWithArray:[a allKeys]] equals:[CPSet setWithArray:[b allKeys]]];
    }

    var json = JSON.parse([ODataCSDL JSONDataForXMLData:OIS401CSDL error:nil]);

    [self assert:@"4.01" equals:json["$Version"]];
    [self assert:@"Shop.Container" equals:json["$EntityContainer"]];

    var store = json["Shop"]["Store"];

    [self assert:@"EntityType" equals:store["$Kind"]];
    [self assert:@"[{\"Zip\":\"Address/Zip\"}]" equals:JSON.stringify(store["$Key"])];
    [self assert:@"{\"$Collection\":true,\"$Nullable\":true}" equals:JSON.stringify(store["Tags"]) message:@"Edm.String is the default type"];
    [self assert:@"{\"$Type\":\"S.Address\"}" equals:JSON.stringify(store["Address"]) message:@"not nullable: the default"];
    [self assert:@"floating" equals:store["Ratio"]["$Scale"]];
    [self assert:5 equals:store["@S.Rating"]];
    [self assert:@"Cascade" equals:store["Shelves"]["$OnDelete"]];
    [self assert:2 equals:json["Shop"]["Restock"].length message:@"overloads"];
    [self assert:false equals:json["Shop"]["Container"]["Hidden"]["$IncludeInServiceDocument"]];
    [self assert:@"4.0 4.01" equals:json["Shop"]["Container"]["@Core.ODataVersions"]];

    // As the specification writes it (CSDL JSON section 3).
    var spec = @"{\"$Version\":\"4.01\",\"$EntityContainer\":\"ODataDemo.DemoService\"," +
        @"\"$Reference\":{\"https://oasis-tcs.github.io/odata-vocabularies/vocabularies/Org.OData.Core.V1.json\":{\"$Include\":[{\"$Namespace\":\"Org.OData.Core.V1\",\"$Alias\":\"Core\"}]}}," +
        @"\"ODataDemo\":{\"$Alias\":\"self\"," +
        @"\"Product\":{\"$Kind\":\"EntityType\",\"$HasStream\":true,\"$Key\":[\"ID\"],\"ID\":{},\"Description\":{\"$Nullable\":true,\"@Core.IsLanguageDependent\":true}," +
        @"\"ReleaseDate\":{\"$Nullable\":true,\"$Type\":\"Edm.Date\"},\"Rating\":{\"$Nullable\":true,\"$Type\":\"Edm.Int32\"},\"Price\":{\"$Nullable\":true,\"$Type\":\"Edm.Decimal\",\"$Scale\":\"variable\"}," +
        @"\"Category\":{\"$Kind\":\"NavigationProperty\",\"$Type\":\"self.Category\",\"$Partner\":\"Products\"}}," +
        @"\"Category\":{\"$Kind\":\"EntityType\",\"$Key\":[\"ID\"],\"ID\":{\"$Type\":\"Edm.Int32\"},\"Name\":{\"$Nullable\":true,\"@Core.IsLanguageDependent\":true}," +
        @"\"Products\":{\"$Kind\":\"NavigationProperty\",\"$Partner\":\"Category\",\"$Collection\":true,\"$Type\":\"self.Product\",\"$OnDelete\":\"Cascade\"}}," +
        @"\"ShippingMethod\":{\"$Kind\":\"EnumType\",\"FirstClass\":0,\"TwoDay\":1,\"Overnight\":2}," +
        @"\"ProductsByRating\":[{\"$Kind\":\"Function\",\"$Parameter\":[{\"$Name\":\"Rating\",\"$Type\":\"Edm.Int32\",\"$Nullable\":true}],\"$ReturnType\":{\"$Collection\":true,\"$Type\":\"self.Product\"}}]," +
        @"\"DemoService\":{\"$Kind\":\"EntityContainer\",\"Products\":{\"$Collection\":true,\"$Type\":\"self.Product\",\"$NavigationPropertyBinding\":{\"Category\":\"Categories\"}}," +
        @"\"Categories\":{\"$Collection\":true,\"$Type\":\"self.Category\",\"$NavigationPropertyBinding\":{\"Products\":\"Products\"},\"@Core.Description\":\"Product Categories\"}," +
        @"\"ProductsByRating\":{\"$EntitySet\":\"Products\",\"$Function\":\"self.ProductsByRating\"}}}}",
        error = nil,
        schema = [ODataSchema schemaWithData:spec error:@ref(error)];

    [self assertNotNull:schema message:[error description]];

    var product = [schema entityTypeNamed:@"ODataDemo.Product"];

    [self assertTrue:[product hasStream]];
    [self assert:[@"ID"] equals:[schema keyOfEntityType:product]];
    [self assert:@"Edm.String" equals:[[schema property:@"ID" ofEntityType:product] type]];
    [self assertFalse:[[schema property:@"ID" ofEntityType:product] nullable]];
    [self assertTrue:[[schema property:@"Rating" ofEntityType:product] nullable]];
    [self assert:@"Products" equals:[[schema navigationProperty:@"Category" ofEntityType:product] partner]];
    [self assert:@"ODataDemo.Category" equals:[[schema entitySets] objectForKey:@"Categories"]];
    [self assert:2 equals:[[[schema enumTypeNamed:@"ODataDemo.ShippingMethod"] values] objectForKey:@"Overnight"]];
    [self assert:@"Product Categories" equals:[schema annotation:@"Core.Description" forTarget:@"ODataDemo.DemoService/Categories"]];
    [self assert:YES equals:[schema annotation:@"Core.IsLanguageDependent" forTarget:@"ODataDemo.Category/Name"]];
    [self assert:1 equals:[[[schema operations] objectForKey:@"ODataDemo.ProductsByRating"] count]];
    [self assertNull:[ODataSchema schemaWithData:@"{\"nothing\":1}" error:@ref(error)]];
}

// PORT only: what is no JSON, and a number of more digits than a double keeps.
- (void)testCSDLInJSONThatIsNone
{
    var error = nil;

    [self assertNull:[ODataSchema schemaWithData:@"  {\"$Version\":" error:@ref(error)]];
    [self assert:ODataIncrementalStoreErrorDecoding equals:[error code]];

    var xml = @"<edmx:Edmx xmlns:edmx=\"http://docs.oasis-open.org/odata/ns/edmx\" Version=\"4.0\"><edmx:DataServices>" +
              @"<Schema xmlns=\"http://docs.oasis-open.org/odata/ns/edm\" Namespace=\"N\">" +
              @"<EntityType Name=\"T\"><Annotation Term=\"N.Big\" Int=\"12345678901234567890\"/><Annotation Term=\"N.Small\" Decimal=\"1.50\"/></EntityType>" +
              @"</Schema></edmx:DataServices></edmx:Edmx>",
        json = [ODataCSDL JSONDataForXMLData:xml error:nil];

    [self assertTrue:json.indexOf(@"\"@N.Big\":12345678901234567890,") != -1 message:json];
    [self assertTrue:json.indexOf(@"\"@N.Small\":1.5}") != -1 message:json];
}

- (void)testIdentifiersAreSpelledAsTheSchemaSpellsThem
{
    var schema = [_store schema];

    [self assert:@"Animals" equals:ODataSchemaSpelling(@"animals", [schema entitySets])];
    [self assert:@"Nothing" equals:ODataSchemaSpelling(@"Nothing", [schema entitySets])];
    [self assert:@"Zoo.Lion" equals:[[schema entityTypeNamed:@"zoo.lion"] qualifiedName]];
    [self assert:@"Zoo.Lion" equals:[[schema entityTypeWithSimpleName:@"LION"] qualifiedName]];

    var keeper = [[CPEntityDescription alloc] init];

    [keeper setName:@"Keeper"];
    [keeper setUserInfo:@{ ODataUserInfoEntitySet: @"staff" }];

    var name = OISAttribute(@"name", CPStringAttributeType);

    [name setUserInfo:@{ ODataUserInfoProperty: @"NAME" }];
    [keeper setProperties:[name]];

    var mapper = [[ODataPropertyMapper alloc] init];

    [mapper setSchema:schema];
    [self assert:@"Staff" equals:[mapper entitySetForEntity:keeper]];
    [self assert:@"Name" equals:[mapper propertyForAttribute:name]];

    var values = [[ODataValueCoder alloc] init];

    [values setSchema:schema];
    [self assert:@"Zoo.Features'Mane,Stripes'" equals:[values literalForValue:@"mane,STRIPES" typeName:@"Zoo.Features"]];
}

@end
