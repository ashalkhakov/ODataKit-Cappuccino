/*
 * ODataConfiguration.j
 * ODataKit for Cappuccino
 *
 * Translated from ODataKit's Source/ODataIncrementalStore/ODataConfiguration.m.
 * Copyright (C) 2026 OIS contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

@import <Foundation/Foundation.j>
@import <CoreData/CoreData.j>

// `authorizations` are ODataSchemaAuthorizations (ODataSchema.j), which the
// store sets from $metadata; without a schema what reads one reads nil.

ODataIncrementalStoreAccessTokenOption = @"ODataIncrementalStoreAccessToken";
ODataIncrementalStoreUsernameOption = @"ODataIncrementalStoreUsername";
ODataIncrementalStorePasswordOption = @"ODataIncrementalStorePassword";
ODataIncrementalStoreTimeoutOption = @"ODataIncrementalStoreTimeout";
ODataIncrementalStorePostOnObtainPermanentIDsOption = @"ODataIncrementalStorePostOnObtainPermanentIDs";
ODataIncrementalStoreTransportOption = @"ODataIncrementalStoreTransport";
// A CPString: an API key, sent as the service's Authorization.ApiKey says
// (its KeyName, in a header, the query or a cookie).
ODataIncrementalStoreAPIKeyOption = @"ODataIncrementalStoreAPIKey";
// An object that answers what ODataCredentialProviding asks (below).
ODataIncrementalStoreCredentialProviderOption = @"ODataIncrementalStoreCredentialProvider";
// Posted by the store when a response carries Core.Messages:
// ODataMessagesKey holds the ODataMessages, ODataMessagesURLKey the
// request's URL, and ODataMessagesObjectIDKey the object they are about,
// when they are about one (a POST's, a PATCH's, a fetched row's own).
ODataIncrementalStoreDidReceiveMessagesNotification = @"ODataIncrementalStoreDidReceiveMessagesNotification";
ODataMessagesKey = @"ODataMessages";
ODataMessagesURLKey = @"ODataMessagesURL";
ODataMessagesObjectIDKey = @"ODataMessagesObjectID";
// A CPArray of entity names: the entities
// -fetchRemoteChangesWithCompletionHandler: tracks.
// Unset, every entity with an entity set of its own.
ODataIncrementalStoreTrackedEntitiesOption = @"ODataIncrementalStoreTrackedEntities";
// Where downloaded streams are kept (ODataStreamTransfer).
// PORT: kept for its name; there are no files here, and a stream that was
// downloaded is kept by the store (ODataStreamTransfer.j).
ODataIncrementalStoreStreamDirectoryOption = @"ODataIncrementalStoreStreamDirectory";
// A BOOL, default NO: requests prefer respond-async (Part 1 section
// 8.2.8.8). A service may then answer one that takes its time with 202
// and a status monitor, which the client polls, as Retry-After asks, until
// it has the answer; callers see only the answer. For long work (a large
// $batch, a slow action) behind proxies that cut long requests off.
ODataIncrementalStoreRespondAsyncOption = @"ODataIncrementalStoreRespondAsync";
// A BOOL, default YES: with a service that speaks 4.01, send a $batch in
// the JSON batch format rather than multipart. A service that refuses it
// gets multipart from then on.
ODataIncrementalStoreJSONBatchOption = @"ODataIncrementalStoreJSONBatch";
// A BOOL: address entities as Products/1 rather than Products(1) (Part 2
// section 4.3.6). Unset, the store does so when $metadata says the
// service supports it (Capabilities.KeyAsSegmentSupported).
ODataIncrementalStoreKeyAsSegmentOption = @"ODataIncrementalStoreKeyAsSegment";
// A CPString, default @"4.01": the OData-MaxVersion requests carry, the
// newest protocol version the store will speak. The store speaks the
// newer of 4.0 and 4.01 that both this and the service's $metadata
// allow, and writes its requests in that version: see `version`.
ODataIncrementalStoreMaxVersionOption = @"ODataIncrementalStoreMaxVersion";
// A BOOL, default YES: ask for IEEE754Compatible=true, so Int64 and
// Decimal values travel as strings and keep every digit. Turn it off only
// for a service that rejects the parameter.
ODataIncrementalStoreIEEE754CompatibleOption = @"ODataIncrementalStoreIEEE754Compatible";
// A BOOL, default YES: send a save of two or more requests as one $batch
// change set, so it takes effect whole or not at all. A service that
// refuses $batch gets the requests one at a time regardless.
ODataIncrementalStoreBatchSavesOption = @"ODataIncrementalStoreBatchSaves";
// A BOOL, default NO: fail to open when the model does not match the
// service's $metadata, rather than report it in metadataProblems.
ODataIncrementalStoreRequireMatchingModelOption = @"ODataIncrementalStoreRequireMatchingModel";
ODataIncrementalStoreType = @"ODataIncrementalStore";

// LATER: ODataPropertyMapper.j - ODataPropertyNaming is its; said here
// too, with the same values, until the configuration can import it.
ODataPropertyNamingAsIs = 0;
ODataPropertyNamingPascalCase = 1;

// CAPPUCCINO: Foundation has no CPURLCredential. What a credential
// provider answers -credentialForAuthorization: with: a user and a
// password.
CPURLCredentialPersistenceNone = 0;

@implementation CPURLCredential : CPObject
{
    CPString _user     @accessors(readonly, getter=user);
    CPString _password @accessors(readonly, getter=password);
}

+ (id)credentialWithUser:(CPString)user password:(CPString)password persistence:(int)persistence
{
    return [[self alloc] initWithUser:user password:password persistence:persistence];
}

- (id)initWithUser:(CPString)user password:(CPString)password persistence:(int)persistence
{
    if (self = [super init])
    {
        _user = user;
        _password = password;
    }

    return self;
}

@end

// Credentials for the way to sign in a service declares, when the
// configuration has none of its own, or the ones it had are refused: the
// ODataCredentialProviding protocol, informal here, each method optional.
// Asked as the request is made, and answered at once: a provider that
// refreshes a token over the network gives the one it has, and the fresh
// one when it is asked again.
//
// A bearer token: for OpenIDConnect, the OAuth2 flows, Http bearer (its
// issuer and the scopes the service needs are in the authorization). With
// no way known (none declared, or $metadata not read, as where it is behind
// the sign-in), asked once the service refuses a request, authorization
// nil. refresh: the last one it gave was answered 401.
//   - (CPString)accessTokenForAuthorization:(ODataSchemaAuthorization)authorization refresh:(BOOL)refresh;
// A user and password, for Http basic.
//   - (CPURLCredential)credentialForAuthorization:(ODataSchemaAuthorization)authorization;
// A key, for ApiKey.
//   - (CPString)APIKeyForAuthorization:(ODataSchemaAuthorization)authorization;

var OISSetBasic = function(/* CPURLRequest */ request, /* CPURLCredential */ credential)
{
    var pair = ([credential user] || @"") + @":" + ([credential password] || @""),
        // The pair's UTF-8, in base64.
        b64 = btoa(unescape(encodeURIComponent(pair)));

    [request setValue:@"Basic " + b64 forHTTPHeaderField:@"Authorization"];
};

