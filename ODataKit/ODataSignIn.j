/*
 * ODataSignIn.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataSync/ODataSignIn.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

// Signing in to a service as its $metadata says to. A service says how to
// sign in with OData's Authorization vocabulary (with AllowAnonymousMetadata
// its $metadata is readable before signing in): with nothing, with a user
// and password (Http basic), or with OpenID Connect (Keycloak, Authentik,
// ...).
//
// PORT: ODataKit signs in to OpenID Connect by the OAuth device flow (RFC
// 8628): an app with no browser of its own shows a code and a page. Here
// the app is a page in a browser, which signs in the way a browser does:
// by the authorization code flow with PKCE (RFC 6749 section 4.1, RFC
// 7636). -begin sends the page to the identity provider; the provider
// sends it back to -redirectURL with a code, and the page, loaded again,
// hands its address to -finishWithURL:, which exchanges the code for the
// tokens. What the exchange needs (the PKCE verifier, the state, the token
// endpoint) is kept with the tokens meanwhile, since the page that began
// is gone by then.
//
// Tokens are kept in an ODataSecretStore (PORT: the browser's
// localStorage, where ODataKit has the Keychain), or any object that
// answers ODataSecretStoring (by account, the service root; "kind",
// "access", "refresh", ...), and the access token is refreshed before it
// runs out. An ODataSignIn is a credential provider: an
// ODataConfiguration's (-configuration), or a store's
// (ODataIncrementalStoreCredentialProviderOption).
//
// The identity provider's client (clientID): a public client with the
// standard flow on (Keycloak: Standard flow, PKCE method S256), the app's
// page among its valid redirect URIs and its origin among its web origins
// (the token endpoint is asked from the page), whose tokens name the
// service in their audience.

@import <Foundation/Foundation.j>

@import "ODataTransport.j"
@import "ODataConfiguration.j"
@import "ODataSchema.j"

// Where a sign-in's tokens (or password) are kept: by account, the
// service's address. The ODataSecretStoring protocol, informal here.
//   - (CPDictionary)secretsForAccount:(CPString)account;
//   - (BOOL)setSecrets:(CPDictionary)secrets forAccount:(CPString)account;

// What the service asks for (ODataSignInKind).
ODataSignInUnknown  = 0;    // not asked yet
ODataSignInNone     = 1;    // the service asks for no one
ODataSignInPassword = 2;    // a user and password (Http basic)
ODataSignInOpenID   = 3;    // OpenID Connect: PORT: the authorization code flow

// Told, each optional (the ODataSignInDelegate protocol, informal here):
//   - (void)signInDidLearn:(ODataSignIn)signIn;     what the service asks for, learnt (-learn)
//   - (void)signInDidFinish:(ODataSignIn)signIn;
//   - (void)signIn:(ODataSignIn)signIn didFail:(CPError)error;
// PORT: ODataKit's -signIn:showCode:page:completePage: is the device
// flow's, and has no counterpart: the page goes to the provider itself.

ODataSignInErrorDomain = @"ODataSignIn";

var ODSSignInError = function(/* CPString */ what)
{
    return [CPError errorWithDomain:ODataSignInErrorDomain code:1 userInfo:@{ CPLocalizedDescriptionKey: what }];
};

