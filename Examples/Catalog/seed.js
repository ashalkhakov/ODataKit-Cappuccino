#!/usr/bin/env node
/*
 * seed.js
 * Catalog, a sample of ODataKit for Cappuccino
 *
 * A few categories and products for a service whose store is empty, sent
 * as any client would send them.  A store with a category is left alone.
 *
 *   node seed.js [service root, http://127.0.0.1:8661/odata/]
 */

const root = process.argv[2] || "http://127.0.0.1:8661/odata/";

const catalog = {
    "Beverages": [["Chai", "18", false], ["Chang", "19", false], ["Guaraná Fantástica", "4.5", true], ["Steeleye Stout", "18", false]],
    "Condiments": [["Aniseed Syrup", "10", false], ["Chef Anton's Cajun Seasoning", "22", false], ["Chef Anton's Gumbo Mix", "21.35", true]],
    "Dairy Products": [["Queso Cabrales", "21", false], ["Mascarpone Fabioli", "32", false], ["Gorgonzola Telino", "12.5", false]],
    "Seafood": []
};

async function post(set, body)
{
    const response = await fetch(root + set, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });

    if (!response.ok)
        throw new Error("POST " + set + ": " + response.status + " " + await response.text());

    return response.json();
}

async function main()
{
    const there = await (await fetch(root + "Categories?$top=1")).json();

    if (there.value.length > 0)
    {
        console.log("seed: the store has rows, nothing added");
        return;
    }

    let products = 0;

    for (const name of Object.keys(catalog))
    {
        const category = await post("Categories", { CategoryName: name });

        for (const [productName, price, discontinued] of catalog[name])
        {
            await post("Products", { ProductName: productName, UnitPrice: Number(price), Discontinued: discontinued, "Category@odata.bind": "Categories(" + category.CategoryID + ")" });
            products++;
        }
    }

    console.log("seed: " + Object.keys(catalog).length + " categories, " + products + " products");
}

main().catch(function(error)
{
    console.error("seed: " + error.message);
    process.exit(1);
});
