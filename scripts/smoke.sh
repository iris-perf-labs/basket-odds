#!/bin/sh
# Smoke test: run it after "docker compose up -d". It says OK, or which check failed.
# Reads the passwords from .env when there is one, else the public demo password.
# Writes nothing: the write checks are all refusals.
#   sh scripts/smoke.sh            (uses WEB_PORT from .env, default 52773)
cd "$(dirname "$0")/.." || exit 1
if [ -f .env ]; then set -a; . ./.env; set +a; fi
BO_DEMO_PASSWORD=${BO_DEMO_PASSWORD:-holiday-demo}
BASE="http://localhost:${WEB_PORT:-52773}/api/basketodds/v1"
FAILS=0

check() { # name, expected http code, curl arguments...
    name=$1; want=$2; shift 2
    got=$(curl -s -o /tmp/smoke.out -w '%{http_code}' -m 60 "$@")
    if [ "$got" = "$want" ]; then
        echo "ok    $name ($got)"
    else
        echo "FAIL  $name: expected $want, got $got $(head -c 160 /tmp/smoke.out)"
        FAILS=$((FAILS + 1))
    fi
}

echo "Basket Odds smoke test against $BASE"
i=0
until curl -s -m 10 -u "viewer:$BO_DEMO_PASSWORD" "$BASE/status" | grep -q '"ready":true'; do
    code=$(curl -s -o /dev/null -w '%{http_code}' -m 10 -u "viewer:$BO_DEMO_PASSWORD" "$BASE/status")
    [ "$code" = 401 ] && { echo "FAIL  the demo password (.env, or holiday-demo without one) is not the one the image was built with: run docker compose build again"; exit 1; }
    i=$((i + 1))
    [ $i -gt 30 ] && { echo "FAIL  not ready after 5 minutes: $(curl -s -m 10 -u "viewer:$BO_DEMO_PASSWORD" "$BASE/status")"; exit 1; }
    echo "      waiting for the app to be ready..."; sleep 10
done

V="viewer:$BO_DEMO_PASSWORD"
J="Content-Type: application/json"
check "status, ready"                 200 -u "$V" "$BASE/status"
for route in "shelf" "buy?item=PART008" "backtest" "health" "actions" "orders" \
             "lots/next?item=PART008" "goal?product=PROD001&baskets=100&by=2026-12-18" \
             "promise?customer=CUST001&product=PROD001&baskets=10&by=2026-12-18" "buy/preview?item=PART008&supplier=SUP-0001&units=500" "stock" "stock?item=PART008" "me" "explain" "explain?field=basketsOnTime"; do
    check "read $route" 200 -u "$V" "$BASE/$route"
done
check "no password is refused"        401 "$BASE/status"
check "wrong password is refused"     401 -u "viewer:wrong-password" "$BASE/status"
check "default SYS password is gone"  401 -u "SuperUser:SYS" "$BASE/status"
check "sign-in page reads demo.json"  200 "http://localhost:${WEB_PORT:-52773}/basketodds/app/demo.json"
check "viewer cannot log a call"     403 -u "$V" -H "$J" -d '{"kind":"chase","ref":"x","decision":"approve","note":"x"}' "$BASE/actions"
check "viewer cannot tick off a task"  403 -u "$V" -H "$J" -d '{"kind":"task","ref":"x","decision":"approve"}' "$BASE/actions"
check "viewer cannot approve"         403 -u "$V" -H "$J" -d '{"kind":"discard","ref":"x","decision":"approve"}' "$BASE/actions"
check "viewer cannot promise"         403 -u "$V" -H "$J" -d '{"customer":"CUST001","product":"PROD001","baskets":5,"by":"2026-12-18"}' "$BASE/orders"
check "promise to no store is a 404"  404 -u "$V" "$BASE/promise?customer=NOBODY&product=PROD001&baskets=5&by=2026-12-18"
check "unknown order is a 404"        404 -u "$V" "$BASE/orders/BO-ORDER-00000"
check "viewer cannot cancel an order" 403 -u "$V" -H "$J" -d '{"note":"x"}' "$BASE/orders/BO-ORDER-00000/cancel"
check "form posts are refused"        415 -u "sam:$BO_DEMO_PASSWORD" -d 'kind=discard' "$BASE/actions"
check "other origins are refused"     403 -u "sam:$BO_DEMO_PASSWORD" -H "$J" -H "Origin: https://elsewhere.example" -d '{}' "$BASE/actions"
check "bad input gets a reason"       400 -u "sam:$BO_DEMO_PASSWORD" -H "$J" -d '{"kind":"nothing"}' "$BASE/actions"
check "unknown action is a 404"       404 -u "$V" "$BASE/actions/BO-NONE-00000"
check "viewer cannot plan a purchase" 403 -u "$V" -H "$J" -d '{"kind":"buy","ref":"new","decision":"approve","item":"PART008","supplier":"SUP-0001","units":5}' "$BASE/actions"
check "preview needs whole units"     400 -u "$V" "$BASE/buy/preview?item=PART008&supplier=SUP-0001&units=0"
check "preview of a non-part is 404"  404 -u "$V" "$BASE/buy/preview?item=PROD001&supplier=SUP-0001&units=5"
check "stock of a non-part is 404"    404 -u "$V" "$BASE/stock?item=PROD001"
check "unknown field has no ? text"   404 -u "$V" "$BASE/explain?field=noSuchField"
check "viewer cannot undo"            403 -u "$V" -H "$J" -d '{"note":"x"}' "$BASE/actions/BO-NONE-00000/undo"
check "unknown issue is a 404"         404 -u "$V" "$BASE/issues/BO-NONE-00000"
check "viewer cannot choose for SCO"   403 -u "$V" -H "$J" -d '{"option":1}' "$BASE/issues/BO-NONE-00000/choose"
check "choice on no issue is a 404"    404 -u "sam:$BO_DEMO_PASSWORD" -H "$J" -d '{"option":1}' "$BASE/issues/BO-NONE-00000/choose"
check "undo of no action is a 404"    404 -u "sam:$BO_DEMO_PASSWORD" -H "$J" -d '{"note":"x"}' "$BASE/actions/BO-NONE-00000/undo"

