# postgres-custom

[![build](https://github.com/Pavuucek/postgres-custom/actions/workflows/build.yml/badge.svg)](https://github.com/Pavuucek/postgres-custom/actions/workflows/build.yml)

Immich's official PostgreSQL image with **PostGIS** added, so one PostgreSQL server can hold Immich
*and* apps that need PostGIS, such as [Dawarich](https://github.com/Freika/dawarich).

Unofficial and not affiliated with Immich.

## Why

Immich's database image (`ghcr.io/immich-app/postgres`) ships VectorChord and pgvector, configured and
tested by the Immich team, but no PostGIS. A common workaround installs PostGIS when the container starts
(an `apt install` in a post-start hook). That needs network access on every recreate, and it races the apps
that connect early. If the hook also installs `postgresql-NN-pgvector`, it replaces Immich's own pgvector
build with one Immich hasn't tested together with VectorChord.

This image is Immich's image plus one layer: PostGIS from the PostgreSQL apt repository (PGDG). Everything
else stays as Immich ships it: the entrypoint, the configuration, the environment variables and the data
layout.

## Tags

The tags mirror Immich's, so switching only changes the image name:

| Immich | This image |
|---|---|
| `ghcr.io/immich-app/postgres:19-vectorchord1.5.0-pgvector0.8.7` | `ghcr.io/pavuucek/postgres-custom:19-vectorchord1.5.0-pgvector0.8.7` |
| `ghcr.io/immich-app/postgres:19-vectorchord1.5.0` | `ghcr.io/pavuucek/postgres-custom:19-vectorchord1.5.0` |

Built now: PostgreSQL 17, 18 and 19, each with VectorChord 1.5.0 and pgvector 0.8.7, for amd64 and arm64
(see [`images.json`](images.json)). Each build also gets a dated tag, such as
`19-vectorchord1.5.0-pgvector0.8.7-20261219`, for pinning or rolling back.

There is no `-upgrade` variant; see [Major upgrades](#major-postgresql-upgrades).

## Usage

In Immich's `docker-compose.yml`, change the `database` service's image:

```yaml
  database:
    image: ghcr.io/pavuucek/postgres-custom:19-vectorchord1.5.0-pgvector0.8.7
```

On Unraid, edit the container and change *Repository*.

Give every other app its own role and database. Creating an extension needs a superuser, once per database.
For Dawarich:

```sql
\c dawarich
CREATE EXTENSION IF NOT EXISTS postgis;
```

When an image update brings a newer PostGIS, `SELECT postgis_full_version();` in such a database reports
that the extension needs an upgrade. Run `SELECT postgis_extensions_upgrade();` there.

## Major PostgreSQL upgrades

Immich's `-upgrade` images run `pg_upgrade`, which can't upgrade a cluster that uses PostGIS unless both
versions have it. Use a dump and restore instead. Outline:

1. Stop the apps, then dump everything:
   `docker exec <container> pg_dumpall -U <user> > all.sql`
2. Switch the container to the new major's tag, with an empty data directory.
3. Restore. The `sed` sets the `search_path` the way Immich's restore instructions do, but with `false`:
   their `true` only works inside `--single-transaction`, and a `pg_dumpall` restore can't run as one
   transaction.

   ```sh
   sed "s/SELECT pg_catalog.set_config('search_path', '', false);/SELECT pg_catalog.set_config('search_path', 'public, pg_catalog', false);/" all.sql \
     | docker exec -i <container> psql -U <user> -d postgres
   ```

   An error saying that your superuser role already exists is expected.
4. Run `docker exec <container> vacuumdb -U <user> --all --analyze-in-stages`, then start the apps.

## How it's built

- [`images.json`](images.json) lists the Immich tags this repo follows. Each is pinned to a digest and to
  an exact PostGIS package version.
- A daily workflow refreshes the pins. It commits them and rebuilds only the affected images when Immich
  republishes a tag (for example, for a PostgreSQL minor release) or when PGDG ships a new PostGIS build.
- When Immich publishes a new combination (a VectorChord or pgvector release, or a new PostgreSQL major),
  the workflow opens an issue. Following it is a deliberate step.
- Each image is smoke-tested ([`test/smoke.sh`](test/smoke.sh)) before it's pushed. The test creates the
  extensions and checks their versions, checks that a query uses a VectorChord index, and has PostGIS
  compute a geodesic distance and a projection.
- Every image comes with a build provenance attestation:

  ```sh
  gh attestation verify oci://ghcr.io/pavuucek/postgres-custom:19-vectorchord1.5.0-pgvector0.8.7 --repo Pavuucek/postgres-custom
  ```

To build locally:

```sh
docker build -t postgres-custom .          # PostgreSQL 19 and the newest PostGIS
test/smoke.sh postgres-custom 19-vectorchord1.5.0-pgvector0.8.7
scripts/update-images.py                   # refresh images.json (needs Docker)
```

## Licenses

This repository is under the MIT license. The image contains PostgreSQL and pgvector (PostgreSQL License),
VectorChord and Immich's image scripts (AGPL-3.0), PostGIS (GPL-2.0-or-later), and Debian packages under
their own licenses.

## Status

A personal project, maintained on a best-effort basis because I run it myself. Issues and pull requests are
welcome.
