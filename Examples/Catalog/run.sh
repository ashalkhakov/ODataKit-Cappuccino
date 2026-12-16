#!/bin/sh
# Starts the service and the page, and says what to open:
#   ois-serve    ODataKit's server, the Catalog model over a store in memory
#                (empty at every start), on SERVICE_PORT
#   seed.js      a few categories and products, through the service
#   serve.js     the sample's files, and the service under /odata/, on PORT
# Ctrl-C stops both.
#   Examples/Catalog/run.sh
#   PORT=8660 SERVICE_PORT=8661 OIS_SERVE=/path/to/ois-serve Examples/Catalog/run.sh
# OIDC_ISSUER names an OpenID Connect issuer (oidc/README.md): the service
# then wants a token of it for everything but $metadata, and the page signs
# in there first.
#   OIDC_ISSUER=http://192.168.1.50:8080/realms/odata Examples/Catalog/run.sh
here=$(cd "$(dirname "$0")" && pwd)
port=${PORT:-8660}
service_port=${SERVICE_PORT:-8661}
ois_serve=${OIS_SERVE:-$here/../../../ODataKit/Server/build/ois-serve}

[ -x "$ois_serve" ] || { echo "no ois-serve at $ois_serve: build ODataKit's Server, or name one with OIS_SERVE" >&2; exit 1; }
[ -d "$here/Frameworks/ODataKit" ] || "$here/setup.sh" || exit 1

service=
page=
stop()
{
    [ -n "$page" ] && kill "$page" 2>/dev/null
    [ -n "$service" ] && kill "$service" 2>/dev/null
    exit "${1:-0}"
}
trap 'stop 0' INT TERM

set --
[ -n "$OIDC_ISSUER" ] && set -- -JWTIssuer "$OIDC_ISSUER" -JWTAudience odata -AllowAnonymousMetadata YES

# The links the service writes go through the page's server: -ServiceRoot.
"$ois_serve" -Model "$here/Resources/Catalog.momd" -StoreType InMemory -Port "$service_port" \
    -ServiceRoot "http://127.0.0.1:$port/odata/" "$@" &
service=$!

tries=0
until node -e "fetch('http://127.0.0.1:$service_port/health').then(r => process.exit(r.ok ? 0 : 1), () => process.exit(1))" 2>/dev/null; do
    tries=$((tries + 1))
    if [ $tries -gt 50 ] || ! kill -0 "$service" 2>/dev/null; then
        echo "ois-serve did not start on port $service_port" >&2
        stop 1
    fi
    sleep 0.2
done

node "$here/seed.js" "http://127.0.0.1:$service_port/odata/" || stop 1

node "$here/serve.js" "$port" "http://127.0.0.1:$service_port" &
page=$!

echo "Open http://127.0.0.1:$port/  (Ctrl-C stops the service and the page)"
wait "$page"
stop $?
