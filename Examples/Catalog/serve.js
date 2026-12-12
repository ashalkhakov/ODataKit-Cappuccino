#!/usr/bin/env node
/*
 * serve.js
 * Catalog, a sample of ODataKit for Cappuccino
 *
 * The sample's development server: its files, and the service under
 * /odata/.  A page may only ask the origin it came from unless the service
 * answers preflights, and ois-serve answers OPTIONS with 405; so the page
 * and the service are one origin here, and the service is told that its
 * root is this one (-ServiceRoot), for the links it writes.
 *
 *   node serve.js [page port, 8660] [service, http://127.0.0.1:8661]
 *
 * Node's own modules only.
 */

const http = require("http");
const fs = require("fs");
const path = require("path");

const root = __dirname;
const port = Number(process.argv[2] || process.env.PORT || 8660);
const service = new URL(process.argv[3] || process.env.OIS_SERVICE || "http://127.0.0.1:8661");
const prefix = "/odata";

const types = {
    ".html": "text/html; charset=utf-8",
    ".js": "text/javascript; charset=utf-8",
    ".j": "text/plain; charset=utf-8",
    ".sj": "text/plain; charset=utf-8",
    ".cib": "text/plain; charset=utf-8",
    ".plist": "text/plain; charset=utf-8",
    ".mom": "text/plain; charset=utf-8",
    ".json": "application/json",
    ".css": "text/css; charset=utf-8",
    ".png": "image/png",
    ".gif": "image/gif",
    ".svg": "image/svg+xml",
    ".txt": "text/plain; charset=utf-8"
};

/* The request as it came, to the service; its answer as it is. */
function proxy(request, response)
{
    const headers = Object.assign({}, request.headers, { host: service.host });
    const forwarded = http.request({ hostname: service.hostname, port: service.port, method: request.method, path: request.url, headers: headers }, function(answer)
    {
        response.writeHead(answer.statusCode, answer.headers);
        answer.pipe(response);
    });

    forwarded.on("error", function(error)
    {
        response.writeHead(502, { "Content-Type": "text/plain; charset=utf-8" });
        response.end("The service at " + service.origin + " does not answer: " + error.message + "\n");
    });

    request.pipe(forwarded);
}

function file(request, response)
{
    let name;

    try
    {
        name = decodeURIComponent(new URL(request.url, "http://localhost").pathname);
    }
    catch (error)
    {
        name = null;
    }

    const target = name && path.normalize(path.join(root, name));

    if (!target || (target !== root && !target.startsWith(root + path.sep)) || (request.method !== "GET" && request.method !== "HEAD"))
    {
        response.writeHead(400);
        response.end();
        return;
    }

    fs.stat(target, function(error, stats)
    {
        const found = (!error && stats.isDirectory()) ? path.join(target, "index.html") : target;

        fs.readFile(found, function(error, data)
        {
            if (error)
            {
                response.writeHead(404, { "Content-Type": "text/plain; charset=utf-8" });
                response.end("Not found\n");
                return;
            }

            /* Nothing is kept: a source changed is the source loaded. */
            response.writeHead(200, { "Content-Type": types[path.extname(found).toLowerCase()] || "application/octet-stream", "Content-Length": data.length, "Cache-Control": "no-store" });
            response.end(request.method === "HEAD" ? undefined : data);
        });
    });
}

http.createServer(function(request, response)
{
    if (request.url === prefix || request.url.startsWith(prefix + "/") || request.url.startsWith(prefix + "?"))
        proxy(request, response);
    else
        file(request, response);
}).listen(port, "127.0.0.1", function()
{
    console.log("Catalog: http://127.0.0.1:" + port + "/  (" + prefix + "/ is " + service.origin + prefix + "/)");
});