// application/x-www-form-urlencoded, as OAuth posts: everything but the
// unreserved characters percent-encoded.
var ODSSignInPercent = function(/* CPString */ text)
{
    return encodeURIComponent(text).replace(/[!'()*]/g, function(c) { return "%" + c.charCodeAt(0).toString(16).toUpperCase(); });
};

var ODSSignInForm = function(/* CPDictionary */ fields)
{
    var keys = [[fields allKeys] sortedArrayUsingSelector:@selector(compare:)],
        parts = [];

    for (var i = 0; i < keys.length; i++)
        parts.push(ODSSignInPercent(keys[i]) + "=" + ODSSignInPercent(String([fields objectForKey:keys[i]])));

    return parts.join("&");
};

// A JWT's claims, unchecked (the server checks them; the app only shows
// who it is). Plain JavaScript values.
var ODSClaimsOfJWT = function(/* CPString */ jwt)
{
    if (![jwt isKindOfClass:[CPString class]])
        return nil;

    var parts = jwt.split(".");

    if (parts.length < 2)
        return nil;

    var b64 = parts[1].replace(/-/g, "+").replace(/_/g, "/");

    while (b64.length % 4)
        b64 += "=";

    try
    {
        var binary = atob(b64),
            utf8 = "";

        // The payload is UTF-8: a name may be anything.
        for (var i = 0; i < binary.length; i++)
            utf8 += "%" + ("0" + binary.charCodeAt(i).toString(16)).slice(-2);

        var claims = JSON.parse(decodeURIComponent(utf8));

        return claims && typeof claims === "object" && !Array.isArray(claims) ? claims : nil;
    }
    catch (exception)
    {
        return nil;
    }
};

var ODSSignInBase64URL = function(/* Array of bytes */ bytes)
{
    var binary = "";

    for (var i = 0; i < bytes.length; i++)
        binary += String.fromCharCode(bytes[i]);

    return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
};

// PORT: ODataKit's ODSSystemRandomBytes: the browser's (and Node's)
// crypto.getRandomValues; nil where there is none.
var ODSSystemRandomBytes = function(/* int */ count)
{
    var crypto = typeof globalThis !== "undefined" ? globalThis.crypto : nil;

    if (!crypto || typeof crypto.getRandomValues !== "function")
        return nil;

    return Array.prototype.slice.call(crypto.getRandomValues(new Uint8Array(count)));
};

// PORT: ODataKit's ODSSystemSHA256, written out: the browser's
// crypto.subtle.digest answers later, and a PKCE challenge is wanted at
// once (FIPS 180-4).
var ODSSHA256K = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2];

var ODSSystemSHA256 = function(/* Array of bytes */ message)
{
    var h = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19],
        bytes = message.slice(),
        bitLength = message.length * 8;

    bytes.push(0x80);

    while (bytes.length % 64 !== 56)
        bytes.push(0);

    // The length in bits, big-endian, in 64 bits (a message here is far
    // below 2^32 bits).
    bytes.push(0, 0, 0, 0, (bitLength >>> 24) & 0xff, (bitLength >>> 16) & 0xff, (bitLength >>> 8) & 0xff, bitLength & 0xff);

    var rotate = function(x, n) { return (x >>> n) | (x << (32 - n)); },
        w = new Array(64);

    for (var chunk = 0; chunk < bytes.length; chunk += 64)
    {
        for (var t = 0; t < 16; t++)
            w[t] = (bytes[chunk + 4 * t] << 24) | (bytes[chunk + 4 * t + 1] << 16) | (bytes[chunk + 4 * t + 2] << 8) | bytes[chunk + 4 * t + 3];

        for (var t = 16; t < 64; t++)
        {
            var s0 = rotate(w[t - 15], 7) ^ rotate(w[t - 15], 18) ^ (w[t - 15] >>> 3),
                s1 = rotate(w[t - 2], 17) ^ rotate(w[t - 2], 19) ^ (w[t - 2] >>> 10);

            w[t] = (w[t - 16] + s0 + w[t - 7] + s1) | 0;
        }

        var a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], k = h[7];

        for (var t = 0; t < 64; t++)
        {
            var t1 = (k + (rotate(e, 6) ^ rotate(e, 11) ^ rotate(e, 25)) + ((e & f) ^ (~e & g)) + ODSSHA256K[t] + w[t]) | 0,
                t2 = ((rotate(a, 2) ^ rotate(a, 13) ^ rotate(a, 22)) + ((a & b) ^ (a & c) ^ (b & c))) | 0;

            k = g; g = f; f = e; e = (d + t1) | 0;
            d = c; c = b; b = a; a = (t1 + t2) | 0;
        }

        h[0] = (h[0] + a) | 0; h[1] = (h[1] + b) | 0; h[2] = (h[2] + c) | 0; h[3] = (h[3] + d) | 0;
        h[4] = (h[4] + e) | 0; h[5] = (h[5] + f) | 0; h[6] = (h[6] + g) | 0; h[7] = (h[7] + k) | 0;
    }

    var digest = [];

    for (var i = 0; i < 8; i++)
        digest.push((h[i] >>> 24) & 0xff, (h[i] >>> 16) & 0xff, (h[i] >>> 8) & 0xff, h[i] & 0xff);

    return digest;
};

