/*
 * ODataSignInTest.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Tests/ODataSyncTests.m (ODataSignInTests).
 * PORT: the device flow's tests are the authorization code flow's here,
 * and the sync signed in with the tokens is a configuration's request.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

@import <Foundation/Foundation.j>
@import <OJUnit/OJTestCase.j>

@import "../ODataKit/ODataSignIn.j"

// Kept in memory, as the Keychain would keep them.
@implementation OSTMemorySecrets : CPObject
{
    CPMutableDictionary _all @accessors(property=all);
}

- (id)init
{
    if (self = [super init])
        _all = @{};

    return self;
}

- (CPDictionary)secretsForAccount:(CPString)account
{
    return [_all objectForKey:account];
}

- (BOOL)setSecrets:(CPDictionary)secrets forAccount:(CPString)account
{
    if (secrets)
        [_all setObject:secrets forKey:account];
    else
        [_all removeObjectForKey:account];

    return YES;
}

@end

var OSTServiceRoot = @"http://example.test/odata/";

// A $metadata that signs in with OpenID Connect, or with nothing.
var OSTMetadata = function(/* CPString */ authorizations)
{
    return @"<edmx:Edmx Version=\"4.0\" xmlns:edmx=\"http://docs.oasis-open.org/odata/ns/edmx\">" +
           @"<edmx:DataServices><Schema Namespace=\"S\" xmlns=\"http://docs.oasis-open.org/odata/ns/edm\">" +
           @"<EntityType Name=\"T\"><Key><PropertyRef Name=\"Id\"/></Key><Property Name=\"Id\" Type=\"Edm.Int32\"/></EntityType>" +
           @"<EntityContainer Name=\"C\"><EntitySet Name=\"Ts\" EntityType=\"S.T\"/>" + (authorizations || @"") +
           @"</EntityContainer></Schema></edmx:DataServices></edmx:Edmx>";
};

var OSTOpenIDConnect = @"<Annotation Term=\"Org.OData.Authorization.V1.Authorizations\"><Collection>" +
                       @"<Record Type=\"Org.OData.Authorization.V1.OpenIDConnect\">" +
                       @"<PropertyValue Property=\"Name\" String=\"Provider\"/>" +
                       @"<PropertyValue Property=\"IssuerUrl\" String=\"https://id.test\"/>" +
                       @"</Record></Collection></Annotation>";

var OSTBase64URL = function(text)
{
    return btoa(text).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
};

// A token as the provider signs it; its signature is not looked at here.
var OSTTokenFor = function(/* CPString */ user)
{
    var now = Math.floor(new Date().getTime() / 1000);

    return OSTBase64URL(JSON.stringify({ alg: "RS256", typ: "JWT" })) + "." +
           OSTBase64URL(JSON.stringify({ iss: "https://id.test", sub: user, preferred_username: user,
                                         email: user + "@example.org", iat: now, exp: now + 3600 })) + ".signature";
};

var OSTFormValue = function(/* CPString */ form, /* CPString */ name)
{
    var pairs = (form || "").split("&");

    for (var i = 0; i < pairs.length; i++)
    {
        var kv = pairs[i].split("=");

        if (kv.length == 2 && kv[0] === name)
            return decodeURIComponent(kv[1]);
    }

    return nil;
};

// The service and the identity provider, answering as they would (the
// provider as Keycloak does, with PKCE set on the client), at once.
@implementation OSTFakeSignIn : ODataSignIn
{
    CPString _metadata  @accessors(property=metadata);
    int      _exchanges @accessors(property=exchanges);
    int      _refreshes @accessors(property=refreshes);
    CPString _challenge @accessors(property=challenge);
    CPURL    _opened    @accessors(property=opened);
    CPArray  _asked     @accessors(property=asked);
    CPArray  _requests  @accessors(property=requests);
}

- (id)initWithServiceRoot:(CPURL)serviceRoot secrets:(id)secrets
{
    if (self = [super initWithServiceRoot:serviceRoot secrets:secrets])
    {
        _exchanges = 0;
        _refreshes = 0;
    }

    return self;
}

