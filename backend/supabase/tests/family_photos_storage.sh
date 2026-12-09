#!/usr/bin/env bash
# ============================================================================
# Family photos: Storage and REST smoke test for 011 (local stack only)
#
#   SUPABASE_URL=http://127.0.0.1:55321 SUPABASE_ANON_KEY=... \
#   [SUPABASE_PUBLISHABLE_KEY=sb_publishable_...] \
#   DB_URL=postgres://postgres:postgres@127.0.0.1:55322/postgres \
#   bash backend/supabase/tests/family_photos_storage.sh
#
# Runs the HTTP calls the apps make (upload, download, delete, list, link a face,
# add and remove an album row) and checks every answer against the categories the
# apps code against. With SUPABASE_PUBLISHABLE_KEY it runs the same matrix again
# with that key, sent only as the apikey header.
#
# It creates its own elders (fotos_smoke in the family of 002, fotos_smoke_otra in
# a family of its own), removes their files through the Storage API and then the
# elders. Keys are read from the environment and never printed.
# Ends with PHOTO SMOKE OK.
# ============================================================================
set -euo pipefail

FAMILY_OWN='00000000-0000-0000-0000-000000000001'
FAMILY_OTHER='00000000-0000-0000-0000-0000000000f5'
ELDER='fotos_smoke'
ELDER_OTHER='fotos_smoke_otra'
BUCKET='family-photos'
BOX_CAP=40
PARALLEL=40

die() { echo "FAIL: $*" >&2; exit 1; }

: "${SUPABASE_URL:?set SUPABASE_URL}"
: "${SUPABASE_ANON_KEY:?set SUPABASE_ANON_KEY}"
: "${DB_URL:?set DB_URL}"
case "$SUPABASE_URL" in
    http://127.0.0.1:*|http://localhost:*) ;;
    *) die "SUPABASE_URL must be the local stack (http://127.0.0.1:<port> or http://localhost:<port>)" ;;
esac
case "$DB_URL" in
    postgres://*@127.0.0.1:*|postgres://*@localhost:*|postgresql://*@127.0.0.1:*|postgresql://*@localhost:*) ;;
    *) die "DB_URL must be the local database" ;;
esac
PSQL="${PSQL:-$(command -v psql || echo /opt/homebrew/bin/psql)}"
[ -x "$PSQL" ] || die "psql not found (set PSQL)"
command -v curl >/dev/null || die "curl not found"

BASE="${SUPABASE_URL%/}"
ST="$BASE/storage/v1"
RS="$BASE/rest/v1"
WORK="$(mktemp -d)"
CHECKS=0

sql() { "$PSQL" "$DB_URL" -qAt -v ON_ERROR_STOP=1 -c "$1"; }
new_uuid() { python3 -I -c 'import uuid; print(uuid.uuid4())'; }

# --- Keys: apikey always, Bearer only for JWT keys ---------------------------
KEY=''
auth_args() {
    AUTH=(-H "apikey: $KEY")
    case "$KEY" in eyJ*) AUTH+=(-H "Authorization: Bearer $KEY") ;; esac
}

# --- One HTTP call: sets CODE, BODY (file) and HDRS (file) -------------------
# Never -v/--trace (they would print the key) and never -L (no redirects).
http() {
    CODE=$(curl -sS --max-time 30 -o "$WORK/body" -D "$WORK/hdrs" -w '%{http_code}' "$@") || CODE=000
    BODY="$WORK/body"; HDRS="$WORK/hdrs"
}
body_line() { head -c 220 "$BODY" | tr -d '\n'; }