// PKCE (RFC 7636): a verifier of 32 random bytes, base64url; its S256
// challenge, base64url of its SHA-256.
var ODSNewVerifier = function()
{
    var bytes = ODSSystemRandomBytes(32);

    return bytes ? ODSSignInBase64URL(bytes) : nil;
};

// PKCE's S256 challenge of a verifier (RFC 7636): sent with the sign-in.
ODataSignInChallengeOfVerifier = function(/* CPString */ verifier)
{
    var bytes = [];

    for (var i = 0; i < verifier.length; i++)
        bytes.push(verifier.charCodeAt(i) & 0x7f);

    return ODSSignInBase64URL(ODSSystemSHA256(bytes));
};

// The system's: PORT: the browser's localStorage, under the service name
// and the account, where ODataKit has the Keychain (on GNUstep a file
// only the user can read). Any script of the page's origin can read it;
// an app that wants the tokens kept otherwise (only for the tab, in
// sessionStorage; in memory) gives the sign-in its own ODataSecretStoring.
// Where there is no localStorage (under Node) nothing is kept.
@implementation ODataSecretStore : CPObject
{
    CPString _serviceName @accessors(readonly, getter=serviceName);
}

- (id)initWithServiceName:(CPString)serviceName
{
    if (self = [super init])
        _serviceName = [serviceName copy];

    return self;
}

- (id)storage
{
    try
    {
        return typeof globalThis !== "undefined" && globalThis.localStorage ? globalThis.localStorage : nil;
    }
    catch (exception)
    {
        // A browser that keeps nothing for this page (storage blocked)
        // throws at the very mention.
        return nil;
    }
}

- (CPString)keyForAccount:(CPString)account
{
    return _serviceName + "\n" + account;
}

- (CPDictionary)secretsForAccount:(CPString)account
{
    var storage = [self storage],
        text = storage ? storage.getItem([self keyForAccount:account]) : nil;

    if (!text)
        return nil;

    try
    {
        var object = JSON.parse(text);

        return object && typeof object === "object" ? [CPDictionary dictionaryWithJSObject:object] : nil;
    }
    catch (exception)
    {
        return nil;
    }
}

- (BOOL)setSecrets:(CPDictionary)secrets forAccount:(CPString)account
{
    var storage = [self storage];

    if (!storage)
        return NO;

    try
    {
        if (!secrets)
        {
            storage.removeItem([self keyForAccount:account]);
            return YES;
        }

        var object = {},
            keys = [secrets allKeys];

        for (var i = 0; i < keys.length; i++)
            object[keys[i]] = [secrets objectForKey:keys[i]];

        storage.setItem([self keyForAccount:account], JSON.stringify(object));

        return YES;
    }
    catch (exception)
    {
        // Full, or blocked.
        return NO;
    }
}

@end

@implementation ODataSignIn : CPObject
{
    CPURL    _serviceRoot @accessors(readonly, getter=serviceRoot);
    // The identity provider's client the sign-in is made with: needed for
    // OpenID Connect (-begin fails without one).
    CPString _clientID    @accessors(property=clientID);
    id       _delegate    @accessors(property=delegate);
    int      _kind        @accessors(readonly, getter=kind);
    CPURL    _issuer      @accessors(readonly, getter=issuer);
    // PORT: where the provider sends the page back to, one of the
    // client's valid redirect URIs: by default the page's own address,
    // without its query and fragment.
    CPURL    _redirectURL @accessors(property=redirectURL);
    // PORT: what the sign-in asks the provider for: by default "openid
    // profile", where ODataKit always asks for offline_access too. An
    // offline refresh token is not ended by signing out, and a provider
    // may refuse it to a user (Keycloak, without the offline_access
    // role); a provider that gives a refresh token only for
    // offline_access (Auth0, Okta, Entra ID) is asked for it here.
    CPString _scope       @accessors(property=scope);

    id       _secrets;
    CPURL    _authorizationEndpoint;
    CPURL    _tokenEndpoint;
    BOOL     _beginWhenLearnt;
    // PORT: the refresh under way (nothing waits for it), and the timer
    // that refreshes the access token before it runs out.
    BOOL     _refreshing;
    id       _refreshTimer;
    // PORT: the access token last answered with: a configuration keeps it
    // until the service refuses it.
    CPString _given;
}