- (void)send:(CPURLRequest)request done:(Function)done
{
    var url = [[request URL] absoluteString],
        form = [request HTTPBody] || @"",
        status = 200,
        json = nil,
        body = nil;

    if (!_asked)
        _asked = [];

    _asked.push(url);

    if (!_requests)
        _requests = [];

    _requests.push(request);

    if ([url hasSuffix:@"$metadata"])
        body = _metadata;
    else if ([url hasSuffix:@"/.well-known/openid-configuration"])
        json = { issuer: "https://id.test", authorization_endpoint: "https://id.test/auth", token_endpoint: "https://id.test/token" };
    else if ([url hasSuffix:@"/token"] && OSTFormValue(form, @"grant_type") === @"authorization_code")
    {
        // The code given, for the verifier of the challenge and the
        // redirect it was given for only.
        var verifier = OSTFormValue(form, @"code_verifier");

        _exchanges++;

        if (!verifier || ODataSignInChallengeOfVerifier(verifier) !== _challenge)
        {
            status = 400;
            json = { error: "invalid_grant", error_description: "PKCE verification failed" };
        }
        else if (OSTFormValue(form, @"code") !== @"code-1" || OSTFormValue(form, @"redirect_uri") !== @"https://app.test/catalog/")
        {
            status = 400;
            json = { error: "invalid_grant", error_description: "Code not valid" };
        }
        else
            json = { access_token: OSTTokenFor(@"alice"), refresh_token: "refresh-1", id_token: OSTTokenFor(@"alice"), expires_in: 300 };
    }
    else if ([url hasSuffix:@"/token"] && OSTFormValue(form, @"grant_type") === @"refresh_token")
    {
        _refreshes++;

        if (OSTFormValue(form, @"refresh_token") === @"ended")
        {
            status = 400;
            json = { error: "invalid_grant", error_description: "Session not active" };
        }
        else
            json = { access_token: OSTTokenFor(@"alice") + "-fresh", refresh_token: "refresh-2", expires_in: 300 };
    }
    else
        status = 404;

    if (json)
        body = JSON.stringify(json);

    done(body, [[ODataURLResponse alloc] initWithURL:[request URL] statusCode:status HTTPVersion:@"HTTP/1.1" headerFields:@{}], nil);
}

- (void)openPage:(CPURL)page
{
    _opened = page;
    _challenge = OSTFormValue([page absoluteString].split("?")[1], @"code_challenge");
}

@end

// A provider whose answers the page may not read (CORS): no response.
@implementation OSTSilentSignIn : ODataSignIn

- (void)send:(CPURLRequest)request done:(Function)done
{
    done(nil, nil, [CPError errorWithDomain:@"ODataXHRTransportErrorDomain" code:0
                                   userInfo:@{ CPLocalizedDescriptionKey: @"No answer from " + [[request URL] absoluteString] }]);
}

@end

// Signing in as the service's $metadata says to: what it asks for; the
// authorization code flow (PKCE and the state checked); the tokens kept,
// refreshed, and a request signed in with them; and the system's secret
// store.
@implementation ODataSignInTest : OJTestCase
{
    CPString _metadata;
    BOOL     _learnt;
    BOOL     _finished;
    CPError  _failed;
}

- (void)setUp
{
    _metadata = OSTMetadata(nil);
    _learnt = NO;
    _finished = NO;
    _failed = nil;
}

// The service signs in with OpenID Connect, its $metadata to anyone.
- (void)signInWithOpenID
{
    _metadata = OSTMetadata(OSTOpenIDConnect);
}

- (OSTFakeSignIn)signInWithSecrets:(id)secrets
{
    var signIn = [[OSTFakeSignIn alloc] initWithServiceRoot:[CPURL URLWithString:OSTServiceRoot] secrets:secrets];

    [signIn setMetadata:_metadata];
    [signIn setClientID:@"catalog"];
    [signIn setRedirectURL:[CPURL URLWithString:@"https://app.test/catalog/"]];
    [signIn setDelegate:self];

    return signIn;
}

- (OSTFakeSignIn)signIn
{
    return [self signInWithSecrets:[[OSTMemorySecrets alloc] init]];
}

- (void)signInDidLearn:(ODataSignIn)signIn { _learnt = YES; }
- (void)signInDidFinish:(ODataSignIn)signIn { _finished = YES; }
- (void)signIn:(ODataSignIn)signIn didFail:(CPError)error { _failed = error; }

