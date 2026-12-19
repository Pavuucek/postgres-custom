#!/usr/bin/env bash
# Starts an image, creates the extensions Immich and Dawarich use, and checks that they work and have
# the versions the tag promises.
#
# Usage: test/smoke.sh <image> <Immich tag> [<PostGIS package version>]
#   e.g. test/smoke.sh postgres-custom:test 19-vectorchord1.5.0-pgvector0.8.7 3.7.0+dfsg-3.pgdg12+1
set -euo pipefail

image=$1
tag=$2
postgis_package=${3:-}
if [[ ! $tag =~ ^([0-9]+)-vectorchord([0-9.]+)-pgvector([0-9.]+)$ ]]; then
    echo "unexpected tag format: $tag" >&2
    exit 2
fi
want_major=${BASH_REMATCH[1]}
want_vchord=${BASH_REMATCH[2]}
want_vector=${BASH_REMATCH[3]}
# 3.7.0+dfsg-3.pgdg12+1 -> 3.7.0
want_postgis=${postgis_package%%[+~-]*}

name="postgres-custom-smoke-$$"
# shellcheck disable=SC2329 # called by the trap below
cleanup() {
    local status=$?
    if ((status != 0)); then
        echo "--- last log lines of $name:" >&2
        docker logs "$name" 2>&1 | tail -n 40 >&2 || true
    fi
    docker rm -f "$name" >/dev/null 2>&1 || true
}
trap cleanup EXIT

# POSTGRES_USER is set like Immich's compose file does; the image's healthcheck script relies on it.
docker run -d --name "$name" -e POSTGRES_USER=postgres -e POSTGRES_PASSWORD=smoke "$image" >/dev/null

# The entrypoint runs initdb behind a temporary server first; wait until the real server is up.
ready=
for _ in $(seq 180); do
    if docker logs "$name" 2>&1 | grep 'PostgreSQL init process complete' >/dev/null &&
        docker exec "$name" pg_isready -q -U postgres; then
        ready=1
        break
    fi
    sleep 1
done
[[ -n $ready ]] || { echo "server did not come up within 180 s" >&2; exit 1; }

sql() {
    docker exec -i "$name" psql -U postgres -d postgres -AtX -v ON_ERROR_STOP=1 "$@"
}

failed=0
check() { # check <what> <expected> <actual>
    if [[ $2 == "$3" ]]; then
        printf 'ok    %-34s %s\n' "$1" "$3"
    else
        printf 'FAIL  %-34s expected %s, got %s\n' "$1" "$2" "$3"
        failed=1
    fi
}

sql -q <<'SQL'
SET client_min_messages = warning;
CREATE EXTENSION vchord CASCADE;
CREATE EXTENSION postgis;
CREATE EXTENSION earthdistance CASCADE;
SQL

check "PostgreSQL major" "$want_major" "$(sql -c "SELECT current_setting('server_version_num')::int / 10000")"
# Immich's config writes it as 'vchord.so'.
check "vchord preloaded" "t" "$(sql -c "SELECT 'vchord' = ANY (string_to_array(replace(replace(current_setting('shared_preload_libraries'), ' ', ''), '.so', ''), ','))")"
check "vchord version" "$want_vchord" "$(sql -c "SELECT extversion FROM pg_extension WHERE extname = 'vchord'")"
check "vector version (Immich's build)" "$want_vector" "$(sql -c "SELECT extversion FROM pg_extension WHERE extname = 'vector'")"
if [[ -n $want_postgis ]]; then
    check "postgis version" "$want_postgis" "$(sql -c "SELECT extversion FROM pg_extension WHERE extname = 'postgis'")"
fi

# A VectorChord index that the planner actually uses.
sql -q <<'SQL'
CREATE TABLE items (id int, embedding vector(3));
INSERT INTO items SELECT i, ARRAY[random(), random(), random()]::vector(3) FROM generate_series(1, 2000) i;
CREATE INDEX items_embedding ON items USING vchordrq (embedding vector_l2_ops);
ANALYZE items;
SQL
knn="SELECT id FROM items ORDER BY embedding <-> '[0.5,0.5,0.5]' LIMIT 5"
plan=$(sql -q -c "SET enable_seqscan = off" -c "EXPLAIN $knn")
check "vchordrq index scan" "yes" "$([[ $plan == *items_embedding* ]] && echo yes || echo no)"
check "vchordrq nearest neighbours" "5" "$(sql -c "SELECT count(*) FROM ($knn) t")"

# Prague to Brno is about 185 km, as the geodesic (PostGIS) and on a sphere (earthdistance, used by Immich).
check "postgis geography distance" "t" "$(sql -c "SELECT ST_Distance('SRID=4326;POINT(14.4378 50.0755)'::geography, 'SRID=4326;POINT(16.6068 49.1951)'::geography) BETWEEN 180000 AND 190000")"
check "postgis transform (PROJ data)" "t" "$(sql -c "SELECT round(ST_X(ST_Transform(ST_SetSRID(ST_MakePoint(14.4378, 50.0755), 4326), 3857))) BETWEEN 1600000 AND 1610000")"
check "earthdistance" "t" "$(sql -c "SELECT earth_distance(ll_to_earth(50.0755, 14.4378), ll_to_earth(49.1951, 16.6068)) BETWEEN 180000 AND 190000")"
check "postgis needs no upgrade" "t" "$(sql -c "SELECT postgis_full_version() NOT LIKE '%need%upgrade%'")"

echo "postgis_full_version: $(sql -c 'SELECT postgis_full_version()')"
exit "$failed"