# Storage answer → client category (the mapping the apps code against, spec §2.5).
# Classified by `code` only, never by statusCode: many other codes also use 409.
# AccessDenied is REFUSED only with the row-level security message (uploads) or
# "Access denied" (deletes); every other AccessDenied, and any HTTP 401, is a key
# problem. Anything else (another code, a body that is not JSON, HTTP 5xx) is OFFLINE:
# back off and retry.
category() {
    local b; b="$(head -c 2000 "$BODY")"
    case "$CODE" in 200|201|204) echo OK; return ;; 000|5??) echo OFFLINE; return ;; esac
    case "$b" in
        '{'*) ;;
        *) [ "$CODE" = 401 ] && echo BAD_KEY || echo OFFLINE; return ;;
    esac
    case "$b" in
        *'"code":"KeyAlreadyExists"'*) echo ALREADY_THERE ;;
        *'"code":"NoSuchBucket"'*) echo NOT_READY ;;
        *'"code":"NoSuchKey"'*) echo NOT_FOUND ;;
        *'"code":"EntityTooLarge"'*) echo TOO_BIG ;;
        *'"code":"InvalidMimeType"'*) echo BAD_TYPE ;;
        *'"code":"AccessDenied"'*)
            case "$b" in
                *'"message":"new row violates row-level security'*|*'"message":"Access denied"'*) echo REFUSED ;;
                *) echo BAD_KEY ;;
            esac ;;
        *) [ "$CODE" = 401 ] && echo BAD_KEY || echo OFFLINE ;;
    esac
}
REFUSED_BODY='{"statusCode":"403","error":"Unauthorized","message":"new row violates row-level security policy","code":"AccessDenied"}'

# A well-formed JWT signed with a random secret (another project, or a rotated key).
foreign_jwt() {
    python3 -I -c '
import base64, hashlib, hmac, json, os, time
b = lambda d: base64.urlsafe_b64encode(d).rstrip(b"=").decode()
h = b(json.dumps({"alg": "HS256", "typ": "JWT"}).encode())
p = b(json.dumps({"role": "anon", "iss": "supabase", "exp": int(time.time()) + 3600}).encode())
print(h + "." + p + "." + b(hmac.new(os.urandom(32), (h + "." + p).encode(), hashlib.sha256).digest()))'
}

# expect <label> <category>: checks the last storage call.
expect() {
    local got; got="$(category)"
    CHECKS=$((CHECKS + 1))
    if [ "$got" != "$2" ]; then
        die "$1: expected $2, got $got (HTTP $CODE) $(body_line)"
    fi
    if [ "$got" = OK ] && [ "$(head -c 1 "$BODY")" != '{' ] && [ "$(head -c 1 "$BODY")" != '[' ]; then
        printf '  ok  %-44s HTTP %s %-13s (%s bytes)\n' "$1" "$CODE" "$got" "$(wc -c < "$BODY" | tr -d ' ')"
    else
        printf '  ok  %-44s HTTP %s %-13s %s\n' "$1" "$CODE" "$got" "$(body_line)"
    fi
}

# expect_rest <label> <http codes|...> [<body fragment>]: checks the last REST call.
expect_rest() {
    CHECKS=$((CHECKS + 1))
    case "|$2|" in *"|$CODE|"*) ;; *) die "$1: expected HTTP $2, got $CODE $(body_line)" ;; esac
    if [ -n "${3:-}" ] && ! grep -qF -- "$3" "$BODY"; then
        die "$1: body lacks $3: $(body_line)"
    fi
    printf '  ok  %-44s HTTP %s %s\n' "$1" "$CODE" "$(body_line)"
}

# --- Storage calls -----------------------------------------------------------
s1() { # s1 <path> <file> [content-type] [x-upsert]
    http -X POST "$ST/object/$BUCKET/$1" "${AUTH[@]}" -H "Content-Type: ${3:-image/jpeg}" \
        -H "x-upsert: ${4:-false}" --data-binary "@$2"
}
s2() { http "$ST/object/authenticated/${2:-$BUCKET}/$1" "${AUTH[@]}"; }
s3() { http -X DELETE "$ST/object/${2:-$BUCKET}/$1" "${AUTH[@]}"; }
s4() { # s4 <prefix> [bucket]
    http -X POST "$ST/object/list/${2:-$BUCKET}" "${AUTH[@]}" -H 'Content-Type: application/json' \
        -d "{\"prefix\":\"$1\",\"limit\":1000,\"offset\":0,\"sortBy\":{\"column\":\"name\",\"order\":\"asc\"}}"
}
# Signed upload URL: sign_up <path> [x-upsert] sets SIGNED to the URL path (never printed).
sign_up() {
    http -X POST "$ST/object/upload/sign/$BUCKET/$1" "${AUTH[@]}" -H "x-upsert: ${2:-false}"
    SIGNED=''
    if [ "$CODE" = 200 ]; then
        SIGNED="$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["url"])' "$BODY")"
    fi
}
# Redeem a signed upload URL with no key at all, as anyone holding the URL can.
redeem() { # redeem <file>
    http -X PUT "$ST$SIGNED" -H 'Content-Type: image/jpeg' --data-binary "@$1"
}
# Classify the last call without printing its body (signed URLs carry a token).
expect_quiet() {
    local got; got="$(category)"
    CHECKS=$((CHECKS + 1))
    [ "$got" = "$2" ] || die "$1: expected $2, got $got (HTTP $CODE)"
    printf '  ok  %-44s HTTP %s %s\n' "$1" "$CODE" "$got"
}
count_files() { # count_files <elder>/<kind>/
    sql "select count(*) from storage.objects where bucket_id = '$BUCKET' and left(name, length('$1')) = '$1'"
}
rest() { # rest <method> <path+query> [json body] [extra header]...
    local m="$1" p="$2" d="${3:-}"; shift 3 || shift $#
    if [ -n "$d" ]; then
        http -X "$m" "$RS/$p" "${AUTH[@]}" -H 'Content-Type: application/json' "$@" -d "$d"
    else
        http -X "$m" "$RS/$p" "${AUTH[@]}" "$@"
    fi
}