@implementation ODataConfiguration : CPObject
{
    CPURL    _serviceRoot        @accessors(property=serviceRoot);
    CPString _accessToken        @accessors(property=accessToken);
    CPString _username           @accessors(property=username);
    CPString _password           @accessors(property=password);
    CPString _apiKey             @accessors(property=apiKey);
    id       _credentialProvider @accessors(property=credentialProvider);
    // The ways to sign in the service declares ($metadata's Authorization
    // vocabulary); the store sets them once it has read it. Requests are
    // signed the first way the credentials here, or the provider's, can: a
    // bearer token, a user and password, or an API key where the service
    // wants it. None declared: a bearer token if there is one, else basic.
    CPArray  _authorizations     @accessors(property=authorizations);
    CPTimeInterval _timeout      @accessors(property=timeout);
    int      _naming             @accessors(property=naming);
    BOOL     _postOnObtainPermanentIDs @accessors(property=postOnObtainPermanentIDs);
    BOOL     _IEEE754Compatible  @accessors(property=IEEE754Compatible);
    BOOL     _batchSaves         @accessors(property=batchSaves);
    // $batch as JSON (4.01) rather than multipart: set by the store once it
    // knows the service speaks 4.01, where ODataIncrementalStoreJSONBatchOption
    // allows it.
    BOOL     _JSONBatch          @accessors(property=JSONBatch);
    BOOL     _JSONBatchAllowed   @accessors(readonly, getter=JSONBatchAllowed);
    // Requests that change something carry Repeatability-Request-ID and
    // Repeatability-First-Sent (OData Repeatable Requests). Set from
    // $metadata (Repeatability.Supported on the container).
    // LATER: one that gets no answer at all is sent again, as it was, up
    // to twice; the client's waiting -sendRequest:error: does that.
    BOOL     _repeatable         @accessors(property=repeatable);
    // ODataIncrementalStoreRespondAsyncOption; and how long to poll a status
    // monitor before giving up (and DELETE-ing it). Default: 600 seconds.
    BOOL     _respondAsync       @accessors(property=respondAsync);
    CPTimeInterval _asyncTimeout @accessors(property=asyncTimeout);
    CPString _maxVersion         @accessors(property=maxVersion);
    // The OData-Version requests carry, and the one their URLs and bodies are
    // written in: 4.0 until the store has read $metadata.
    CPString _version            @accessors(property=version);
    CPString _userAgent          @accessors(property=userAgent);
    CPString _providedToken;
}

