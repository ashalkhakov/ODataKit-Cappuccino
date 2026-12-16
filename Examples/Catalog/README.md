# Catalog

A small application on ODataKit for Cappuccino: the categories and products
of an OData service, in a browser. Nothing is kept in the page; every row
comes from the service and every change goes to it.

![Catalog in a browser](../../docs/images/catalog.png)

```sh
Scripts/setup.sh                 # once, from the repository's root
Examples/Catalog/setup.sh        # builds the frameworks, fills Frameworks/
Examples/Catalog/run.sh          # the service and the page; Ctrl-C stops both
```

and open <http://127.0.0.1:8660/>.

`run.sh` starts ODataKit's `ois-serve` (`../ODataKit/Server/build/ois-serve`,
or the one `OIS_SERVE` names) with this model over a store in memory, seeds
it through the service (`seed.js`: four categories, ten products; the store
is empty again at every start), and starts `serve.js`. `PORT` and
`SERVICE_PORT` move them from 8660 and 8661.

## Signing in

The page asks the service's `$metadata` how to sign in, and signs in when
it is told to (`ODataSignIn`): to OpenID Connect, by the identity
provider's page and back. `oidc/README.md` runs Keycloak with a realm for
it, and the service with `OIDC_ISSUER` set; the provider's client is
`CTSignInClientID` in `Info.plist`. A service that asks for no one is
used at once, as before.

## One origin

A page may ask only the origin it came from, unless the service answers
the browser's preflight; `ois-serve` answers OPTIONS with 405. So
`serve.js` (Node, nothing to install) serves the sample's files and passes
`/odata/` on to the service, and the service is started with
`-ServiceRoot http://127.0.0.1:8660/odata/`, so that the links it writes
come back the same way. The page asks `odata/` beside itself
(`CTServiceRoot` in `Info.plist`). Behind a real server it is the same: the
service under a path of the site, or a CORS stage in the service.

## What is where

- `Resources/Catalog.xcdatamodeld` is ODataKit's `Examples/Catalog` model,
  with a class named for the two entities shown (`CTCategory`,
  `CTProduct`). Its `userInfo` says how it maps to the service
  (`OData.entitySet`, `OData.key`, `OData.property`).
  `Resources/Catalog.momd` is compiled from it (`momc --xml`), and
  `Classes/CT*+CoreData*.j` are generated from it (`momc --codegen
  --objj`); `MOMC=/path/to/momc Examples/Catalog/setup.sh` makes both
  again. The service is given the same compiled model.
- `Classes/CTCategory+Catalog.j` and `Classes/CTProduct+Catalog.j` are the
  application's own: what a category and a product know and do. Finding
  asks the service and answers a function later
  (`+categoriesInContext:then:`, `-productsMatching:then:`, whose
  predicate is the request's `$filter`); making is the class's
  (`+newCategoryNamed:inContext:`, `+newProductInCategory:`); a product
  decides what a price is (`-takePrice:`), and each whether it may be
  removed (a category only when it is empty).
- `Resources/MainMenu.xib` is the window and the menu; `nib2cib` makes the
  `.cib` the application loads.
- `AppController.j` adds the store with a description
  (`-addPersistentStoreWithDescription:completionHandler:`, type
  `ODataIncrementalStore`), shows the objects and passes on what the user
  does. Changes stay in the context until Save
  (`-saveWithCompletionHandler:`): one request, or one `$batch` change set
  of several. The line at the bottom right says what came of it; a save
  over a change someone else made is a save conflict (the service's 412),
  and Reload shows what the service has.

## Rows arrive

An object whose row has not come is empty until it does. The controller
does not wait: it shows what it has, and the context's
`CPManagedObjectContextObjectsDidChangeNotification` tells it when a row or
a relationship arrived (as refreshed objects), so the tables are drawn
again. The `−` under the categories shows it: whether a category may be
removed depends on its products, which are asked for when the category is
first selected, and the button is set when they come.

## Checking it

`check.js` uses the page as a person would, in a Chromium without a
window (Node's own WebSocket and the browser's debugging port; `CHROME`
names the binary), and reads what the service was sent:

```sh
Examples/Catalog/run.sh &
node Examples/Catalog/check.js
```

It needs the store as `run.sh` seeds it: start that anew before each run.
