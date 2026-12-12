#!/usr/bin/env node
/*
 * check.js
 * Catalog, a sample of ODataKit for Cappuccino
 *
 * The sample in a browser, used as a person would use it: that the cib
 * loads and is connected, that the tables fill when rows arrive, and that
 * what is done in the window reaches the service.  The browser is a
 * Chromium without a window, driven over its debugging port with Node's
 * own WebSocket; nothing is installed.
 *
 *   Examples/Catalog/run.sh &          # a store just seeded: start it anew
 *   CHROME=/path/to/chrome node Examples/Catalog/check.js [page, http://127.0.0.1:8660/] [service, http://127.0.0.1:8661/odata/]
 *
 * CHROME names a Chrome, Chromium or chrome-headless-shell binary; without
 * it the usual places are tried.  CHECK_SHOTS names a folder for
 * screenshots.  Each step prints a line; the exit status says whether any
 * failed.
 */

const { spawn } = require("child_process");
const fs = require("fs");
const os = require("os");
const path = require("path");

const pageURL = process.argv[2] || "http://127.0.0.1:8660/";
const serviceRoot = process.argv[3] || "http://127.0.0.1:8661/odata/";
const debugPort = Number(process.env.CHECK_DEBUG_PORT || 9366);
const shots = process.env.CHECK_SHOTS;

function findBrowser()
{
    const candidates = [process.env.CHROME,
        "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
        "/Applications/Chromium.app/Contents/MacOS/Chromium",
        "/usr/bin/chromium", "/usr/bin/chromium-browser", "/usr/bin/google-chrome"];

    /* Playwright's, if it was ever installed for something else. */
    for (const cache of [path.join(os.homedir(), "Library/Caches/ms-playwright"), path.join(os.homedir(), ".cache/ms-playwright")])
    {
        if (!fs.existsSync(cache))
            continue;

        for (const name of fs.readdirSync(cache).filter(name => name.startsWith("chromium_headless_shell-")).sort().reverse())
            for (const folder of fs.readdirSync(path.join(cache, name)))
                candidates.push(path.join(cache, name, folder, "chrome-headless-shell"));
    }

    return candidates.find(candidate => candidate && fs.existsSync(candidate));
}

/* --- the browser ------------------------------------------------------ */

