/*
 * OISCatalogModel.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Tests/OISCatalogModel.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Loads Tests/Fixtures/Catalog.momd, ODataKit's Examples/Catalog model
// compiled by FreeCoreData's momc. No programmatic model.

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>

var OISCatalogModelCached = nil;

OISTestServiceRoot = function()
{
    return [CPURL URLWithString:@"https://odata.test/V4/Northwind.svc/"];
};

// PORT: ODataKit's recorded pairs, read where they are (or where
// OIS_SNAPSHOTS says); the tests run from the repository's root.
OISSnapshotDirectory = function()
{
    var env = process.env["OIS_SNAPSHOTS"];

    if (env && env.length)
        return env;

    return process.cwd() + "/../ODataKit/Tests/Snapshots";
};

OISCatalogModelURL = function()
{
    var path = process.cwd() + @"/Tests/Fixtures/Catalog.momd";

    if (!process.mainModule.require("fs").existsSync(path))
        return nil;

    return [CPURL URLWithString:@"file://" + encodeURI(path)];
};

OISCatalogModel = function()
{
    if (OISCatalogModelCached)
        return OISCatalogModelCached;

    var url = OISCatalogModelURL();

    if (!url)
        return nil;

    OISCatalogModelCached = [[CPManagedObjectModel alloc] initWithContentsOfURL:url];

    return OISCatalogModelCached;
};

OISCatalogEntity = function(/* CPString */ name)
{
    return [[OISCatalogModel() entitiesByName] objectForKey:name];
};
