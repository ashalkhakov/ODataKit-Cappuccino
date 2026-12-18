/*
 * Jakefile
 * ODataKit for Cappuccino
 *
 *   jake            the release framework, in Build/Release/ODataKit
 *   jake debug      the debug framework, in Build/Debug/ODataKit
 *   jake test       the tests, under Node
 *
 * jake and the frameworks the sources import are FreeCoreData for
 * Cappuccino's: Scripts/setup.sh links them.
 */

const env = process.env;
const path = require("path");
const childProcess = require("child_process");

const jake = JAKE;
const FileList = jake.FileList;
const task = jake.task;
const CLEAN = jake.CLEAN_AND_CLOBBER.CLEAN;
const CLOBBER = jake.CLEAN_AND_CLOBBER.CLOBBER;
const framework = CAPPUCCINO.Jake.frameworktask.framework;

// Not CAPP_BUILD: what is built here stays here.
const buildDir = path.resolve(env["BUILD_PATH"] || "Build");
const configuration = env["CONFIG"] || env["CONFIGURATION"] || env["c"] || "Debug";
const productName = "ODataKit";
const buildPath = path.join(buildDir, productName + ".build");

framework (productName, function(frameworkTask)
{
    frameworkTask.setBuildIntermediatesPath(path.join(buildPath, configuration));
    frameworkTask.setBuildPath(path.join(buildDir, configuration));

    frameworkTask.setProductName(productName);
    frameworkTask.setIdentifier("org.ois.ODataKit");
    frameworkTask.setVersion("0.3.0");
    frameworkTask.setSummary("ODataKit for Cappuccino: Core Data over an OData v4 service");

    frameworkTask.setSources(new FileList("ODataKit/*.j"));
    frameworkTask.setFlattensSources(true);
    frameworkTask.setInfoPlistPath("ODataKit/Info.plist");

    if (configuration === "Debug")
        frameworkTask.setCompilerFlags("-DDEBUG -g -S --inline-msg-send");
    else
        frameworkTask.setCompilerFlags("-O2");
});

task ("build", [productName]);

task ("debug", function()
{
    env["CONFIGURATION"] = "Debug";
    jake.subjake(["."], "build", env);
});

task ("release", function()
{
    env["CONFIGURATION"] = "Release";
    jake.subjake(["."], "build", env);
});

task ("default", ["release"]);

task ("test", function()
{
    try
    {
        childProcess.execSync("Scripts/run-tests.sh", { stdio: "inherit" });
    }
    catch (error)
    {
        process.exit(error.status || 1);
    }
});

CLEAN.include(buildPath);
CLOBBER.include(path.join(buildDir, "Debug", productName))
    .include(path.join(buildDir, "Release", productName));