- (id)initWithURL:(CPURL)url options:(CPDictionary)options
{
    if (self = [super init])
    {
        var abs = [url absoluteString] || @"";

        if (abs.length && ![abs hasSuffix:@"/"])
            abs = abs + @"/";

        _serviceRoot = (abs.length ? [CPURL URLWithString:abs] : nil) || url;
        _accessToken = [options objectForKey:ODataIncrementalStoreAccessTokenOption];
        _username = [options objectForKey:ODataIncrementalStoreUsernameOption];
        _password = [options objectForKey:ODataIncrementalStorePasswordOption];
        _apiKey = [options objectForKey:ODataIncrementalStoreAPIKeyOption];
        _credentialProvider = [options objectForKey:ODataIncrementalStoreCredentialProviderOption];

        // An option that is NO or 0 is there: asked whether it is nil.
        var timeout = [options objectForKey:ODataIncrementalStoreTimeoutOption];
        _timeout = timeout != nil ? [timeout doubleValue] : 60.0;
        _naming = ODataPropertyNamingPascalCase;

        var post = [options objectForKey:ODataIncrementalStorePostOnObtainPermanentIDsOption];
        _postOnObtainPermanentIDs = post != nil ? [post boolValue] : YES;

        var ieee = [options objectForKey:ODataIncrementalStoreIEEE754CompatibleOption];
        _IEEE754Compatible = ieee != nil ? [ieee boolValue] : YES;

        var batch = [options objectForKey:ODataIncrementalStoreBatchSavesOption];
        _batchSaves = batch != nil ? [batch boolValue] : YES;
        _respondAsync = !![[options objectForKey:ODataIncrementalStoreRespondAsyncOption] boolValue];

        var JSONBatch = [options objectForKey:ODataIncrementalStoreJSONBatchOption];
        _JSONBatchAllowed = JSONBatch != nil ? [JSONBatch boolValue] : YES;
        _JSONBatch = NO;
        _repeatable = NO;
        _asyncTimeout = 600;

        var maxVersion = [options objectForKey:ODataIncrementalStoreMaxVersionOption];
        _maxVersion = [maxVersion isKindOfClass:[CPString class]] ? maxVersion : @"4.01";
        _version = @"4.0";
        // PORT: named for what it runs on; a browser sends its own anyway.
        _userAgent = @"ODataIncrementalStore/1.0 (LGPL-2.1; Cappuccino)";
    }

    return self;
}

