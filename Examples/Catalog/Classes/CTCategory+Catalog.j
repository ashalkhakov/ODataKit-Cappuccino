/*
 * CTCategory+Catalog.j
 * Catalog, a sample of ODataKit for Cappuccino
 */

@import "CTCategory+CoreDataProperties.j"
@import "CTProduct+Catalog.j"

/* What a category knows and does itself: the application's own, beside the
   properties momc generated (CTCategory+CoreDataProperties.j).  What is
   asked of the service is answered later, to a function. */
@implementation CTCategory (Catalog)

+ (CTCategory)newCategoryNamed:(CPString)name inContext:(CPManagedObjectContext)context
{
    var category = [CPEntityDescription insertNewObjectForEntityForName:@"Category" inManagedObjectContext:context];

    [category setName:name];

    return category;
}

/* Every category, by name: then(categories, error), categories nil when
   the service did not answer. */
+ (void)categoriesInContext:(CPManagedObjectContext)context then:(Function)then
{
    var request = [self fetchRequest];

    [request setSortDescriptors:[[CPSortDescriptor sortDescriptorWithKey:@"name" ascending:YES]]];

    [context executeRequest:[[CPAsynchronousFetchRequest alloc] initWithFetchRequest:request completionBlock:function(result)
    {
        then([result finalResult], [result operationError]);
    }] error:nil];
}

/* Whether the service has it: one made here has no key until it is saved. */
- (BOOL)isSaved
{
    return ![[self objectID] isTemporaryID];
}

/* The predicate of its products with the words in their name (of all of
   them for no words): the service's $filter. */
- (CPPredicate)predicateForProductsMatching:(CPString)words
{
    var predicate = [CPPredicate predicateWithFormat:@"category == %@", self];

    if ([words length] > 0)
        predicate = [CPCompoundPredicate andPredicateWithSubpredicates:[predicate,
            [CPPredicate predicateWithFormat:@"name CONTAINS[c] %@", words]]];

    return predicate;
}

/* Its products with the words in their name, by name: then(products,
   error).  The service is asked, as it would be of a catalog of any size;
   of a category it has not got yet, the products are those made here. */
- (void)productsMatching:(CPString)words then:(Function)then
{
    var sort = [[CPSortDescriptor sortDescriptorWithKey:@"name" ascending:YES]];

    if (![self isSaved])
    {
        var here = [[self products] allObjects];

        if ([words length] > 0)
            here = [here filteredArrayUsingPredicate:[CPPredicate predicateWithFormat:@"name CONTAINS[c] %@", words]];

        then([here sortedArrayUsingDescriptors:sort], nil);
        return;
    }

    var request = [CTProduct fetchRequest];

    [request setPredicate:[self predicateForProductsMatching:words]];
    [request setSortDescriptors:sort];

    [[self managedObjectContext] executeRequest:[[CPAsynchronousFetchRequest alloc] initWithFetchRequest:request completionBlock:function(result)
    {
        then([result finalResult], [result operationError]);
    }] error:nil];
}

- (void)rename:(CPString)name
{
    if ([name length] > 0 && [self name] !== name)
        [self setName:name];
}

/* A category goes when it is empty: its products would be left without
   one.  Its products are read from the service when they are first asked
   for, and are none until they arrive; its observers are told then. */
- (BOOL)mayBeRemoved
{
    return ![[self products] count];
}

/* Whether it went. */
- (BOOL)remove
{
    if (![self mayBeRemoved])
        return NO;

    [[self managedObjectContext] deleteObject:self];

    return YES;
}

@end