# --- Setup and cleanup -------------------------------------------------------
cleanup_files() {
    # Files can only be removed through the Storage API, and only while the elder is
    # in the family of 002, so put it back first.
    sql "update public.elders set family_id = '$FAMILY_OWN' where id = '$ELDER'" || true
    KEY="$SUPABASE_ANON_KEY"; auth_args
    local n
    for n in $(sql "select name from storage.objects where bucket_id = '$BUCKET' and (left(name, length('$ELDER/')) = '$ELDER/' or left(name, length('$ELDER_OTHER/')) = '$ELDER_OTHER/')" || true); do
        s3 "$n"
        [ "$CODE" = 200 ] || echo "  warn: could not delete a leftover test file (HTTP $CODE)" >&2
    done
}
cleanup() {
    local rc=$?
    set +e
    cleanup_files
    sql "delete from public.elders where id in ('$ELDER', '$ELDER_OTHER'); delete from public.families where id = '$FAMILY_OTHER'"
    rm -rf "$WORK"
    local left; left=$(sql "select count(*) from storage.objects where bucket_id = '$BUCKET' and (left(name, length('$ELDER/')) = '$ELDER/' or left(name, length('$ELDER_OTHER/')) = '$ELDER_OTHER/')")
    [ "${left:-1}" = 0 ] || echo "  warn: $left test file(s) left in the bucket" >&2
    exit $rc
}
trap cleanup EXIT

[ "$(sql "select count(*) from storage.buckets where id = '$BUCKET'")" = 1 ] || die "bucket $BUCKET missing: apply 011 first"
sql "insert into public.elders (id, family_id, name) values ('$ELDER', '$FAMILY_OWN', 'Smoke') on conflict (id) do nothing" >/dev/null
cleanup_files
sql "delete from public.elder_photos where elder_id = '$ELDER'"
sql "delete from public.elder_contacts where elder_id = '$ELDER'"
sql "insert into public.families (id, name) values ('$FAMILY_OTHER', 'Fotos smoke otra') on conflict (id) do nothing"
sql "insert into public.elders (id, family_id, name) values ('$ELDER_OTHER', '$FAMILY_OTHER', 'Smoke otra') on conflict (id) do nothing"
CONTACT_ID=$(sql "insert into public.elder_contacts (elder_id, name, phone) values ('$ELDER', 'Smoke', '600000000') returning id" | head -n 1)

# --- Fixtures (generated, never committed) ------------------------------------
fixtures_py='
import os, sys
from PIL import Image
d = sys.argv[1]
Image.new("RGB", (64, 64), (200, 120, 40)).save(os.path.join(d, "small.jpg"), "JPEG", quality=85)
Image.new("RGB", (64, 64), (40, 120, 200)).save(os.path.join(d, "other.jpg"), "JPEG", quality=85)
Image.frombytes("RGB", (1200, 1200), os.urandom(1200 * 1200 * 3)).save(os.path.join(d, "big.jpg"), "JPEG", quality=95)
Image.new("RGB", (64, 64), (10, 200, 40)).save(os.path.join(d, "pic.png"), "PNG")
open(os.path.join(d, "random.bin"), "wb").write(os.urandom(4096))
small = open(os.path.join(d, "small.jpg"), "rb").read()
open(os.path.join(d, "exact.jpg"), "wb").write(small + b"\0" * (1048576 - len(small)))
open(os.path.join(d, "over.jpg"), "wb").write(small + b"\0" * (1048577 - len(small)))
import gzip, json
open(os.path.join(d, "small.jpg.gz"), "wb").write(gzip.compress(small))
open(os.path.join(d, "md.json"), "w").write(json.dumps({"x": "a" * 300}))
size = os.path.getsize(os.path.join(d, "big.jpg"))
assert 1.4 * 1048576 < size, size
'
if python3 -I -c 'import PIL' 2>/dev/null; then
    python3 -I -c "$fixtures_py" "$WORK"