// The page that began, gone to the provider; the one that comes back,
// another object over the same secrets, handed the address.
- (OSTFakeSignIn)signInThroughThePageWithSecrets:(id)secrets
{
    var signIn = [self signInWithSecrets:secrets];

    [signIn begin];
    [self assertNotNull:[signIn opened] message:@"the page sent to the provider"];

    var state = OSTFormValue([[signIn opened] absoluteString].split("?")[1], @"state"),
        back = [self signInWithSecrets:secrets];

    [back setChallenge:[signIn challenge]];
    [self assertTrue:[back finishWithURL:[CPURL URLWithString:@"https://app.test/catalog/?state=" + encodeURIComponent(state) + @"&code=code-1"]]];

    return back;
}

- (void)testWhatTheServiceAsksForIsLearnt
{
    var none = [self signIn];

    [none learn];
    [self assertTrue:_learnt];
    [self assert:ODataSignInNone equals:[none kind] message:@"no authorizations: no one asked for"];
    [none begin];
    [self assertTrue:_finished && [none isSignedIn] message:@"nothing to sign in with: done at once"];

    [self signInWithOpenID];
    _learnt = NO;

    var signIn = [self signIn];

    [signIn learn];
    [self assertTrue:_learnt];
    [self assert:ODataSignInOpenID equals:[signIn kind]];
    [self assert:@"https://id.test" equals:[[signIn issuer] absoluteString]];
    [self assertFalse:[signIn isSignedIn]];
}

// PORT: the authorization code flow, in the place of the device flow: the
// page sent to the provider with the client, the redirect, PKCE's S256
// challenge and a state; the code it comes back with exchanged for the
// tokens (PKCE checked), which are kept; then a request of the service
// signed in with them.
- (void)testSigningInByTheAuthorizationCodeFlow
{
    [self signInWithOpenID];

    var secrets = [[OSTMemorySecrets alloc] init],
        first = [self signInWithSecrets:secrets];

    [first begin];

    var page = [[first opened] absoluteString],
        query = page.split("?")[1];

    [self assertTrue:[page hasPrefix:@"https://id.test/auth?"] message:page];
    [self assert:@"code" equals:OSTFormValue(query, @"response_type")];
    [self assert:@"catalog" equals:OSTFormValue(query, @"client_id")];
    [self assert:@"https://app.test/catalog/" equals:OSTFormValue(query, @"redirect_uri")];
    [self assert:@"S256" equals:OSTFormValue(query, @"code_challenge_method")];
    [self assert:@"openid profile" equals:OSTFormValue(query, @"scope") message:@"no offline token unless asked for"];
    [self assertTrue:[OSTFormValue(query, @"state") length] >= 43 message:@"a state of 32 random bytes"];
    [self assertFalse:_finished];

    var signIn = [self signInThroughThePageWithSecrets:secrets];

    [self assertNull:_failed message:[_failed localizedDescription]];
    [self assertTrue:_finished];
    [self assert:1 equals:[signIn exchanges]];
    [self assertTrue:[signIn isSignedIn]];
    [self assert:@"alice" equals:[signIn userName]];
    [self assert:@"alice@example.org" equals:[signIn email] message:@"the token's email, as a service that knows its users by email names them"];
    [self assertNull:[[secrets secretsForAccount:OSTServiceRoot] objectForKey:@"verifier"] message:@"what the exchange needed, forgotten"];

    // A request of the service, signed in with the tokens once it is
    // refused ($metadata not read: no way known), and not without them.
    var configuration = [signIn configuration],
        request = [CPURLRequest requestWithURL:[CPURL URLWithString:OSTServiceRoot + @"Ts"]];

    [configuration signRequest:request];
    [self assertNull:[request valueForHTTPHeaderField:@"Authorization"]];
    [self assertTrue:[configuration refreshCredentials]];
    [configuration signRequest:request];
    [self assert:@"Bearer " + OSTTokenFor(@"alice") equals:[request valueForHTTPHeaderField:@"Authorization"]];
}

