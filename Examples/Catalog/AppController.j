/*
 * AppController.j
 * Catalog, a sample of ODataKit for Cappuccino
 *
 * Categories and their products, kept by an OData service.  The window is
 * Resources/MainMenu.xib; what a category or a product knows and does is
 * in Classes/, beside the classes momc generated from the model; this
 * controller shows them and passes on what the user does.
 *
 * Nothing here waits for the service: the store is added, rows are fetched
 * and changes are saved with a function that is called when the answer is
 * here, and an object whose row has not come yet is empty until it does.
 */

@import <Foundation/Foundation.j>
@import <AppKit/AppKit.j>
@import <CoreData/CoreData.j>
@import <ODataKit/ODataKit.j>

@import "Classes/CTCategory+Catalog.j"
@import "Classes/CTProduct+Catalog.j"

@implementation AppController : CPObject
{
    @outlet CPWindow      theWindow;
    @outlet CPTableView   categoriesTable;
    @outlet CPTableView   productsTable;
    @outlet CPSearchField searchField;
    @outlet CPTextField   nameField;
    @outlet CPTextField   priceField;
    @outlet CPTextField   statusLabel;
    @outlet CPButton      removeCategoryButton;
    @outlet CPButton      addProductButton;
    @outlet CPButton      removeProductButton;
    @outlet CPButton      saveButton;

    ODataSignIn            _signIn;
    CPManagedObjectContext _context;
    CPArray                _categories;
    CPArray                _products;
    CTProduct              _shownProduct;
    CTCategory             _categoryToSelect;   /* made here: selected when the lists that have them come */
    CTProduct              _productToSelect;
    int                    _productsAsked;   /* the last question of products: an answer to an earlier one is dropped */
    BOOL                   _selecting;       /* the selection is being set here, not by the user */
}

/* The tables ask for their rows as soon as the cib connects them. */
- (id)init
{
    if (self = [super init])
    {
        _categories = [];
        _products = [];
        _productsAsked = 0;
    }

    return self;
}

/* The service is beside the page (Info.plist's CTServiceRoot, from where
   the page is): a page may only ask its own origin, see serve.js. */
- (CPURL)serviceRoot
{
    var root = [[CPBundle mainBundle] objectForInfoDictionaryKey:@"CTServiceRoot"] || @"odata/";

    return [CPURL URLWithString:new URL(root, window.location.href).href];
}

/* The service says in its $metadata whether it wants someone signed in,
   and how (ODataSignIn): asked first, and signed in when it does, the page
   sent to the identity provider and come back with a code. Then the
   store. The provider's client is Info.plist's CTSignInClientID. */
- (void)applicationDidFinishLaunching:(CPNotification)aNotification
{
    _signIn = [[ODataSignIn alloc] initWithServiceRoot:[self serviceRoot]
                                               secrets:[[ODataSecretStore alloc] initWithServiceName:@"Catalog"]];
    [_signIn setClientID:[[CPBundle mainBundle] objectForInfoDictionaryKey:@"CTSignInClientID"]];
    [_signIn setDelegate:self];
    [self validate];

    /* Back from the provider: the code taken out of the address, so a
       reload does not hand it over again. */
    if ([_signIn finishWithURL:[CPURL URLWithString:window.location.href]])
    {
        window.history.replaceState(null, "", window.location.pathname);
        [self setStatus:@"Signing in…"];
        return;
    }

    [self setStatus:@"Asking " + [[self serviceRoot] absoluteString] + @" how to sign in…"];
    [_signIn learn];
}

- (void)signInDidLearn:(ODataSignIn)aSignIn
{
    if ([aSignIn isSignedIn])
        [self openStore];
    else
    {
        [self setStatus:@"Signing in…"];
        [aSignIn begin];
    }
}

- (void)signInDidFinish:(ODataSignIn)aSignIn
{
    [self openStore];
}

- (void)signIn:(ODataSignIn)aSignIn didFail:(CPError)error
{
    [self setStatus:@"Not signed in: " + [error localizedDescription]];
}

/* Who is signed in, for the status line. */
- (CPString)signedInAs
{
    return [_signIn userName] ? @", as " + [_signIn userName] : @"";
}