elif command -v uv >/dev/null; then
    uv run --quiet --no-project --with pillow python -I -c "$fixtures_py" "$WORK"
else
    die "needs Pillow (python3 -m pip install pillow, or uv)"
fi

# --- The matrix ---------------------------------------------------------------
matrix() {
    local tag="$1"
    auth_args
    echo "== $tag"
    local u1 u2 ux p1 pc fk
    u1=$(new_uuid); u2=$(new_uuid); ux=$(new_uuid)
    p1="$ELDER/album/$u1.jpg"

    # S1 upload and its refusals
    s1 "$p1" "$WORK/small.jpg";                               expect "S1 upload" OK
    grep -qi '^date: ' "$HDRS" || die "S1 has no Date header"
    echo "      Date header present (server time for uploadedAt)"
    s1 "$p1" "$WORK/small.jpg";                               expect "S1 same path again" ALREADY_THERE
    s1 "$ELDER_OTHER/album/$u2.jpg" "$WORK/small.jpg";        expect "S1 another family's folder" REFUSED
    s1 "$ELDER/other/$u2.jpg" "$WORK/small.jpg";              expect "S1 kind other" REFUSED
    s1 "$ELDER/album/$u2.png" "$WORK/small.jpg";              expect "S1 .png name" REFUSED
    s1 "$ELDER/album/foto-1.jpg" "$WORK/small.jpg";           expect "S1 non-uuid name" REFUSED
    s1 "$ELDER/album/$u2.jpg" "$WORK/pic.png" image/png;      expect "S1 Content-Type image/png" BAD_TYPE
    s1 "$ELDER/album/$u2.jpg" "$WORK/big.jpg";                expect "S1 1.5 MiB body" TOO_BIG
    s1 "$ELDER/album/$u2.jpg" "$WORK/over.jpg";               expect "S1 1048577 bytes" TOO_BIG
    s1 "$ELDER/album/$u2.jpg" "$WORK/exact.jpg";              expect "S1 exactly 1048576 bytes" OK
    s3 "$ELDER/album/$u2.jpg";                                expect "S3 that file" OK
    s1 "$ELDER/album/$u2.jpg" "$WORK/pic.png";                expect "S1 PNG bytes sent as image/jpeg (no sniffing)" OK
    s3 "$ELDER/album/$u2.jpg";                                expect "S3 that file" OK
    s1 "$ELDER/album/$u2.jpg" "$WORK/random.bin";             expect "S1 random bytes sent as image/jpeg" OK
    s3 "$ELDER/album/$u2.jpg";                                expect "S3 that file" OK
    s1 "$ELDER/album/$u2.jpg" "$WORK/small.jpg" image/jpeg true; expect "S1 x-upsert true on a new path" OK
    s3 "$ELDER/album/$u2.jpg";                                expect "S3 that file" OK
    s1 "$p1" "$WORK/other.jpg" image/jpeg true;               expect "S1 x-upsert true over existing" REFUSED
    s2 "$p1";                                                 expect "S2 after the upsert attempt" OK
    cmp -s "$BODY" "$WORK/small.jpg" || die "x-upsert changed the stored bytes"
    echo "      stored bytes unchanged"
    http -X POST "$ST/object/$BUCKET/$ELDER/album/$u2.jpg" -H 'Content-Type: image/jpeg' --data-binary "@$WORK/small.jpg"
    expect "S1 no apikey" BAD_KEY
    http -X POST "$ST/object/$BUCKET/$ELDER/album/$u2.jpg" -H 'apikey: not-a-key' -H 'Authorization: Bearer not-a-key' \
        -H 'Content-Type: image/jpeg' --data-binary "@$WORK/small.jpg"
    expect "S1 wrong key" BAD_KEY
    fk="$(foreign_jwt)"
    http -X POST "$ST/object/$BUCKET/$ELDER/album/$u2.jpg" -H "apikey: $fk" -H "Authorization: Bearer $fk" \
        -H 'Content-Type: image/jpeg' --data-binary "@$WORK/small.jpg"
    expect "S1 JWT signed by another project" BAD_KEY
    http "$ST/object/authenticated/$BUCKET/$p1" -H "apikey: $fk" -H "Authorization: Bearer $fk"
    expect "S2 JWT signed by another project" BAD_KEY
    http "$RS/elder_photos?select=id&limit=1" -H "apikey: $fk" -H "Authorization: Bearer $fk"
    expect_rest "R4 JWT signed by another project" 401 '"code":"PGRST301"'
    http -X POST "$ST/object/no-such-bucket/$p1" "${AUTH[@]}" -H 'Content-Type: image/jpeg' --data-binary "@$WORK/small.jpg"
    expect "S1 missing bucket" NOT_READY

    # S2 download
    s2 "$p1";                                                 expect "S2 download" OK
    cmp -s "$BODY" "$WORK/small.jpg" || die "S2 bytes differ from the upload"
    echo "      cmp equal"
    s2 "$ELDER/album/$ux.jpg";                                expect "S2 never uploaded" NOT_FOUND
    s2 "$p1" no-such-bucket;                                  expect "S2 missing bucket" NOT_READY
    http "$ST/object/public/$BUCKET/$p1";                     expect "GET /object/public (no key)" NOT_READY
    http "$ST/object/public/$BUCKET/$p1" "${AUTH[@]}";        expect "GET /object/public (key)" NOT_READY
    http "$ST/object/authenticated/$BUCKET/$p1";              expect "S2 no apikey" BAD_KEY

    # S4 list
    s4 "$ELDER/album"
    expect "S4 list, prefix without slash" OK
    grep -qF "\"name\":\"$u1.jpg\"" "$BODY" || die "S4 does not list the file by its relative name"
    grep -qi '^date: ' "$HDRS" || die "S4 has no Date header"
    grep -qF '"created_at":"' "$BODY" || die "S4 has no created_at"
    echo "      names are relative (\"$u1.jpg\"), created_at present, Date header present"
    s4 "$ELDER/album/";                                       expect "S4 list, prefix with slash" OK
    grep -qF "\"name\":\"$u1.jpg\"" "$BODY" || die "S4 with a trailing slash does not list the file"
    s4 "$ELDER";                                              expect "S4 list of the elder folder" OK
    grep -qF '"name":"album","version":null,"id":null' "$BODY" || die "S4 folder entry shape changed"
    echo "      folder entries come back with id null"
    s4 "$ELDER_OTHER/album";                                  expect "S4 another family's folder" OK
    [ "$(cat "$BODY")" = '[]' ] || die "S4 showed another family's folder"
    s4 "$ELDER/album" no-such-bucket;                         expect "S4 missing bucket (200, empty)" OK
    [ "$(cat "$BODY")" = '[]' ] || die "S4 on a missing bucket is not []"

    # Routes the apps never use still obey the rules (guard trigger on storage.objects)
    http -X POST "$ST/object/$BUCKET/$ELDER/album/$u2.jpg" "${AUTH[@]}" -H 'Content-Type: image/jpeg' \
        -H 'Content-Encoding: gzip' --data-binary "@$WORK/small.jpg.gz"
    expect "S1 with Content-Encoding: gzip" REFUSED
    http -X POST "$ST/object/$BUCKET/$ELDER/album/$u2.jpg" "${AUTH[@]}" \
        -F "metadata=<$WORK/md.json" -F "file=@$WORK/small.jpg;type=image/jpeg"
    expect "S1 with 300 bytes of user metadata" REFUSED
    http -X POST "$ST/object/copy" "${AUTH[@]}" -H 'Content-Type: application/json' \
        -d "{\"bucketId\":\"$BUCKET\",\"sourceKey\":\"$p1\",\"destinationKey\":\"$ELDER/album/$u2.jpg\",\"copyMetadata\":false,\"metadata\":{\"mimetype\":\"text/html\",\"cacheControl\":\"max-age=31536000\"}}"
    expect "copy that sets text/html" REFUSED
    http -X POST "$ST/object/move" "${AUTH[@]}" -H 'Content-Type: application/json' \
        -d "{\"bucketId\":\"$BUCKET\",\"sourceKey\":\"$p1\",\"destinationKey\":\"$ELDER/album/$u2.jpg\"}"
    case "$(category)" in REFUSED|NOT_FOUND) ;; *) die "move: expected REFUSED or NOT_FOUND, got $(category) (HTTP $CODE)" ;; esac
    CHECKS=$((CHECKS + 1)); printf '  ok  %-44s HTTP %s %s\n' "move refused" "$CODE" "$(category)"
    s2 "$ELDER/album/$u2.jpg";                                expect "S2 nothing landed at the target" NOT_FOUND
    # Signed upload URL with x-upsert: the second upload must not replace the bytes.
    sign_up "$ELDER/album/$u2.jpg" true;                      expect_quiet "sign an upsert upload URL (new path)" OK
    redeem "$WORK/small.jpg";                                 expect_quiet "redeem it with no key" OK
    redeem "$WORK/other.jpg";                                 expect_quiet "redeem it again (overwrite)" REFUSED
    s2 "$ELDER/album/$u2.jpg";                                expect "S2 after the overwrite attempt" OK
    cmp -s "$BODY" "$WORK/small.jpg" || die "a signed upsert URL replaced the stored bytes"
    echo "      stored bytes unchanged"
    s3 "$ELDER/album/$u2.jpg";                                expect "S3 that file" OK
    # Signed download URL: any key holder can mint one; it works with no key, so the
    # docs say so. Deleting the file ends it.
    http -X POST "$ST/object/sign/$BUCKET/$p1" "${AUTH[@]}" -H 'Content-Type: application/json' -d '{"expiresIn":60}'
    expect_quiet "sign a download URL (60 s)" OK
    SIGNED_GET="$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["signedURL"])' "$BODY")"
    http "$ST$SIGNED_GET";                                    expect_quiet "signed download with no key" OK
    cmp -s "$BODY" "$WORK/small.jpg" || die "signed download bytes differ"
    echo "      a key holder can hand out a keyless link (documented in §2.12)"

    # R2 album row
    rest POST "elder_photos?on_conflict=id" "{\"id\":\"$ux\",\"elder_id\":\"$ELDER\",\"sender_name\":\"Pilar\"}" \
        -H 'Prefer: resolution=ignore-duplicates,return=minimal'
    expect_rest "R2 before its file (42501)" '401|403' '"code":"42501"'
    rest POST "elder_photos?on_conflict=id" "{\"id\":\"$u1\",\"elder_id\":\"$ELDER\",\"sender_name\":\"Pilar\"}" \
        -H 'Prefer: resolution=ignore-duplicates,return=minimal'
    expect_rest "R2 add row" 201
    rest POST "elder_photos?on_conflict=id" "{\"id\":\"$u1\",\"elder_id\":\"$ELDER\",\"sender_name\":\"Pilar\"}" \
        -H 'Prefer: resolution=ignore-duplicates,return=minimal'
    expect_rest "R2 same row again" 201
    rest POST "elder_photos?on_conflict=id" "{\"id\":\"$u1\",\"elder_id\":\"$ELDER\",\"sender_name\":\"Pilar\",\"created_at\":\"2020-01-01T00:00:00Z\"}" \
        -H 'Prefer: resolution=ignore-duplicates,return=minimal'
    expect_rest "R2 with created_at (42501)" '401|403' '"code":"42501"'
    rest POST "elder_photos?on_conflict=id" "{\"id\":\"$u1\",\"elder_id\":\"$ELDER\",\"sender_name\":\"Maximiliano\"}" \
        -H 'Prefer: resolution=ignore-duplicates,return=minimal'
    expect_rest "R2 11-letter sender (23514)" 400 '"code":"23514"'
    rest POST "elder_photos?on_conflict=id" "{\"id\":\"$u1\",\"elder_id\":\"$ELDER\",\"sender_name\":\"Pilar\",\"object_path\":\"x\"}" \
        -H 'Prefer: resolution=ignore-duplicates,return=minimal'
    expect_rest "R2 with object_path (428C9)" 400 '"code":"428C9"'
    rest GET "elder_photos?elder_id=eq.$ELDER&select=id&limit=1" '' -H 'Prefer: count=exact'
    expect_rest "R2-check count" 200
    grep -qi '^content-range: 0-0/1' "$HDRS" || die "row count is not 1: $(grep -i '^content-range' "$HDRS")"
    echo "      Content-Range 0-0/1 (one row after two inserts)"
    rest GET "elder_photos?elder_id=eq.$ELDER&select=id,sender_name,created_at&order=created_at.desc&limit=60" ''
    expect_rest "R4 list" 200 "\"id\":\"$u1\",\"sender_name\":\"Pilar\",\"created_at\":\""
    rest GET "elder_photos?elder_id=eq.$ELDER_OTHER&select=id&order=created_at.desc&limit=1" '' -H 'Prefer: count=exact'
    expect_rest "R5 empty album" 200 '[]'
    grep -qi '^content-range: \*/0' "$HDRS" || die "empty R5 is not */0"

    # R1 face link
    pc="$ELDER/contacts/$u2.jpg"
    rest PATCH "elder_contacts?id=eq.$CONTACT_ID&elder_id=eq.$ELDER&select=id" '{"photo_url":"https://x/y.jpg"}' \
        -H 'Prefer: return=representation'
    expect_rest "R1 with a URL (23514)" 400 '"code":"23514"'
    rest PATCH "elder_contacts?id=eq.$CONTACT_ID&elder_id=eq.$ELDER&select=id" "{\"photo_url\":\"$pc\"}" \
        -H 'Prefer: return=representation'
    expect_rest "R1 own path" 200 "[{\"id\":\"$CONTACT_ID\"}]"
    rest PATCH "elder_contacts?id=eq.$(new_uuid)&elder_id=eq.$ELDER&select=id" "{\"photo_url\":\"$pc\"}" \
        -H 'Prefer: return=representation'
    expect_rest "R1 unknown row gives []" 200 '[]'
    rest PATCH "elder_contacts?id=eq.$CONTACT_ID&elder_id=eq.$ELDER&select=id" '{"photo_url":null}' \
        -H 'Prefer: return=representation'
    expect_rest "R1 clear" 200 "[{\"id\":\"$CONTACT_ID\"}]"

    # R3 then S3, and the missing-file answers
    rest DELETE "elder_photos?id=eq.$u1" '' -H 'Prefer: return=minimal'
    expect_rest "R3 remove row" 204
    s3 "$p1";                                                 expect "S3 delete" OK
    s3 "$p1";                                                 expect "S3 already deleted" NOT_FOUND
    s2 "$p1";                                                 expect "S2 after delete" NOT_FOUND
    http "$ST$SIGNED_GET";                                    expect_quiet "signed download after the delete" NOT_FOUND
    s3 "$p1" no-such-bucket;                                  expect "S3 missing bucket" NOT_READY

    # A file of an elder that left the family: hidden and not deletable
    s1 "$pc" "$WORK/small.jpg";                               expect "S1 face for the hidden case" OK
    sign_up "$ELDER/contacts/$ux.jpg";                       expect_quiet "sign a face upload URL" OK
    sql "update public.elders set family_id = '$FAMILY_OTHER' where id = '$ELDER'"
    redeem "$WORK/small.jpg";                                 expect_quiet "redeem it after the elder left" REFUSED
    s2 "$pc";                                                 expect "S2 file of an elder outside the family" NOT_FOUND
    s3 "$pc";                                                 expect "S3 file of an elder outside the family" REFUSED
    s4 "$ELDER/contacts";                                     expect "S4 folder of an elder outside the family" OK
    [ "$(cat "$BODY")" = '[]' ] || die "S4 showed the files of an elder outside the family"
    sql "update public.elders set family_id = '$FAMILY_OWN' where id = '$ELDER'"
    s3 "$pc";                                                 expect "S3 face" OK

    # Caps: 10 box files one by one, signed URLs minted while there is room, then
    # $PARALLEL parallel uploads: exactly 40 files, the rest refused, and the signed
    # URLs refused once the folder is full.
    local i first sig_urls=() n_ok=0 n_refused=0
    first="$ELDER/reminders/$(new_uuid).jpg"
    s1 "$first" "$WORK/small.jpg";                            expect "S1 first box" OK
    for i in $(seq 2 10); do
        s1 "$ELDER/reminders/$(new_uuid).jpg" "$WORK/small.jpg"
        [ "$(category)" = OK ] || die "box upload $i: HTTP $CODE $(body_line)"
    done
    for i in 1 2 3; do
        sign_up "$ELDER/reminders/$(new_uuid).jpg"; [ "$CODE" = 200 ] || die "sign box URL $i: HTTP $CODE"
        sig_urls+=("$SIGNED")
    done
    CHECKS=$((CHECKS + 1)); echo "  ok  10 box uploads, 3 signed upload URLs minted  all OK"
    mkdir -p "$WORK/par"; rm -f "$WORK/par/"*
    for i in $(seq 1 "$PARALLEL"); do
        curl -sS --max-time 60 -o "$WORK/par/$i.body" -w '%{http_code}' -X POST \
            "$ST/object/$BUCKET/$ELDER/reminders/$(new_uuid).jpg" "${AUTH[@]}" -H 'Content-Type: image/jpeg' \
            -H 'x-upsert: false' --data-binary "@$WORK/small.jpg" > "$WORK/par/$i.code" 2>/dev/null &
    done
    wait
    for i in $(seq 1 "$PARALLEL"); do
        CODE="$(cat "$WORK/par/$i.code")"; cp "$WORK/par/$i.body" "$WORK/body"; BODY="$WORK/body"
        case "$(category)" in
            OK) n_ok=$((n_ok + 1)) ;;
            REFUSED) n_refused=$((n_refused + 1)); [ "$(cat "$BODY")" = "$REFUSED_BODY" ] || die "parallel refusal body changed" ;;
            *) die "parallel upload $i: $(category) (HTTP $CODE) $(body_line)" ;;
        esac
    done
    [ "$(count_files "$ELDER/reminders/")" = "$BOX_CAP" ] || die "parallel uploads left $(count_files "$ELDER/reminders/") box files (cap $BOX_CAP)"
    CHECKS=$((CHECKS + 1))
    echo "  ok  $PARALLEL parallel box uploads                       $n_ok OK, $n_refused REFUSED, folder holds $BOX_CAP"
    for i in "${sig_urls[@]}"; do
        SIGNED="$i"; redeem "$WORK/small.jpg"
        expect_quiet "signed box upload at the cap (no key)" REFUSED
        [ "$(cat "$BODY")" = "$REFUSED_BODY" ] || die "signed refusal body is not the row-3 body"
    done
    [ "$(count_files "$ELDER/reminders/")" = "$BOX_CAP" ] || die "signed URLs went past the cap"
    echo "      folder still holds $BOX_CAP; refusal body is the row-3 REFUSED body"
    s1 "$ELDER/reminders/$ux.jpg" "$WORK/small.jpg";          expect "S1 box $((BOX_CAP + 1)) (folder full)" REFUSED
    s1 "$first" "$WORK/small.jpg";                            expect "S1 retry of a box at the cap" ALREADY_THERE
    s1 "$ELDER/contacts/$ux.jpg" "$WORK/small.jpg";           expect "S1 contacts at the box cap" OK
    s3 "$ELDER/contacts/$ux.jpg";                             expect "S3 that face" OK
    for i in $(sql "select name from storage.objects where bucket_id = '$BUCKET' and left(name, length('$ELDER/reminders/')) = '$ELDER/reminders/'"); do
        s3 "$i"; [ "$CODE" = 200 ] || die "box delete: HTTP $CODE $(body_line)"
    done
    echo "      $BOX_CAP box files deleted"
}

KEY="$SUPABASE_ANON_KEY"
case "$KEY" in eyJ*) matrix "legacy anon key (apikey + Bearer)" ;; *) matrix "anon key (apikey only)" ;; esac
if [ -n "${SUPABASE_PUBLISHABLE_KEY:-}" ]; then
    KEY="$SUPABASE_PUBLISHABLE_KEY"
    matrix "publishable key (apikey only)"
else
    echo "== publishable key: not set, skipped"
fi

left=$(count_files "$ELDER/")
[ "$left" = 0 ] || die "$left test file(s) still in the bucket"
echo "$CHECKS checks passed"
echo "PHOTO SMOKE OK"