- (id)initWithServiceRoot:(CPURL)serviceRoot secrets:(id)secrets
{
    if (self = [super init])
    {
        _serviceRoot = [serviceRoot copy];
        _secrets = secrets;
        _scope = @"openid profile";

        var kept = [self kept];

        _kind = [[kept objectForKey:@"kind"] intValue] || ODataSignInUnknown;
        _issuer = [[kept objectForKey:@"issuer"] length] ? [CPURL URLWithString:[kept objectForKey:@"issuer"]] : nil;
        [self refreshLater];
    }

    return self;
}

// MARK: - What is kept

- (CPString)account
{
    return [_serviceRoot absoluteString];
}

- (CPDictionary)kept
{
    return [_secrets secretsForAccount:[self account]] || @{};
}

- (void)keep:(CPDictionary)changes
{
    var now = [[self kept] mutableCopy];

    [now addEntriesFromDictionary:changes];
    [now setObject:_kind forKey:@"kind"];

    if (_issuer)
        [now setObject:[_issuer absoluteString] forKey:@"issuer"];

    [_secrets setSecrets:now forAccount:[self account]];
}

// PORT: what -finishWithURL: needs, kept while the page is at the
// provider; and taken away.
- (void)forget:(CPArray)keys
{
    var now = [[self kept] mutableCopy];

    [now removeObjectsForKeys:keys];
    [_secrets setSecrets:now forAccount:[self account]];
}

- (BOOL)isSignedIn
{
    var k = [self kept];

    if (_kind === ODataSignInNone)
        return YES;

    if (_kind === ODataSignInPassword)
        return [[k objectForKey:@"user"] length] > 0;

    return [[k objectForKey:@"refresh"] length] > 0 || [[k objectForKey:@"access"] length] > 0;
}

- (BOOL)signedIn
{
    return [self isSignedIn];
}

// Who: preferred_username (or e-mail, or the subject), from the tokens.
- (CPString)userName
{
    var k = [self kept];

    if (_kind === ODataSignInPassword)
        return [k objectForKey:@"user"];

    return [k objectForKey:@"name"];
}

// The signed-in user's email, as the identity provider's token says it
// (its email claim), which a service that knows its users by email names
// them by; nil when the token says none (or for a user and password: the
// user, when it is an email). Kept from the tokens of a sign-in made
// before there was this too: read from the access token kept.
- (CPString)email
{
    var k = [self kept];

    if (_kind === ODataSignInPassword)
    {
        var user = [k objectForKey:@"user"];

        return [user isKindOfClass:[CPString class]] && user.indexOf("@") >= 0 ? user : nil;
    }

    var email = [k objectForKey:@"email"];

    if (![email isKindOfClass:[CPString class]])
    {
        var claims = ODSClaimsOfJWT([k objectForKey:@"access"]);

        email = claims ? claims.email : nil;
    }

    return [email isKindOfClass:[CPString class]] && [email length] ? email : nil;
}

// The tokens (or password) forgotten.
- (void)signOut
{
    [self cancel];
    [_secrets setSecrets:@{ @"kind": _kind, @"issuer": [_issuer absoluteString] || @"" } forAccount:[self account]];
}

// MARK: - Talking

