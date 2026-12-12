/*
 * CTProduct+Catalog.j
 * Catalog, a sample of ODataKit for Cappuccino
 */

@import "CTProduct+CoreDataProperties.j"

/* What a product knows and does itself. */
@implementation CTProduct (Catalog)

/* A product of the category, to be named and priced: sold, and free. */
+ (CTProduct)newProductInCategory:(CTCategory)category
{
    var product = [CPEntityDescription insertNewObjectForEntityForName:@"Product" inManagedObjectContext:[category managedObjectContext]];

    [product setName:@"New product"];
    [product setUnitPrice:[CPDecimalNumber zero]];
    [product setDiscontinued:NO];
    [product setCategory:category];

    return product;
}

- (void)rename:(CPString)name
{
    if ([name length] > 0 && [self name] !== name)
        [self setName:name];
}

/* Its price as a list and a field show it: nothing for none. */
- (CPString)priceDescription
{
    var price = [self unitPrice];

    return (price != nil) ? [price description] : @"";
}

/* A price is a number that is not negative, or nothing (no price).
   Whether the text was one: the product is unchanged if it was not, or if
   it is the price it has. */
- (BOOL)takePrice:(CPString)text
{
    text = [(text || @"") stringByTrimmingCharactersInSet:[CPCharacterSet whitespaceCharacterSet]];

    if (text === [self priceDescription])
        return YES;

    if (![text length])
    {
        [self setUnitPrice:nil];
        return YES;
    }

    if (!/^\d+(\.\d+)?$/.test(text))
        return NO;

    [self setUnitPrice:[CPDecimalNumber decimalNumberWithString:text]];

    return YES;
}

- (BOOL)isDiscontinued
{
    return !![[self discontinued] boolValue];
}

- (void)discontinue:(BOOL)flag
{
    if ([self isDiscontinued] !== !!flag)
        [self setDiscontinued:!!flag];
}

/* Nothing keeps a product. */
- (BOOL)mayBeRemoved
{
    return YES;
}

- (BOOL)remove
{
    if (![self mayBeRemoved])
        return NO;

    [[self managedObjectContext] deleteObject:self];

    return YES;
}

@end
