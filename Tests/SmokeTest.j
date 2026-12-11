@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>
@import <CoreData/CoreData.j>

@implementation SmokeTest : OJTestCase

- (void)testTheCatalogModelIsRead
{
    var model = [[CPManagedObjectModel alloc] initWithContentsOfURL:[CPURL URLWithString:@"file://" + encodeURI(process.cwd()) + @"/Tests/Fixtures/Catalog.momd"]],
        product = [[model entitiesByName] objectForKey:@"Product"];

    [self assertNotNull:product];
}

@end