// How it asks: a test overrides it, to answer as a service and a provider
// would. done(data, response, error): the body as text, a
// CPHTTPURLResponse (its -statusCode), a CPError when there was no answer.
// PORT: through the default transport (XMLHttpRequest), where ODataKit
// has NSURLSession.
- (void)send:(CPURLRequest)request done:(Function)done
{
    var exchange = [[ODataExchange alloc] initWithRequest:request target:self action:@selector(exchangeDidFinish:)];

    [exchange setContext:done];
    [ODataDefaultTransport() startExchange:exchange];
}

- (void)exchangeDidFinish:(ODataExchange)exchange
{
    var response = [exchange URLResponse];

    [exchange context]([exchange data], [response respondsToSelector:@selector(statusCode)] ? response : nil, [exchange error]);
}

// PORT: a request without the headers CPURLRequest gives every request
// (If-Modified-Since, X-Requested-With, Cache-Control). The identity
// provider is on another origin, and a browser asks it first whether a
// request with headers like those may be sent (CORS), which a provider
// does not allow (Keycloak does not): the request is never sent.
- (CPURLRequest)requestWithURL:(CPURL)url
{
    var r = [CPURLRequest requestWithURL:url];

    [r setValue:nil forHTTPHeaderField:@"If-Modified-Since"];
    [r setValue:nil forHTTPHeaderField:@"X-Requested-With"];
    [r setValue:nil forHTTPHeaderField:@"Cache-Control"];

    return r;
}

