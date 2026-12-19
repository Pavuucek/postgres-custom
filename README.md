# postgres-custom

[![build](https://github.com/Pavuucek/postgres-custom/actions/workflows/build.yml/badge.svg)](https://github.com/Pavuucek/postgres-custom/actions/workflows/build.yml)

Immich's PostgreSQL image (`ghcr.io/immich-app/postgres`) with PostGIS added, so one server can hold Immich
and PostGIS apps such as Dawarich. Unofficial.

The tags mirror Immich's. To switch, replace the image name and keep the tag:

```text
ghcr.io/pavuucek/postgres-custom:19-vectorchord1.5.0-pgvector0.8.7
```

[`images.json`](images.json) lists the tags that are built. Each build also gets a dated tag (`…-YYYYMMDD`).
Images are amd64 only. They're rebuilt automatically when Immich's image or the PostGIS package changes.

Enable PostGIS in a database with `CREATE EXTENSION postgis;`. There's no `-upgrade` variant: for major
upgrades, dump and restore.

This repository is MIT-licensed. The image contains AGPL-3.0, GPL-2.0-or-later and PostgreSQL-licensed
software.