// The version to speak with a service that speaks `serviceVersion`.
- (CPString)versionForService:(CPString)serviceVersion
{
    // A service that says nothing is taken to speak 4.01, as a message to
    // nil makes it in ODataKit.
    var service401 = serviceVersion == nil || [serviceVersion compare:@"4.01" options:CPNumericSearch] != CPOrderedAscending,
        client401 = _maxVersion == nil || [_maxVersion compare:@"4.01" options:CPNumericSearch] != CPOrderedAscending;

    return service401 && client401 ? @"4.01" : @"4.0";
}

- (void)applyToRequest:(CPURLRequest)request
{
    var method = [request HTTPMethod] || @"GET";

    if (_repeatable && method !== @"GET" && method !== @"HEAD" &&
        ![request valueForHTTPHeaderField:@"Repeatability-Request-ID"])
    {
        [request setValue:[[CPUUID UUID] UUIDString] forHTTPHeaderField:@"Repeatability-Request-ID"];
        // An IMF-fixdate: EEE, dd MMM yyyy HH:mm:ss 'GMT'.
        [request setValue:new Date().toUTCString() forHTTPHeaderField:@"Repeatability-First-Sent"];
    }

    if (_respondAsync)
    {
        var prefer = [request valueForHTTPHeaderField:@"Prefer"];

        if (!prefer || prefer.toLowerCase().indexOf(@"respond-async") === -1)
            [request setValue:[prefer length] ? prefer + @",respond-async" : @"respond-async" forHTTPHeaderField:@"Prefer"];
    }

    // JSON is the default, not a rule: $metadata asks for XML and $count for
    // text, and a service answers 406 or 415 when Accept rules those out.
    // IEEE754Compatible=true: Int64 and Decimal as strings, both ways
    // (JSON Format section 3.2), so no digit goes through a double.
    var json = _IEEE754Compatible ? @"application/json;odata.metadata=minimal;IEEE754Compatible=true"
                                  : @"application/json;odata.metadata=minimal";

    if (![request valueForHTTPHeaderField:@"Accept"])
        [request setValue:json forHTTPHeaderField:@"Accept"];

    // A stream's body is no string, and answers no message.
    var body = [request HTTPBody];

    if (body != nil && (body.isa === undefined || [body length]) && ![request valueForHTTPHeaderField:@"Content-Type"])
        [request setValue:json forHTTPHeaderField:@"Content-Type"];

    [request setValue:_version forHTTPHeaderField:@"OData-Version"];
    [request setValue:_maxVersion forHTTPHeaderField:@"OData-MaxVersion"];
    [request setValue:_userAgent forHTTPHeaderField:@"User-Agent"];
    [request setTimeoutInterval:_timeout];
    [self signRequest:request];
}

// MARK: Signing in

- (id)provider
{
    return _credentialProvider;
}

- (CPString)bearerTokenFor:(id)authorization
{
    if ([_accessToken length])
        return _accessToken;

    if (!_providedToken && [[self provider] respondsToSelector:@selector(accessTokenForAuthorization:refresh:)])
        _providedToken = [[self provider] accessTokenForAuthorization:authorization refresh:NO];

    return _providedToken;
}

- (CPURLCredential)basicCredentialFor:(id)authorization
{
    if (_username)
        return [CPURLCredential credentialWithUser:_username password:_password || @"" persistence:CPURLCredentialPersistenceNone];

    return [[self provider] respondsToSelector:@selector(credentialForAuthorization:)] ? [[self provider] credentialForAuthorization:authorization] : nil;
}

- (CPString)keyFor:(id)authorization
{
    if ([_apiKey length])
        return _apiKey;

    return [[self provider] respondsToSelector:@selector(APIKeyForAuthorization:)] ? [[self provider] APIKeyForAuthorization:authorization] : nil;
}

// The first way to sign in the credentials can take.
- (id)authorization
{
    for (var i = 0, count = [_authorizations count] || 0; i < count; i++)
    {
        var authorization = _authorizations[i];

        if ([authorization usesBearerToken])
        {
            if ([_accessToken length] || [[self provider] respondsToSelector:@selector(accessTokenForAuthorization:refresh:)])
                return authorization;
        }
        else if ([authorization kind] === @"Http")
        {
            if (_username || [[self provider] respondsToSelector:@selector(credentialForAuthorization:)])
                return authorization;
        }
        else if ([authorization kind] === @"ApiKey")
        {
            if ([_apiKey length] || [[self provider] respondsToSelector:@selector(APIKeyForAuthorization:)])
                return authorization;
        }
    }

    return nil;
}