// PORT: what is asked of the identity provider, on another origin, has
// none of the headers CPURLRequest gives a request: a browser would ask
// the provider first whether they may be sent (CORS), and Keycloak says no.
- (void)testTheProviderIsAskedWithoutCappuccinosHeaders
{
    [self signInWithOpenID];

    var signIn = [self signInThroughThePageWithSecrets:[[OSTMemorySecrets alloc] init]],
        requests = [signIn requests];

    [self assertTrue:[requests count] >= 1 message:@"the token asked for"];

    for (var i = 0; i < [requests count]; i++)
    {
        var names = [[requests[i] allHTTPHeaderFields] allKeys];

        for (var j = 0; j < names.length; j++)
            [self assertTrue:[@"Accept", @"Content-Type"].indexOf(names[j]) >= 0 message:[[requests[i] URL] absoluteString] + @" has " + names[j]];
    }
}

// PORT: a page whose address is not this sign-in's (no state, another
// state, or a reload after the code was taken) is let be.
- (void)testAnotherAddressIsLetBe
{
    [self signInWithOpenID];

    var secrets = [[OSTMemorySecrets alloc] init],
        signIn = [self signInWithSecrets:secrets];

    [self assertFalse:[signIn finishWithURL:[CPURL URLWithString:@"https://app.test/catalog/?state=s&code=code-1"]] message:@"no sign-in begun"];
    [signIn begin];
    [self assertFalse:[signIn finishWithURL:[CPURL URLWithString:@"https://app.test/catalog/"]]];
    [self assertFalse:[signIn finishWithURL:[CPURL URLWithString:@"https://app.test/catalog/?state=another&code=code-1"]]];
    [self assert:0 equals:[signIn exchanges]];

    var back = [self signInThroughThePageWithSecrets:secrets],
        state = OSTFormValue([[signIn opened] absoluteString].split("?")[1], @"state");

    [self assertFalse:[back finishWithURL:[CPURL URLWithString:@"https://app.test/catalog/?state=" + state + @"&code=code-1"]] message:@"the page reloaded"];
    [self assert:1 equals:[back exchanges]];
    [self assertNull:_failed];
}

// PORT: a code given for another verifier is refused, and so is a
// sign-in the user declined at the provider.
- (void)testARefusedSignInIsAnError
{
    [self signInWithOpenID];

    var secrets = [[OSTMemorySecrets alloc] init],
        signIn = [self signInWithSecrets:secrets];

    [signIn begin];

    var state = OSTFormValue([[signIn opened] absoluteString].split("?")[1], @"state");

    [signIn setChallenge:@"another"];
    [self assertTrue:[signIn finishWithURL:[CPURL URLWithString:@"https://app.test/catalog/?code=code-1&state=" + state]]];
    [self assertTrue:[[_failed localizedDescription] hasSuffix:@"PKCE verification failed"] message:[_failed localizedDescription]];
    [self assertFalse:[signIn isSignedIn]];

    _failed = nil;
    [signIn begin];
    state = OSTFormValue([[signIn opened] absoluteString].split("?")[1], @"state");
    [self assertTrue:[signIn finishWithURL:[CPURL URLWithString:@"https://app.test/catalog/?error=access_denied&state=" + state]]];
    [self assert:@"Signing in was declined." equals:[_failed localizedDescription]];
    [self assertFalse:_finished];
}

// A token run out is refreshed with the refresh token, once. PORT: the
// token there is answers at once, and the next request has the fresh one.
- (void)testAnExpiredTokenIsRefreshed
{
    [self signInWithOpenID];

    var secrets = [[OSTMemorySecrets alloc] init],
        signIn = [self signInThroughThePageWithSecrets:secrets],
        kept = [[secrets secretsForAccount:OSTServiceRoot] mutableCopy];

    [self assert:OSTTokenFor(@"alice") equals:[signIn accessTokenForAuthorization:nil refresh:NO] message:@"good till it runs out"];
    [self assert:0 equals:[signIn refreshes]];

    [kept setObject:new Date().getTime() / 1000 - 10 forKey:@"expires"];
    [secrets setSecrets:kept forAccount:OSTServiceRoot];
    [signIn accessTokenForAuthorization:nil refresh:NO];
    [self assert:1 equals:[signIn refreshes]];
    [self assert:@"refresh-2" equals:[[secrets secretsForAccount:OSTServiceRoot] objectForKey:@"refresh"] message:@"the new refresh token kept"];
    [self assert:OSTTokenFor(@"alice") + @"-fresh" equals:[signIn accessTokenForAuthorization:nil refresh:NO]];
    [self assert:1 equals:[signIn refreshes]];

    // Refused by the service: a fresh one asked for, none given meanwhile.
    [self assertNull:[signIn accessTokenForAuthorization:nil refresh:YES]];
    [self assert:2 equals:[signIn refreshes]];
}