- (void)openStore
{
    var modelURL = [CPURL URLWithString:[[CPBundle mainBundle] pathForResource:@"Catalog.momd"]],
        model = [[CPManagedObjectModel alloc] initWithContentsOfURL:modelURL],
        coordinator = [[CPPersistentStoreCoordinator alloc] initWithManagedObjectModel:model],
        description = [CPPersistentStoreDescription persistentStoreDescriptionWithURL:[self serviceRoot]];

    [ODataIncrementalStore registerStore];
    [description setType:[ODataIncrementalStore storeType]];
    [description setOption:_signIn forKey:ODataIncrementalStoreCredentialProviderOption];

    [self setStatus:@"Asking " + [[self serviceRoot] absoluteString] + @"…"];

    /* The store reads the service's $metadata first: the handler is where
       the application starts. */
    [coordinator addPersistentStoreWithDescription:description completionHandler:function(aDescription, error)
    {
        if (error != nil)
        {
            [self setStatus:@"The service did not answer: " + [error localizedDescription]];
            return;
        }

        _context = [[CPManagedObjectContext alloc] initWithConcurrencyType:CPMainQueueConcurrencyType];
        [_context setPersistentStoreCoordinator:coordinator];

        [[CPNotificationCenter defaultCenter] addObserver:self selector:@selector(objectsDidChange:) name:CPManagedObjectContextObjectsDidChangeNotification object:_context];

        [self setStatus:@"Catalog at " + [[self serviceRoot] absoluteString] + [self signedInAs]];
        [self reloadCategories];
    }];
}

/* --- what is shown --------------------------------------------------- */

- (void)setStatus:(CPString)status
{
    [statusLabel setStringValue:status];
}

- (CTCategory)selectedCategory
{
    var row = [categoriesTable selectedRow];

    return (row >= 0 && row < _categories.length) ? _categories[row] : nil;
}

- (CTProduct)selectedProduct
{
    var row = [productsTable selectedRow];

    return (row >= 0 && row < _products.length) ? _products[row] : nil;
}

/* Selects without the table's delegate acting on it: who selects here
   shows what goes with the selection itself. */
- (void)select:(id)object in:(CPArray)objects of:(CPTableView)table
{
    var row = (object != nil) ? [objects indexOfObjectIdenticalTo:object] : CPNotFound;

    _selecting = YES;

    if (row === CPNotFound)
        [table deselectAll];
    else
        [table selectRowIndexes:[CPIndexSet indexSetWithIndex:row] byExtendingSelection:NO];

    _selecting = NO;
}

/* The categories are asked of the service, and shown when they come.
   The one selected stays so, unless one was made here to be. */
- (void)reloadCategories
{
    [CTCategory categoriesInContext:_context then:function(categories, error)
    {
        if (categories == nil)
        {
            [self setStatus:@"The categories did not come: " + [error localizedDescription]];
            return;
        }

        var selected = [categories containsObject:_categoryToSelect] ? _categoryToSelect : [self selectedCategory];

        _categoryToSelect = nil;
        _categories = categories;
        [categoriesTable reloadData];
        [self select:(selected != nil && [_categories containsObject:selected]) ? selected : [_categories firstObject] in:_categories of:categoriesTable];
        [self reloadProducts];
    }];
}

/* The same of the selected category's products that match the search. */
- (void)reloadProducts
{
    var category = [self selectedCategory],
        asked = ++_productsAsked;

    if (category == nil)
    {
        [self showProducts:[]];
        return;
    }

    [category productsMatching:[searchField stringValue] then:function(products, error)
    {
        if (asked !== _productsAsked)
            return;

        if (products == nil)
            [self setStatus:@"The products did not come: " + [error localizedDescription]];

        [self showProducts:products || []];
    }];
}

- (void)showProducts:(CPArray)products
{
    var selected = [products containsObject:_productToSelect] ? _productToSelect : [self selectedProduct];

    _productToSelect = nil;
    _products = products;
    [productsTable reloadData];
    [self select:(selected != nil && [_products containsObject:selected]) ? selected : [_products firstObject] in:_products of:productsTable];
    [self showProduct];
}

/* The selected product in the fields.  A field being typed in keeps what
   is typed while the product is the same. */
- (void)showProduct
{
    var product = [self selectedProduct],
        same = (product === _shownProduct),
        responder = [theWindow firstResponder];

    _shownProduct = product;

    if (!same || responder !== nameField)
        [nameField setStringValue:(product != nil) ? [product name] || @"" : @""];

    if (!same || responder !== priceField)
        [priceField setStringValue:(product != nil) ? [product priceDescription] : @""];

    [self validate];
}

/* What can be done now. */
- (void)validate
{
    var category = [self selectedCategory],
        product = [self selectedProduct];

    [removeCategoryButton setEnabled:category != nil && [category mayBeRemoved]];
    [addProductButton setEnabled:category != nil];
    [removeProductButton setEnabled:product != nil && [product mayBeRemoved]];
    [nameField setEnabled:product != nil];
    [priceField setEnabled:product != nil];
    /* Save is on with the store open: what is being typed in a field is a
       change only when Save takes it. */
    [saveButton setEnabled:_context != nil];
}

