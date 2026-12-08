# Deployment

The site deploys as **immutable releases behind an atomically swapped symlink**,
so a deploy is never partially visible and any previous release can be made live
again in milliseconds.

## Commands

| Command | What it does |
| --- | --- |
| `npm run deploy` | Build the site, upload a new release, swap to it, verify it |
| `npm run deploy:dry` | Show exactly what would upload; change nothing on the host |
| `npm run releases` | List release snapshots, marking the live one |
| `npm run rollback` | Make the previous release live again |
| `npm run rollback -- <id>` | Make a specific release live (e.g. `20261208-113408`) |
| `npm run release` | Rebuild the Unity game (Windows + WebGL) **and** deploy |
| `npm run deploy:setup` | One-time host migration (already done; safe to re-run) |

## Layout on the host

```
/home/codya100/
  obraxusgames.com -> deploy/current        # web root is a symlink (set once)
  deploy/
    current -> releases/20261208-113649     # swapped atomically each deploy
    releases/
      20261208-113649/                      # live
      20261208-113608/                      # rollback targets (KEEP_RELEASES=5)
      ...
    incoming/                               # upload staging; never served
```

## Why it is atomic

1. **Upload to staging.** Files land in `deploy/incoming/<ts>/`, which no URL
   maps to. A half-finished or interrupted upload is therefore unreachable.
2. **Promote by rename.** Once the upload succeeds, `mv` turns staging into
   `releases/<ts>/`. A release directory only ever exists complete.
3. **Swap with one `rename(2)`.** `current` is repointed by creating a temporary
   symlink and renaming it over the old one. `rename(2)` is atomic, so every
   request is served *entirely* by the old release or *entirely* by the new one.
   (`ln -sfn` is **not** atomic — it unlinks then recreates, and a request
   landing in that gap gets a 404. That is why the temp-symlink dance exists.)
4. **Nothing is deleted from a live directory.** The previous in-place
   `rsync --delete` into the web root was the real hazard: it could delete an
   old asset before the new `index.html` arrived, or vice versa.

## Verification and automatic rollback

After swapping, the deploy fetches the site root **and the content-hashed JS
bundle from that exact build**. The hashed filename is the meaningful check: if
the new release were not actually being served, that filename would 404. If
either request fails, the deploy swaps `current` back to the previous release
and exits non-zero, leaving the bad release on disk for inspection.

> Note: this site has an SPA fallback, so *any* unmatched path returns
> `index.html` with a 200. A 200 on `/` alone proves little — the hashed-asset
> check is what actually detects a broken or stale release.

## Why snapshots are cheap

Uploads use `rsync --link-dest=<previous release>`, so files that did not change
are **hardlinked** to the previous release instead of re-uploaded or re-stored.
Five full snapshots of this 191 MB site currently occupy ~198 MB total, and a
deploy that only changes `index.html` transfers only `index.html`.

Releases stay immutable because rsync replaces changed files rather than editing
them in place, so a hardlinked file is never modified underneath another release.

## Caveats

- The web root is a **symlink**, which Apache serves because the host allows
  symlink following (verified). If DreamHost's panel ever recreates
  `obraxusgames.com` as a real directory, re-run `npm run deploy:setup`.
- DreamHost recreates its root-owned `.dh-diag` symlink and empty
  `favicon.ico` / `favicon.gif` inside whatever directory is served. These are
  excluded from uploads and are harmless.
- `KEEP_RELEASES` (default 5) and `DEPLOY_VERIFY_URL` can be overridden in
  `deploy.env`.
- The one-time `deploy:setup` cutover had a sub-second window while the web root
  was renamed and the symlink created. Every deploy *after* it is atomic.
- A pre-migration backup of the original web root is kept at
  `/home/codya100/obraxusgames.com.pre-atomic-<ts>` (~191 MB). Safe to delete.

## Windows note

These scripts run under Git Bash (pinned via `.npmrc`'s `script-shell`). Git
Bash rewrites absolute POSIX paths into Windows paths, which silently broke
`--link-dest` (rsync could not find the previous release and copied every file).
`deploy.sh` disables that conversion for the rsync call with
`MSYS2_ARG_CONV_EXCL='*' MSYS_NO_PATHCONV=1`; both are no-ops on Linux/macOS.