// PORT: a configuration keeps the token it was given; refreshed meanwhile,
// the one it had is refused once it runs out, and the fresh one kept is
// answered at once, without another refresh, so the request is sent again
// with it (issue #7). Refused again, the fresh one is no answer: a refresh.
- (void)testATokenRefreshedMeanwhileIsGivenWhenTheOldOneIsRefused
{
    [self signInWithOpenID];

    var signIn = [self signInThroughThePageWithSecrets:[[OSTMemorySecrets alloc] init]],
        configuration = [signIn configuration],
        request = [CPURLRequest requestWithURL:[CPURL URLWithString:OSTServiceRoot + @"Ts"]];

    [self assertTrue:[configuration refreshCredentials] message:@"asked for a first one"];
    [signIn refresh];
    [self assert:1 equals:[signIn refreshes]];

    [self assertTrue:[configuration refreshCredentials] message:@"the old one refused: the fresh one, at once"];
    [configuration signRequest:request];
    [self assert:@"Bearer " + OSTTokenFor(@"alice") + @"-fresh" equals:[request valueForHTTPHeaderField:@"Authorization"]];
    [self assert:1 equals:[signIn refreshes] message:@"no refresh for it"];

    [self assertFalse:[configuration refreshCredentials] message:@"the fresh one refused: nothing to give yet"];
    [self assert:2 equals:[signIn refreshes] message:@"a refresh asked for"];
}

// PORT: what the sign-in asks for is the app's to say (issue #8).
- (void)testTheScopeIsTheApps
{
    [self signInWithOpenID];

    var signIn = [self signIn];

    [signIn setScope:@"openid profile offline_access"];
    [signIn begin];
    [self assert:@"openid profile offline_access" equals:OSTFormValue([[signIn opened] absoluteString].split("?")[1], @"scope")];
}

// PORT: a code exchange the page gets no answer to (Keycloak refuses
// without CORS's header) says where to look.
- (void)testAnExchangeWithoutAnAnswerSaysWhereToLook
{
    [self signInWithOpenID];

    var secrets = [[OSTMemorySecrets alloc] init],
        signIn = [self signInWithSecrets:secrets];

    [signIn begin];

    var state = OSTFormValue([[signIn opened] absoluteString].split("?")[1], @"state"),
        back = [[OSTSilentSignIn alloc] initWithServiceRoot:[CPURL URLWithString:OSTServiceRoot] secrets:secrets];

    [back setClientID:@"catalog"];
    [back setDelegate:self];
    [self assertTrue:[back finishWithURL:[CPURL URLWithString:@"https://app.test/catalog/?code=code-1&state=" + state]]];
    [self assertTrue:[[_failed localizedDescription] rangeOfString:@"web origins"].location != CPNotFound message:[_failed localizedDescription]];
    [self assertFalse:[back isSignedIn]];
}

// PORT: a refresh token the provider no longer takes ends the sign-in:
// the delegate told, the user to sign in again.
- (void)testAnEndedSessionIsTold
{
    [self signInWithOpenID];

    var secrets = [[OSTMemorySecrets alloc] init],
        signIn = [self signInThroughThePageWithSecrets:secrets],
        kept = [[secrets secretsForAccount:OSTServiceRoot] mutableCopy];

    [kept setObject:@"ended" forKey:@"refresh"];
    [kept setObject:0 forKey:@"expires"];
    [secrets setSecrets:kept forAccount:OSTServiceRoot];
    [signIn accessTokenForAuthorization:nil refresh:NO];
    [self assertTrue:[[_failed localizedDescription] hasPrefix:@"The sign-in has ended"] message:[_failed localizedDescription]];
}