/* Told at the end of the event that changed them.  Objects were made or
   removed: the lists are asked for again, here and nowhere else.  Objects
   changed, or their rows came from the service (the context reports an
   arrival as a refreshed object): what is shown is read again from them. */
- (void)objectsDidChange:(CPNotification)aNotification
{
    var userInfo = [aNotification userInfo];

    if ([[userInfo objectForKey:CPInsertedObjectsKey] count] > 0 || [[userInfo objectForKey:CPDeletedObjectsKey] count] > 0)
        [self reloadCategories];
    else
    {
        /* A name being typed in the table stays: a row that arrives
           meanwhile is drawn when the typing is done. */
        if ([categoriesTable editedRow] < 0)
            [categoriesTable reloadData];

        [productsTable reloadData];
        [self showProduct];
    }

    if ([_context hasChanges])
        [self setStatus:@"Changed, not saved"];
}

/* --- the tables ------------------------------------------------------ */

- (int)numberOfRowsInTableView:(CPTableView)aTableView
{
    return (aTableView === categoriesTable) ? _categories.length : _products.length;
}

- (id)tableView:(CPTableView)aTableView objectValueForTableColumn:(CPTableColumn)aColumn row:(int)aRow
{
    if (aTableView === categoriesTable)
        return [_categories[aRow] name];

    var identifier = [aColumn identifier];

    if (identifier === @"price")
        return [_products[aRow] priceDescription];

    if (identifier === @"discontinued")
        return [_products[aRow] isDiscontinued];

    return [_products[aRow] name];
}

- (void)tableView:(CPTableView)aTableView setObjectValue:(id)aValue forTableColumn:(CPTableColumn)aColumn row:(int)aRow
{
    if (aTableView === categoriesTable)
        [_categories[aRow] rename:aValue];
    else if ([aColumn identifier] === @"discontinued")
        [_products[aRow] discontinue:aValue];
}

- (void)tableViewSelectionDidChange:(CPNotification)aNotification
{
    if (_selecting)
        return;

    if ([aNotification object] === categoriesTable)
        [self reloadProducts];
    else
        [self showProduct];
}

/* --- what the user does ---------------------------------------------- */

- (@action)addCategory:(id)sender
{
    _categoryToSelect = [CTCategory newCategoryNamed:@"New category" inContext:_context];
}

- (@action)removeCategory:(id)sender
{
    [[self selectedCategory] remove];
}

- (@action)addProduct:(id)sender
{
    var category = [self selectedCategory];

    if (category == nil)
        return;

    /* Among all of the category's products, not those searched for. */
    [searchField setStringValue:@""];
    _productToSelect = [CTProduct newProductInCategory:category];
}

- (@action)removeProduct:(id)sender
{
    [[self selectedProduct] remove];
}

- (@action)search:(id)sender
{
    [self reloadProducts];
}

- (@action)nameChanged:(id)sender
{
    [_shownProduct rename:[nameField stringValue]];
}

- (@action)priceChanged:(id)sender
{
    if (_shownProduct == nil || [_shownProduct takePrice:[priceField stringValue]])
        return;

    [self setStatus:@"Not a price: " + [priceField stringValue]];
    [priceField setStringValue:[_shownProduct priceDescription]];
}

/* What the service has, in place of what was changed here and not saved. */
- (@action)reload:(id)sender
{
    var objects = [[_context registeredObjects] allObjects];

    [_context rollback];

    for (var index = 0; index < objects.length; index++)
        [_context refreshObject:objects[index] mergeChanges:NO];

    [self setStatus:@"Catalog at " + [[self serviceRoot] absoluteString] + [self signedInAs]];
    [self reloadCategories];
}

/* --- saving ---------------------------------------------------------- */

/* The changes go to the service, which answers later: one request, or one
   change set of several, so all of them are saved or none. */
- (@action)save:(id)sender
{
    /* What is in the fields is the product's, pressed Return or not. */
    [self nameChanged:nameField];
    [self priceChanged:priceField];
    [_context processPendingChanges];

    if (![_context hasChanges])
    {
        [self setStatus:@"Nothing to save"];
        return;
    }

    [self setStatus:@"Saving…"];

    [_context saveWithCompletionHandler:function(error)
    {
        if (error == nil)
        {
            [self setStatus:@"Saved"];
            [self reloadCategories];
        }
        else if ([error code] === CPPersistentStoreSaveConflictsError)
            [self setStatus:@"Save conflict: the service has a newer version. Reload."];
        else
            [self setStatus:@"Not saved: " + [error localizedDescription]];

        [self validate];
    }];
}

@end
