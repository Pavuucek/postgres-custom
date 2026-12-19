# Immich's PostgreSQL image (VectorChord + pgvector, as Immich builds and tests them) plus PostGIS.
#
# CI passes both arguments from images.json: BASE pinned to a digest and POSTGIS_VERSION to an exact
# Debian package version. The defaults only make a plain `docker build .` work.
ARG BASE=ghcr.io/immich-app/postgres:19-vectorchord1.5.0-pgvector0.8.7
FROM ${BASE}

ARG POSTGIS_VERSION=

# PostGIS comes from the PGDG apt repository that the official postgres base image already has set up.
# pgvector is deliberately left alone: Immich compiles it from source, and PGDG's postgresql-NN-pgvector
# package would replace it with a version Immich hasn't tested together with VectorChord.
RUN set -eux; \
    pin="${POSTGIS_VERSION:+=$POSTGIS_VERSION}"; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        "postgresql-${PG_MAJOR}-postgis-3${pin}" \
        "postgresql-${PG_MAJOR}-postgis-3-scripts${pin}"; \
    rm -rf /var/lib/apt/lists/*; \
    lib="/usr/lib/postgresql/${PG_MAJOR}/lib"; \
    ls "$lib/vchord.so" "$lib/vector.so" "$lib/postgis-3.so"