# Roles: the screen hides the approve buttons from what /me says.
for pair in "viewer:false" "sam:true"; do
    user=${pair%%:*}; want=${pair#*:}
    if curl -s -m 30 -u "$user:$BO_DEMO_PASSWORD" "$BASE/me" | grep -q "\"canApprove\":$want"; then
        echo "ok    $user canApprove is $want"
    else
        echo "FAIL  $user canApprove is not $want"; FAILS=$((FAILS + 1))
    fi
done

# API documentation: the page needs no password (it holds no data), the description does,
# and every GET example in it answers 200.
PAGES="http://localhost:${WEB_PORT:-52773}/basketodds/api-docs"
check "docs page without password"    200 "$PAGES/index.html"
check "docs script without password"  200 "$PAGES/app.js"
check "description needs a password"  401 "$BASE/openapi.json"
for example in $(curl -s -m 30 -u "$V" "$BASE/openapi.json" | grep -o '"x-example-get":"[^"]*"' | cut -d'"' -f4); do
    check "example GET $example" 200 -u "$V" "$BASE$example"
done

# The app: plain files without a password; what it reads needs one.
APPURL="http://localhost:${WEB_PORT:-52773}/basketodds/app"
check "app page without password"     200 "$APPURL/index.html"
check "app script without password"   200 "$APPURL/app.js"
check "board needs a password"        401 "$BASE/board"
check "board for the app"             200 -u "$V" "$BASE/board"
check "simulator table for the app"   200 -u "$V" "$BASE/reach"
check "what-if with a purchase"      200 -u "$V" "$BASE/goal?product=PROD003&baskets=1500&by=2026-12-23&quick=1"
check "pick list for a quantity"      200 -u "$V" "$BASE/lots/next?item=PART004&qty=500"
check "pick quantity must be whole"   400 -u "$V" "$BASE/lots/next?item=PART004&qty=0"

# What Sam needs to act: deliveries with the committed day, lots with their zone, the
# next lot with where it sits, and a rush with the day it was planned.
has() { # name, route, pattern
    if curl -s -m 60 -u "$V" "$BASE/$2" | grep -q "$3"; then echo "ok    $1"; else echo "FAIL  $1"; FAILS=$((FAILS + 1)); fi
}
has "board lists late deliveries"     "board" '"inbound":\[{"shipment":"[^"]*","supplier":"[^"]*","status":"[^"]*","eta":[^,]*,"committed":"[0-9-]*","requested":[^,]*,"daysLate":[1-9]'
has "board lots carry their zone"     "board" '"zone":"\(DOCK\|PERIM\|CORE\)","slot":"'
has "next lot says where it sits"     "lots/next?item=PART004&qty=500" '"zoneName":"[A-Z][a-z]'
has "pick list covers the quantity"   "lots/next?item=PART004&qty=500" '"take":[0-9]'
has "rush says its planned day"       "actions" '"plannedDay":"20[0-9-]*"'
has "board has the shipping pick list" "board" '"wave":{"shipDay":"20[0-9-]*","minDays":21,"orders":\[{'
has "board has SCO's waiting options"  "board" '"offers":{"[^"]*":{'
has "arrivals carry their chance"      "board" '"enough":\[{"item":"PART[0-9]*","units":[1-9][0-9]*,"chance":[01]'
has "pick list names lot and take"     "board" '"lots":\[{"lot":"[^"]*","zone":"[A-Z]*","expires":"[0-9-]*","take":[1-9]'
has "orders say what they ship"        "board" '"lines":\[{"product":"PROD[0-9]*","baskets":[1-9]'
check "a call needs what they said"   400 -u "sam:$BO_DEMO_PASSWORD" -H "$J" -d '{"kind":"chase","ref":"x","decision":"approve","note":""}' "$BASE/actions"
check "a task line must exist"       404 -u "sam:$BO_DEMO_PASSWORD" -H "$J" -d '{"kind":"task","ref":"2026-12-14|dance","decision":"approve"}' "$BASE/actions"

# Field-level audit: an action's detail lists every field change, when there is one.
uid=$(curl -s -m 30 -u "$V" "$BASE/actions" | grep -o '"uid":"BO-[A-Z]*-[0-9]*"' | head -1 | cut -d'"' -f4)
if [ -z "$uid" ]; then
    echo "ok    no action yet, field history not checked"
elif curl -s -m 30 -u "$V" "$BASE/actions/$uid" | grep -q '"fieldHistory":\[{'; then
    echo "ok    action $uid has a field history"
else
    echo "FAIL  action $uid has no field history"; FAILS=$((FAILS + 1))
fi

headers=$(curl -s -D - -o /dev/null -u "$V" "$BASE/status" | tr 'A-Z' 'a-z')
for h in "x-content-type-options: nosniff" "frame-ancestors 'none'" "referrer-policy: no-referrer"; do
    case "$headers" in
        *"$h"*) echo "ok    header $h" ;;
        *) echo "FAIL  header $h missing"; FAILS=$((FAILS + 1)) ;;
    esac
done

if [ $FAILS -eq 0 ]; then echo "SMOKE: OK"; else echo "SMOKE: $FAILS FAILED"; exit 1; fi