- (void)signRequest:(CPURLRequest)request
{
    var authorization = [self authorization];

    if (!authorization)
    {
        // None declared, or $metadata not read yet (as where it is behind the
        // sign-in): a bearer token if there is one, given or one the provider
        // gave once the service refused a request (-refreshCredentials), else
        // a user and password, given or a provider's that gives no tokens.
        // Declared, but none these credentials can take: the ones given.
        var declared = [_authorizations count] > 0,
            token = _accessToken;

        if (![token length] && !declared)
            token = _providedToken;

        var tokens = [[self provider] respondsToSelector:@selector(accessTokenForAuthorization:refresh:)],
            credential = [token length] || (!_username && (declared || tokens)) ? nil : [self basicCredentialFor:nil];

        if ([token length])
            [request setValue:@"Bearer " + token forHTTPHeaderField:@"Authorization"];
        else if (credential)
            OISSetBasic(request, credential);

        return;
    }

    if ([authorization usesBearerToken])
    {
        var token = [self bearerTokenFor:authorization];

        if ([token length])
            [request setValue:@"Bearer " + token forHTTPHeaderField:@"Authorization"];
    }
    else if ([authorization kind] === @"Http")
    {
        var credential = [self basicCredentialFor:authorization];

        if (credential)
            OISSetBasic(request, credential);
    }
    else if ([authorization kind] === @"ApiKey")
    {
        var key = [self keyFor:authorization],
            name = [authorization keyName] || @"api_key";

        if (![key length])
            return;

        if ([authorization location] === @"QueryOption")
        {
            // The URL's query, taken apart and put together by hand:
            // Cappuccino has no CPURLComponents.
            var whole = [[request URL] absoluteString],
                hash = whole.indexOf(@"#"),
                fragment = hash === -1 ? @"" : whole.substring(hash),
                rest = hash === -1 ? whole : whole.substring(0, hash),
                mark = rest.indexOf(@"?"),
                items = mark === -1 || mark === rest.length - 1 ? [] : rest.substring(mark + 1).split(@"&");

            for (var i = 0; i < items.length; i++)
            {
                var equals = items[i].indexOf(@"="),
                    itemName = equals === -1 ? items[i] : items[i].substring(0, equals);

                try
                {
                    itemName = decodeURIComponent(itemName);
                }
                catch (malformed)
                {
                }

                if (itemName === name)
                    return;  // signed already
            }

            items.push(encodeURIComponent(name) + @"=" + encodeURIComponent(key));
            [request setURL:[CPURL URLWithString:(mark === -1 ? rest : rest.substring(0, mark)) + @"?" + items.join(@"&") + fragment]];
        }
        else if ([authorization location] === @"Cookie")
            [request setValue:name + @"=" + key forHTTPHeaderField:@"Cookie"];
        else
            [request setValue:key forHTTPHeaderField:name];
    }
}

// After a 401: asks the provider for a fresh token; YES if it gave one.
- (BOOL)refreshCredentials
{
    var authorization = [self authorization];

    if ([_accessToken length] || ![[self provider] respondsToSelector:@selector(accessTokenForAuthorization:refresh:)])
        return NO;

    if (authorization && ![authorization usesBearerToken])
        return NO;

    // refresh: a token it gave was refused; else asked for a first one.
    var gave = _providedToken != nil,
        fresh = [[self provider] accessTokenForAuthorization:authorization refresh:gave],
        changed = !![fresh length] && fresh !== _providedToken;

    _providedToken = fresh;

    return changed;
}

// What the service expects, for an error that says why it was refused.
- (CPString)expectedCredentials
{
    if (![_authorizations count])
        return nil;

    var ways = [];

    for (var i = 0; i < _authorizations.length; i++)
        ways.push([_authorizations[i] description]);

    return @"The service signs in by " + ways.join(@"; or ") + @": give the store credentials for one of them " +
           @"(an access token, a user and password, an API key), or a credential provider";
}

@end