async function openPage(url)
{
    const binary = findBrowser();

    if (!binary)
        throw new Error("no Chromium found: name one with CHROME");

    const profile = fs.mkdtempSync(path.join(os.tmpdir(), "catalog-check-"));
    const browser = spawn(binary, ["--headless=new", "--remote-debugging-port=" + debugPort, "--user-data-dir=" + profile, "--window-size=1100,700", "--hide-scrollbars", "--no-first-run", "about:blank"], { stdio: "ignore" });
    let targets = null;

    for (let tries = 0; tries < 50 && !targets; tries++)
    {
        try
        {
            targets = await (await fetch("http://127.0.0.1:" + debugPort + "/json")).json();
        }
        catch (error)
        {
            await new Promise(resolve => setTimeout(resolve, 200));
        }
    }

    if (!targets)
    {
        browser.kill();
        throw new Error(binary + " did not open its debugging port " + debugPort);
    }

    const socket = new WebSocket(targets.find(target => target.type === "page").webSocketDebuggerUrl);

    await new Promise((resolve, reject) => { socket.onopen = resolve; socket.onerror = reject; });

    const waiting = new Map();
    const page = { console: [], exceptions: [], requests: [] };
    let next = 1;

    socket.onmessage = function(event)
    {
        const message = JSON.parse(event.data);

        if (message.id && waiting.has(message.id))
        {
            const { resolve, reject } = waiting.get(message.id);

            waiting.delete(message.id);
            message.error ? reject(new Error(JSON.stringify(message.error))) : resolve(message.result);
        }
        else if (message.method === "Runtime.consoleAPICalled")
            page.console.push(message.params.type + ": " + message.params.args.map(arg => arg.value !== undefined ? arg.value : arg.description).join(" "));
        else if (message.method === "Log.entryAdded")
            page.console.push(message.params.entry.level + ": " + message.params.entry.text + " " + (message.params.entry.url || ""));
        else if (message.method === "Runtime.exceptionThrown")
            page.exceptions.push(message.params.exceptionDetails.text + " " + ((message.params.exceptionDetails.exception || {}).description || ""));
        else if (message.method === "Network.requestWillBeSent")
            page.requests.push({ id: message.params.requestId, method: message.params.request.method, url: message.params.request.url });
        else if (message.method === "Network.responseReceived")
        {
            const request = page.requests.find(request => request.id === message.params.requestId);

            if (request)
                request.status = message.params.response.status;
        }
    };

    page.send = function(method, params)
    {
        const id = next++;

        socket.send(JSON.stringify({ id, method, params: params || {} }));

        return new Promise((resolve, reject) => waiting.set(id, { resolve, reject }));
    };

    page.evaluate = async function(expression)
    {
        const result = await page.send("Runtime.evaluate", { expression, returnByValue: true, awaitPromise: true });

        if (result.exceptionDetails)
            throw new Error("evaluate: " + JSON.stringify(result.exceptionDetails.exception || result.exceptionDetails));

        return result.result.value;
    };

    page.sleep = ms => new Promise(resolve => setTimeout(resolve, ms));

    page.waitFor = async function(expression, what)
    {
        const until = Date.now() + 15000;

        while (Date.now() < until)
        {
            try
            {
                if (await page.evaluate(expression))
                    return;
            }
            catch (error)
            {
            }

            await page.sleep(100);
        }

        throw new Error("timed out waiting for " + what);
    };

    page.click = async function(x, y, count)
    {
        await page.send("Input.dispatchMouseEvent", { type: "mouseMoved", x, y });

        for (let click = 1; click <= (count || 1); click++)
        {
            await page.send("Input.dispatchMouseEvent", { type: "mousePressed", x, y, button: "left", clickCount: click });
            await page.send("Input.dispatchMouseEvent", { type: "mouseReleased", x, y, button: "left", clickCount: click });
        }

        await page.sleep(150);
    };

    page.key = async function(key, code, keyCode, more)
    {
        const event = Object.assign({ key, code, windowsVirtualKeyCode: keyCode, nativeVirtualKeyCode: keyCode }, more || {});

        /* A key that types (Return) is a keyDown with its text. */
        await page.send("Input.dispatchKeyEvent", Object.assign({ type: event.text ? "keyDown" : "rawKeyDown" }, event));
        await page.send("Input.dispatchKeyEvent", Object.assign({ type: "keyUp" }, event));
        await page.sleep(100);
    };

    page.type = async function(text)
    {
        await page.send("Input.insertText", { text });
        await page.sleep(100);
    };

    page.screenshot = async function(name)
    {
        if (!shots)
            return;

        fs.mkdirSync(shots, { recursive: true });
        fs.writeFileSync(path.join(shots, name), Buffer.from((await page.send("Page.captureScreenshot", { format: "png" })).data, "base64"));
    };

    page.close = async function()
    {
        try
        {
            socket.close();
        }
        catch (error)
        {
        }

        await new Promise(function(resolve)
        {
            browser.on("exit", resolve);
            browser.kill();
        });

        fs.rmSync(profile, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
    };

    await page.send("Runtime.enable");
    await page.send("Log.enable");
    await page.send("Network.enable");
    await page.send("Page.enable");
    await page.send("Emulation.setDeviceMetricsOverride", { width: 1100, height: 700, deviceScaleFactor: 1, mobile: false });
    await page.send("Page.navigate", { url });

    return page;
}

/* --- the check -------------------------------------------------------- */

let failures = 0;

function check(what, ok, detail)
{
    if (!ok)
        failures++;

    console.log((ok ? "ok    " : "FAIL  ") + what + (detail !== undefined && detail !== "" ? "  (" + detail + ")" : ""));
}

async function service(method, resource, body, headers)
{
    const response = await fetch(serviceRoot + resource, { method, headers: Object.assign({ "Content-Type": "application/json" }, headers || {}), body: body ? JSON.stringify(body) : undefined });

    return { status: response.status, body: response.status === 204 ? null : await response.json().catch(() => null) };
}

async function main()
{
    const page = await openPage(pageURL);
    const C = "objj_msgSend(CPApp, 'delegate')";   /* the controller */
    const origin = new URL(pageURL).origin;

    /* What the controller shows, and the window's views, where they are on the page. */
    const names = which => page.evaluate(`${C}._${which}.map(object => objj_msgSend(object, 'name'))`);
    const status = () => page.evaluate(`objj_msgSend(${C}.statusLabel, 'stringValue')`);
    const fields = () => page.evaluate(`objj_msgSend(${C}.nameField, 'stringValue') + '|' + objj_msgSend(${C}.priceField, 'stringValue')`);
    const enabled = outlet => page.evaluate(`!!objj_msgSend(${C}.${outlet}, 'isEnabled')`);
    const saved = () => page.waitFor(`/^(Saved|Not saved|Save conflict)/.test(objj_msgSend(${C}.statusLabel, 'stringValue'))`, "the save's answer").then(status);
    const centreOf = view => page.evaluate(`(function() { var rect = (${view})._DOMElement.getBoundingClientRect(); return [rect.left + rect.width / 2, rect.top + rect.height / 2]; })()`);
    const press = async outlet => page.click(...await centreOf(`${C}.${outlet}`));
    const pressButton = async action => page.click(...await centreOf(`objj_msgSend(objj_msgSend(${C}.theWindow, 'contentView'), 'subviews').find(view => objj_msgSend(view, 'isKindOfClass:', CPButton) && objj_msgSend(view, 'action') && sel_getName(objj_msgSend(view, 'action')) === '${action}')`));
    const cell = (table, row, column) => page.evaluate(`(function() { var table = ${C}.${table}, rect = table._DOMElement.getBoundingClientRect(), frame = objj_msgSend(table, 'frameOfDataViewAtColumn:row:', ${column || 0}, ${row}); return [rect.left + frame.origin.x + Math.min(frame.size.width / 2, 12), rect.top + frame.origin.y + frame.size.height / 2]; })()`);
    const clickCell = async (table, row, column, count) => page.click(...await cell(table, row, column), count);
    const selectAll = () => page.key("a", "KeyA", 65, { modifiers: process.platform === "darwin" ? 4 : 2, commands: ["selectAll"] });
    const fill = async (outlet, value) => { await press(outlet); await selectAll(); await page.type(value); };
    const mark = () => page.requests.length;
    const since = (from, method) => page.requests.slice(from).filter(request => !method || request.method === method).map(request => request.method + " " + decodeURIComponent(request.url).replace(origin, "") + " " + request.status);
    const writes = from => since(from).filter(line => !line.startsWith("GET ")).join(" | ");

    try
    {
        await page.waitFor(`typeof CPApp !== 'undefined' && CPApp && ${C} && ${C}._categories.length > 0 && ${C}._products.length > 0`, "the first rows");
        await page.sleep(300);

        /* the cib */
        check("the cib's outlets are connected", await page.evaluate(`['theWindow', 'categoriesTable', 'productsTable', 'searchField', 'nameField', 'priceField', 'statusLabel', 'removeCategoryButton', 'addProductButton', 'removeProductButton', 'saveButton'].filter(name => !${C}[name]).join()`) === "");
        check("the tables' data source and delegate are the controller", await page.evaluate(`[${C}.categoriesTable, ${C}.productsTable].every(table => objj_msgSend(table, 'dataSource') === ${C} && objj_msgSend(table, 'delegate') === ${C})`));
        check("the columns are the cib's", await page.evaluate(`objj_msgSend(${C}.productsTable, 'tableColumns').map(column => objj_msgSend(column, 'identifier')).join()`) === "name,price,discontinued");
        check("every control's action is one its target has", await page.evaluate(`objj_msgSend(objj_msgSend(${C}.theWindow, 'contentView'), 'subviews').filter(view => objj_msgSend(view, 'respondsToSelector:', sel_getUid('action')) && objj_msgSend(view, 'action') && !(objj_msgSend(view, 'target') === ${C} && objj_msgSend(${C}, 'respondsToSelector:', objj_msgSend(view, 'action')))).map(view => sel_getName(objj_msgSend(view, 'action'))).join()`) === "");
        const menu = await page.evaluate(`(function() { var titles = [], wrong = []; (function walk(menu) { objj_msgSend(menu, 'itemArray').forEach(function(item) { if (objj_msgSend(item, 'isSeparatorItem')) return; titles.push(objj_msgSend(item, 'title')); if (objj_msgSend(item, 'hasSubmenu')) return walk(objj_msgSend(item, 'submenu')); var action = objj_msgSend(item, 'action'), target = objj_msgSend(item, 'target') || CPApp; if (!action || !objj_msgSend(target, 'respondsToSelector:', action)) wrong.push(objj_msgSend(item, 'title')); }); })(objj_msgSend(CPApp, 'mainMenu')); return titles.join() + ' / ' + wrong.join(); })()`);
        check("the menu is the cib's, and its items' actions are ones their targets have", menu === "Catalog,About Catalog,File,New Product,New Category,Save,Reload from the Service / ", menu);

        /* rows arrive */
        check("the categories table has the seeded rows", (await names("categories")).join() === "Beverages,Condiments,Dairy Products,Seafood", (await names("categories")).join() + " - is the store one just seeded?");
        check("the first category's products are shown", (await names("products")).join() === "Chai,Chang,Guaraná Fantástica,Steeleye Stout", (await names("products")).join());
        check("the page draws them", await page.evaluate(`['Beverages', 'Seafood', 'Steeleye Stout', 'Guaraná'].every(word => document.body.innerText.indexOf(word) >= 0)`));
        check("$metadata was read once, through the page's origin", since(0, "GET").filter(line => /^GET \/odata\/\$metadata 200$/.test(line)).length === 1);
        check("the status line says where the catalog is", (await status()) === "Catalog at " + origin + "/odata/", await status());
        await page.screenshot("catalog-1-loaded.png");

        /* a category's products */
        let from = mark();

        await clickCell("categoriesTable", 1);
        await page.waitFor(`${C}._products.length === 3`, "the products of Condiments");
        check("selecting a category shows its products", (await names("products")).join() === "Aniseed Syrup,Chef Anton's Cajun Seasoning,Chef Anton's Gumbo Mix", (await names("products")).join());
        check("the first of them is selected and in the fields", (await fields()) === "Aniseed Syrup|10", await fields());
        check("they were asked for by their category", since(from, "GET").some(line => /\$filter=Category\/CategoryID eq 2&/.test(line)), since(from, "GET").join(" | "));
        check("a category with products may not be removed", !(await enabled("removeCategoryButton")));

        /* the search */
        from = mark();
        await press("searchField");
        await page.type("gumbo");
        await page.waitFor(`${C}._products.length === 1`, "the products matching gumbo");
        check("the search filters the products", (await names("products")).join() === "Chef Anton's Gumbo Mix", (await names("products")).join());
        check("the search is a $filter", since(from, "GET").some(line => /\$filter=.*contains\(tolower\(ProductName\), tolower\('gumbo'\)\)/.test(line)), since(from, "GET").join(" | "));
        await press("searchField");
        await selectAll();
        await page.key("Backspace", "Backspace", 8);
        await page.waitFor(`${C}._products.length === 3`, "the search cleared");

        /* a price */
        await clickCell("productsTable", 0);
        await press("saveButton");
        check("Save with nothing changed says so", (await status()) === "Nothing to save", await status());
        from = mark();
        await fill("priceField", "12.5");
        await press("saveButton");
        check("a changed price is saved", (await saved()) === "Saved", await status());
        check("with a PATCH the service answers 2xx", since(from, "PATCH").length === 1 && /^PATCH \/odata\/Products[(\/]\d+\)? 20[04]$/.test(since(from, "PATCH")[0]), writes(from));

        const aniseed = (await service("GET", "Products?$filter=ProductName eq 'Aniseed Syrup'")).body.value[0];

        check("the service has the price", aniseed.UnitPrice === 12.5, aniseed.UnitPrice);
        check("the table shows it", await page.evaluate(`objj_msgSend(${C}._products[0], 'priceDescription')`) === "12.5");
        await fill("priceField", "cheap");
        await press("nameField");
        check("a price that is none is refused", (await status()) === "Not a price: cheap" && (await fields()) === "Aniseed Syrup|12.5", await status());

        /* a new product */
        from = mark();
        await press("addProductButton");
        await page.waitFor(`${C}._products.length === 4`, "the new product in the list");
        check("a new product is in the list, selected", await page.evaluate(`objj_msgSend(objj_msgSend(${C}, 'selectedProduct'), 'name')`) === "New product");
        check("the status says it is not saved", (await status()) === "Changed, not saved", await status());
        await fill("nameField", "Sriracha");
        await fill("priceField", "7.25");
        await press("saveButton");
        check("a new product is saved", (await saved()) === "Saved", await status());
        check("with a POST the service answers 201", since(from, "POST").length === 1 && /^POST \/odata\/Products 201$/.test(since(from, "POST")[0]), writes(from));

        const sriracha = (await service("GET", "Products?$filter=ProductName eq 'Sriracha'&$expand=Category")).body.value[0];

        check("the service has it, in its category, with its price", sriracha && sriracha.UnitPrice === 7.25 && sriracha.Category.CategoryName === "Condiments", JSON.stringify(sriracha));
        await page.waitFor(`${C}._products.length === 4 && objj_msgSend(${C}._products[3], 'name') === 'Sriracha'`, "the list by name");
        await page.screenshot("catalog-2-saved.png");

        /* the checkbox in the table, at once after rows arrived */
        from = mark();
        await clickCell("productsTable", 3, 2);
        check("the checkbox discontinues the product", await page.evaluate(`objj_msgSend(${C}._products[3], 'isDiscontinued')`) === true);
        await press("saveButton");
        check("and is saved", (await saved()) === "Saved" && since(from, "PATCH").length === 1 && (await service("GET", "Products(" + sriracha.ProductID + ")")).body.Discontinued === true, writes(from));

        /* a category: made with a product, saved, emptied, removed */
        from = mark();
        await pressButton("addCategory:");
        await page.waitFor(`${C}._categories.length === 5`, "the new category");
        check("a new category is in the list, selected, with no products", await page.evaluate(`objj_msgSend(objj_msgSend(${C}, 'selectedCategory'), 'name')`) === "New category" && (await names("products")).length === 0);
        await press("addProductButton");
        await page.waitFor(`${C}._products.length === 1`, "a product of the new category");
        await fill("nameField", "Mystery box");
        await press("saveButton");
        check("a category and its product are saved together", (await saved()) === "Saved" && since(from, "POST").length === 2, writes(from));

        const made = (await service("GET", "Categories?$filter=CategoryName eq 'New category'&$expand=Products")).body.value[0];

        check("the service has them", made && made.Products.length === 1 && made.Products[0].ProductName === "Mystery box", JSON.stringify(made));
        await page.waitFor(`!objj_msgSend(${C}.removeCategoryButton, 'isEnabled')`, "the category kept by its product");
        from = mark();
        await press("removeProductButton");
        await page.waitFor(`${C}._products.length === 0`, "the product removed");
        await page.waitFor(`objj_msgSend(${C}.removeCategoryButton, 'isEnabled')`, "the empty category let go");
        await press("removeCategoryButton");
        await page.waitFor(`${C}._categories.length === 4`, "the category removed");
        await press("saveButton");
        check("the removals are saved as one change set", (await saved()) === "Saved" && /^POST \/odata\/\$batch 200$/.test(writes(from)), writes(from));
        check("the service has neither", (await service("GET", "Categories?$filter=CategoryName eq 'New category'")).body.value.length === 0 && (await service("GET", "Products?$filter=ProductName eq 'Mystery box'")).body.value.length === 0);

        /* a name changed in the table, and taken back */
        await clickCell("categoriesTable", 0);
        await page.waitFor(`${C}._products.length === 4 && objj_msgSend(${C}._products[0], 'name') === 'Chai'`, "the products of Beverages");
        await clickCell("categoriesTable", 0, 0, 2);
        await page.sleep(300);
        await selectAll();
        await page.type("Drinks");
        await page.key("Enter", "Enter", 13, { text: "\r" });
        await page.sleep(300);
        check("a category is renamed in the table", await page.evaluate(`objj_msgSend(${C}._categories[0], 'name')`) === "Drinks" && (await status()) === "Changed, not saved", await status());
        await pressButton("reload:");
        await page.waitFor(`objj_msgSend(${C}._categories[0], 'name') === 'Beverages' && !objj_msgSend(${C}._context, 'hasChanges')`, "the name taken back by Reload");
        check("Reload takes back what was not saved", (await names("categories")).join() === "Beverages,Condiments,Dairy Products,Seafood", (await names("categories")).join());

        /* a save conflict */
        await clickCell("productsTable", 0);

        const chai = (await service("GET", "Products?$filter=ProductName eq 'Chai'")).body.value[0];
        const elsewhere = await service("PATCH", "Products(" + chai.ProductID + ")", { UnitPrice: 99 }, { "If-Match": "*" });

        check("(someone else changes Chai's price)", elsewhere.status < 300, elsewhere.status);
        from = mark();
        await fill("priceField", "20");
        await press("saveButton");
        check("a save over someone else's change is a conflict", /^Save conflict/.test(await saved()), await status());
        check("which the service answered 412", since(from, "PATCH").some(line => / 412$/.test(line)), writes(from));
        await page.screenshot("catalog-3-conflict.png");
        await pressButton("reload:");
        await page.waitFor(`objj_msgSend(${C}._products[0], 'priceDescription') === '99' && !objj_msgSend(${C}._context, 'hasChanges')`, "what the service has, after Reload");
        await clickCell("productsTable", 0);
        await fill("priceField", "21");
        await press("saveButton");
        check("after Reload the next save goes through", (await saved()) === "Saved" && (await service("GET", "Products(" + chai.ProductID + ")")).body.UnitPrice === 21, await status());
        await page.screenshot("catalog-4-end.png");
    }
    catch (error)
    {
        failures++;
        console.log("FAIL  " + error.message + "  (status: " + await status().catch(() => "?") + ")");
        await page.screenshot("catalog-failed.png").catch(() => {});
    }

    /* The 412 is the conflict's.  Classes/Info.plist is asked for by
       Objective-J's loader, which looks for a bundle where a file is. */
    const expected = line => /Classes\/Info\.plist/.test(line) || /412 \(Precondition Failed\)/.test(line);

    check("nothing was thrown", page.exceptions.length === 0, page.exceptions.join(" | "));
    check("the console has no errors of the sample's", page.console.filter(line => !expected(line)).length === 0, page.console.filter(line => !expected(line)).join(" | "));
    await page.close();

    console.log(failures ? failures + " failed" : "all passed");
    process.exit(failures ? 1 : 0);
}

main().catch(function(error)
{
    console.error("check: " + error.message);
    process.exit(1);
});