- (CPURLRequest)post:(CPURL)url form:(CPDictionary)form
{
    var r = [self requestWithURL:url];

    [r setHTTPMethod:@"POST"];
    [r setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    [r setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [r setHTTPBody:ODSSignInForm(form)];

    return r;
}

// A JSON object's members, plain JavaScript values; nil for anything else.
var ODSSignInJSON = function(/* CPString */ data)
{
    try
    {
        var json = data ? JSON.parse(data) : nil;

        return json && typeof json === "object" && !Array.isArray(json) ? json : nil;
    }
    catch (exception)
    {
        return nil;
    }
};

var ODSSignInString = function(value)
{
    return typeof value === "string" && value.length ? value : nil;
};

// The delegate told. PORT: there is one thread: told at once.
- (void)tell:(SEL)selector
{
    if ([_delegate respondsToSelector:selector])
        [_delegate performSelector:selector withObject:self];
}

- (void)fail:(CPError)error
{
    [self cancel];

    if ([_delegate respondsToSelector:@selector(signIn:didFail:)])
        [_delegate signIn:self didFail:error];
}

// MARK: - Learning what the server asks for

// What the service asks for, from its $metadata; the delegate told.
- (void)learn
{
    var r = [self requestWithURL:[CPURL URLWithString:@"$metadata" relativeToURL:_serviceRoot]];

    [r setValue:@"application/xml" forHTTPHeaderField:@"Accept"];
    [self send:r done:function(data, response, error)
    {
        if (!data || [response statusCode] != 200)
        {
            [self fail:error || ODSSignInError(@"The server did not say how to sign in (HTTP " + ([response statusCode] || 0) + @").")];
            return;
        }

        var schema = [ODataSchema schemaWithData:data error:nil],
            authorizations = [schema authorizations] || [],
            kind = ODataSignInNone,
            issuer = nil;

        for (var i = 0; i < authorizations.length; i++)
        {
            var a = authorizations[i];

            if ([a kind] === @"OpenIDConnect" && [a issuerURL])
            {
                kind = ODataSignInOpenID;
                issuer = [a issuerURL];
                break;
            }

            if ([a kind] === @"Http" && [[a scheme] lowercaseString] === @"basic")
                kind = ODataSignInPassword;
        }

        _kind = kind;
        _issuer = issuer;
        [self keep:@{}];
        [self tell:@selector(signInDidLearn:)];

        if (_beginWhenLearnt)
        {
            _beginWhenLearnt = NO;
            [self begin];
        }
    }];
}

// MARK: - The authorization code flow

// PORT: in the place of ODataKit's device flow. OpenID Connect: the page
// sent to the provider (learnt first, when not yet), to come back to
// -redirectURL, where -finishWithURL: takes it; a service that asks for
// no one: finished at once.
- (void)begin
{
    if (_kind === ODataSignInUnknown)
    {
        _beginWhenLearnt = YES;
        [self learn];
        return;
    }

    if (_kind !== ODataSignInOpenID)
    {
        [self tell:@selector(signInDidFinish:)];
        return;
    }

    if (![_clientID length])
    {
        [self fail:ODSSignInError(@"No client to sign in with: the identity provider's client ID is not set.")];
        return;
    }

    if (_authorizationEndpoint && _tokenEndpoint)
    {
        [self openAuthorizationPage];
        return;
    }

    // The provider's endpoints, from its discovery document.
    [self discover:function(error)
    {
        if (!_authorizationEndpoint || !_tokenEndpoint)
        {
            [self fail:error || ODSSignInError(@"The sign-in provider has no sign-in page (OAuth 2.0 authorization code flow).")];
            return;
        }

        [self openAuthorizationPage];
    }];
}

- (CPURL)discoveryURL
{
    var issuer = [_issuer absoluteString];

    return issuer ? [CPURL URLWithString:issuer + ([issuer hasSuffix:@"/"] ? @".well-known/openid-configuration" : @"/.well-known/openid-configuration")] : nil;
}

// PORT: ODataKit's -discoverAndWait, which nothing may do here: the
// endpoints read, then done(error).
- (void)discover:(Function)done
{
    var discovery = [self discoveryURL];

    if (!discovery)
    {
        done(nil);
        return;
    }

    [self send:[self requestWithURL:discovery] done:function(data, response, error)
    {
        var d = ODSSignInJSON(data) || {};

        if (ODSSignInString(d.token_endpoint))
            _tokenEndpoint = [CPURL URLWithString:d.token_endpoint];

        if (ODSSignInString(d.authorization_endpoint))
            _authorizationEndpoint = [CPURL URLWithString:d.authorization_endpoint];

        done(error);
    }];
}

// The page's address without its query and fragment: what the provider
// sends the page back to unless -redirectURL says otherwise.
- (CPURL)pageURL
{
    var href = typeof window !== "undefined" && window.location ? String(window.location.href) : nil;

    return href ? [CPURL URLWithString:href.replace(/[?#].*$/, "")] : nil;
}

- (CPURL)redirectURL
{
    return _redirectURL || [self pageURL];
}

- (void)openAuthorizationPage
{
    var verifier = ODSNewVerifier(),
        state = ODSNewVerifier(),
        redirect = [self redirectURL];

    if (!verifier || !state)
    {
        [self fail:ODSSignInError(@"The system gave no random bytes to sign in with.")];
        return;
    }

    if (!redirect)
    {
        [self fail:ODSSignInError(@"No page for the sign-in to come back to: set the redirect URL.")];
        return;
    }

    // Kept for the page that comes back, which is another.
    [self keep:@{ @"verifier": verifier, @"state": state, @"redirect": [redirect absoluteString],
                  @"tokenEndpoint": [_tokenEndpoint absoluteString] }];

    var endpoint = [_authorizationEndpoint absoluteString],
        query = ODSSignInForm(@{ @"response_type": @"code", @"client_id": _clientID, @"redirect_uri": [redirect absoluteString],
                                 @"scope": _scope || @"openid", @"state": state,
                                 @"code_challenge": ODataSignInChallengeOfVerifier(verifier), @"code_challenge_method": @"S256" });

    [self openPage:[CPURL URLWithString:endpoint + (endpoint.indexOf("?") >= 0 ? "&" : "?") + query]];
}

// How the page goes to the provider: a test overrides it.
- (void)openPage:(CPURL)page
{
    window.location.assign([page absoluteString]);
}

// The page come back from the provider: its address (window.location.href),
// handed over when the page loads. NO when it is not this sign-in's (no
// state, or another's), and nothing is done; else YES, the code exchanged
// for the tokens (-signInDidFinish:) or the refusal told (-signIn:didFail:).
// The app takes the code out of the address bar after
// (history.replaceState), so a reload does not hand it over again.
- (BOOL)finishWithURL:(CPURL)url
{
    var k = [self kept],
        state = [k objectForKey:@"state"],
        query = {},
        text = [url absoluteString] || @"",
        start = text.indexOf("?");

    if (start < 0 || ![state length])
        return NO;

    var pairs = text.slice(start + 1).replace(/#.*$/, "").split("&");

    for (var i = 0; i < pairs.length; i++)
    {
        var eq = pairs[i].indexOf("="),
            name = eq < 0 ? pairs[i] : pairs[i].slice(0, eq),
            value = eq < 0 ? "" : pairs[i].slice(eq + 1);

        try
        {
            query[decodeURIComponent(name.replace(/\+/g, " "))] = decodeURIComponent(value.replace(/\+/g, " "));
        }
        catch (exception)
        {
        }
    }

    if (query.state !== state)
        return NO;

    var verifier = [k objectForKey:@"verifier"],
        redirect = [k objectForKey:@"redirect"],
        token = [k objectForKey:@"tokenEndpoint"];

    [self forget:[@"verifier", @"state", @"redirect", @"tokenEndpoint"]];

    if (query.error)
    {
        [self fail:query.error === "access_denied" ? ODSSignInError(@"Signing in was declined.")
                                                   : ODSSignInError(@"Signing in failed: " + (query.error_description || query.error))];
        return YES;
    }

    if (!query.code || ![token length])
    {
        [self fail:ODSSignInError(@"Signing in failed: the sign-in provider sent no code.")];
        return YES;
    }

    _tokenEndpoint = [CPURL URLWithString:token];

    var r = [self post:_tokenEndpoint form:@{ @"grant_type": @"authorization_code", @"code": query.code, @"redirect_uri": redirect,
                                              @"client_id": _clientID || @"", @"code_verifier": verifier }];

    [self send:r done:function(data, response, error)
    {
        var d = ODSSignInJSON(data) || {};

        if ([response statusCode] == 200 && ODSSignInString(d.access_token))
        {
            [self keepTokens:d];
            [self tell:@selector(signInDidFinish:)];
            return;
        }

        // No answer the page may read: the provider answered without
        // CORS's header, as Keycloak answers a refusal (a scope it does not
        // give the user, a code it does not take), or this page is not
        // among the client's web origins.
        if (!response)
            [self fail:ODSSignInError(@"The sign-in provider did not answer this page (" + [_tokenEndpoint absoluteString] +
                                      @"): it refused the sign-in without saying why here (its log says), or the page's origin is not among its client's web origins.")];
        else
            [self fail:ODSSignInError(@"Signing in failed: " + (d.error_description || d.error || @"no answer"))];
    }];

    return YES;
}

- (void)keepTokens:(id)d
{
    var k = @{ @"access": d.access_token,
               @"expires": new Date().getTime() / 1000 + (Number(d.expires_in) || 300) };

    if (ODSSignInString(d.refresh_token))
        [k setObject:d.refresh_token forKey:@"refresh"];

    var claims = ODSClaimsOfJWT(ODSSignInString(d.id_token) || d.access_token) || {},
        name = claims.preferred_username || claims.email || claims.sub;

    if (typeof name === "string")
        [k setObject:name forKey:@"name"];

    if (typeof claims.email === "string")
        [k setObject:claims.email forKey:@"email"];

    [self keep:k];
    [self refreshLater];
}

- (void)cancel
{
    [self stopRefreshing];
    _beginWhenLearnt = NO;
}

- (void)signInWithUser:(CPString)user password:(CPString)password
{
    [self keep:@{ @"user": user || @"", @"password": password || @"" }];
    [self tell:@selector(signInDidFinish:)];
}

// MARK: - The credentials

// A configuration for the service, its credentials this sign-in's: asked
// for once the service refuses a request (the reads of a store need not
// wait for $metadata, which a service may keep behind the sign-in).
- (ODataConfiguration)configuration
{
    var c = [[ODataConfiguration alloc] initWithURL:_serviceRoot options:nil];

    [c setCredentialProvider:self];

    return c;
}

// The access token. PORT: ODataKit waits there for the provider to give
// a fresh one when it ran out or the server refused it (refresh); here
// nothing may wait, and the one there is answers at once. A fresh one is
// asked for meanwhile, and the next request has it: the access token is
// refreshed before it runs out (-refreshLater). A configuration keeps the
// token it was given until the service refuses it: then, if the one kept
// is another and still good (refreshed meanwhile), it is answered with at
// once, and the client sends the request again with it; else a refresh is
// asked for, nil is answered, and the app asks again.
- (CPString)accessTokenForAuthorization:(id)authorization refresh:(BOOL)refresh
{
    if (_kind !== ODataSignInOpenID)
        return nil;

    var k = [self kept],
        access = [k objectForKey:@"access"],
        expires = [[k objectForKey:@"expires"] doubleValue] || 0;

    var good = [access length] && expires - 30 > new Date().getTime() / 1000;

    // PORT: refused (refresh) while the one kept is good and another than
    // the one last answered with: it was refreshed meanwhile, and the
    // configuration still had the one before. That one at once, and the
    // request is sent again with it.
    if (good && (!refresh || access !== _given))
        return (_given = access);

    if ([[k objectForKey:@"refresh"] length])
        [self refresh];

    if (refresh)
        return nil;

    return (_given = access);
}

// PORT: the refresh, asked for and not waited for: the token endpoint
// discovered first when it is not known yet. A refresh token the provider
// refuses (the session ended there) is told as a failure: the user signs
// in again.
- (void)refresh
{
    var token = [[self kept] objectForKey:@"refresh"];

    if (_refreshing || ![token length])
        return;

    _refreshing = YES;

    var ask = function()
    {
        if (!_tokenEndpoint)
        {
            _refreshing = NO;
            return;
        }

        [self send:[self post:_tokenEndpoint form:@{ @"grant_type": @"refresh_token", @"refresh_token": token, @"client_id": _clientID || @"" }]
              done:function(data, response, error)
        {
            _refreshing = NO;

            var d = ODSSignInJSON(data) || {};

            if ([response statusCode] == 200 && ODSSignInString(d.access_token))
                [self keepTokens:d];
            else if (response && d.error === "invalid_grant")
                [self fail:ODSSignInError(@"The sign-in has ended: " + (d.error_description || d.error) + @". Sign in again.")];
        }];
    };

    if (_tokenEndpoint)
        ask();
    else
        [self discover:function(error) { ask(); }];
}

// PORT: the access token refreshed a minute before it runs out (at once
// when it has), while there is a refresh token.
- (void)refreshLater
{
    [self stopRefreshing];

    var k = [self kept];

    if (_kind !== ODataSignInOpenID || ![[k objectForKey:@"refresh"] length])
        return;

    var expires = [[k objectForKey:@"expires"] doubleValue] || 0,
        // A browser's timer fires at once past 2^31 - 1 ms (24.8 days).
        delay = Math.min(2147483647, Math.max(0, (expires - 60) * 1000 - new Date().getTime()));

    _refreshTimer = setTimeout(function()
    {
        _refreshTimer = nil;
        [self refresh];
    }, delay);

    // Under Node, a timer holds the process open: not this one.
    if (_refreshTimer && typeof _refreshTimer.unref === "function")
        _refreshTimer.unref();
}

- (void)stopRefreshing
{
    if (_refreshTimer)
        clearTimeout(_refreshTimer);

    _refreshTimer = nil;
}

- (CPURLCredential)credentialForAuthorization:(id)authorization
{
    if (_kind !== ODataSignInPassword)
        return nil;

    var k = [self kept];

    return [[k objectForKey:@"user"] length] ? [CPURLCredential credentialWithUser:[k objectForKey:@"user"] password:[k objectForKey:@"password"] || @""
                                                                          persistence:CPURLCredentialPersistenceNone] : nil;
}

@end
