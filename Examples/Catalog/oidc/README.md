# Signing in to the Catalog

The Catalog signs in when its service asks for it in `$metadata`
(`ODataSignIn`). To see it, run Keycloak with this folder's realm, and the
Catalog with `OIDC_ISSUER`.

```sh
docker run -d --name odatakit-keycloak -p 8080:8080 \
    -e KC_BOOTSTRAP_ADMIN_USERNAME=admin -e KC_BOOTSTRAP_ADMIN_PASSWORD=admin \
    -e KC_HOSTNAME=http://<host>:8080 \
    -v "$PWD/Examples/Catalog/oidc:/opt/keycloak/data/import:ro" \
    quay.io/keycloak/keycloak:26.0 start-dev --import-realm

OIDC_ISSUER=http://<host>:8080/realms/odata Examples/Catalog/run.sh
```

and open <http://127.0.0.1:8660/>. `<host>` is the name the browser and
the service both reach Keycloak by (`127.0.0.1` when it runs beside them);
the tokens' issuer is that address, and the service checks it.

`odata-realm.json` is the realm `odata`:

- `catalog`: the page's client. Public, the standard flow with PKCE
  (S256), `http://127.0.0.1:8660/*` its redirect URIs and
  `http://127.0.0.1:8660` its web origin (the page asks the token
  endpoint itself). Its access tokens name `odata` in their audience,
  which the service asks for (`-JWTAudience odata`).
- `catalog-seed`: `seed.js`'s, which signs in with a password (direct
  access grants), as the user `alice`.
- the user `alice`, password `alice`.
- access tokens that last two minutes, so the page's refresh is seen.
- plain HTTP from anywhere (`sslRequired: none`): for trying it out only.