- (void)testNoClientIDIsAnError
{
    [self signInWithOpenID];

    var signIn = [self signIn];

    [signIn setClientID:nil];
    [signIn begin];
    [self assertTrue:[[_failed localizedDescription] rangeOfString:@"client"].location != CPNotFound message:[_failed localizedDescription]];
    [self assertNull:[signIn opened]];
}

// A user and password, for a service that asks for Http basic.
- (void)testAUserAndPassword
{
    _metadata = OSTMetadata(@"<Annotation Term=\"Org.OData.Authorization.V1.Authorizations\"><Collection>" +
                            @"<Record Type=\"Org.OData.Authorization.V1.Http\"><PropertyValue Property=\"Name\" String=\"Basic\"/>" +
                            @"<PropertyValue Property=\"Scheme\" String=\"basic\"/></Record></Collection></Annotation>");

    var signIn = [self signIn];

    [signIn learn];
    [self assert:ODataSignInPassword equals:[signIn kind]];
    [self assertFalse:[signIn isSignedIn]];
    [signIn signInWithUser:@"anna@example.org" password:@"s3cret"];
    [self assertTrue:_finished && [signIn isSignedIn]];
    [self assert:@"anna@example.org" equals:[signIn email]];
    [self assert:@"s3cret" equals:[[signIn credentialForAuthorization:nil] password]];
    [self assertNull:[signIn accessTokenForAuthorization:nil refresh:NO]];
    [signIn signOut];
    [self assertFalse:[signIn isSignedIn]];
}

// PORT: the system's store is the browser's localStorage (here, one that
// stands in for it).
- (void)testTheSystemKeepsSecrets
{
    var items = {};

    globalThis.localStorage = {
        getItem: function(key) { return Object.prototype.hasOwnProperty.call(items, key) ? items[key] : null; },
        setItem: function(key, value) { items[key] = String(value); },
        removeItem: function(key) { delete items[key]; }
    };

    try
    {
        var store = [[ODataSecretStore alloc] initWithServiceName:@"ODataKit tests"];

        [self assertNull:[store secretsForAccount:@"http://example.test/"]];
        [self assertTrue:[store setSecrets:@{ @"refresh": @"r-1", @"kind": 3 } forAccount:@"http://example.test/"]];
        [self assert:@"r-1" equals:[[store secretsForAccount:@"http://example.test/"] objectForKey:@"refresh"]];
        [self assert:3 equals:[[store secretsForAccount:@"http://example.test/"] objectForKey:@"kind"]];
        [self assertNull:[[[ODataSecretStore alloc] initWithServiceName:@"another"] secretsForAccount:@"http://example.test/"]];
        [self assertTrue:[store setSecrets:nil forAccount:@"http://example.test/"]];
        [self assertNull:[store secretsForAccount:@"http://example.test/"]];
    }
    finally
    {
        delete globalThis.localStorage;
    }

    [self assertFalse:[[[ODataSecretStore alloc] initWithServiceName:@"ODataKit tests"] setSecrets:@{} forAccount:@"x"] message:@"no localStorage: nothing kept"];
}

// PORT: SHA-256 is written out here (FIPS 180-4's "abc"; the others as
// Node's crypto computes them, of two blocks and of a verifier).
- (void)testTheChallengeOfAVerifier
{
    [self assert:@"ungWv48Bz-pBQUDeXa4iI7ADYaOWF3qctBD_YfIAFa0" equals:ODataSignInChallengeOfVerifier(@"abc")];
    [self assert:@"47DEQpj8HBSa-_TImW-5JCeuQeRkm5NMpJWZG3hSuFU" equals:ODataSignInChallengeOfVerifier(@"")];
    [self assert:@"wqkI2Y9d-Yet5BtfziEwZ--8wh7yJAISpB5UtefCiuU" equals:ODataSignInChallengeOfVerifier(Array(201).join("a"))];
    [self assert:@"FtKda8tltOVpteN7QbUD-YtGsT_9AT5at82lDjRmFOU" equals:ODataSignInChallengeOfVerifier(@"dBjftJeZ4CVP-mJ0z0FeoSdgHULAg4Rk0e0dRFp6Fd8")];
}

@end
