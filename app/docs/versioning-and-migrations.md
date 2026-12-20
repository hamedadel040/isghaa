# Versioning and local-data migrations (Isghaa / إصغاء)

Status: implemented 2026-12-19 (app-only layer). Nothing here is a
store submission; no build was published.

## Four independent version numbers

| Version | Where | Meaning |
|---|---|---|
| App version `1.0.0+1` | `pubspec.yaml` `version:` (source of truth for store builds), mirrored in `lib/app_version.dart` | User-facing release. Shown in About. A guard test fails if the mirror and pubspec diverge. |
| Local-data schema `2` | `kLocalDataSchemaVersion` in `lib/data_migrations.dart`, stored on device as `isghaa.schema_version.v1` | Layout of everything in SharedPreferences as a whole. |
| Per-store inner `v` | Inside each store's JSON (`isghaa.*.v1` keys) | That store's own shape. Most are `1`; progress-sync writes `2`. Backup import/export ceilings per key live in `LocalBackupService._knownInnerVersionCeiling` — raise it together with any store that raises its inner version. |
| Backup file format `2` | `LocalBackupService.currentVersion` in `lib/settings.dart` | Encrypted export envelope (v1 plaintext is import-only legacy). See `docs/encrypted-backup-format.md`. |

Raising one never implies raising another.

## App version policy

- Build number (`+N`) increases for every distributed build and is
  never reused (both stores require this).
- Version name is semantic: breaking/removal = major, feature =
  minor, fix = patch.
- Per release: bump `pubspec.yaml` and `lib/app_version.dart`
  together (guard test enforces), and record the change in the
  release notes. The About screen shows `name+build` so bug reports
  name an exact build.

## Schema migration contract

Runner: `runLocalDataMigrations` in `lib/data_migrations.dart`,
called once at startup before `runApp` (`lib/main.dart`). It never
throws and never blocks opening the app; every outcome is a
`MigrationReport` (key names and counts only, no data values).

- Absent marker = schema 0 (data from before this layer, or a fresh
  install with no data, which only gets the marker written).
- Steps are sequential `N -> N+1` pure transforms over a snapshot
  map (`kLocalDataMigrations`), each idempotent, each preserving
  keys/fields it does not understand. Corrupt values are left for
  their tolerant readers; migration never deletes progress.
- Before any data write, a full snapshot (all prefs keys except
  secrets — dev-tunnel keys, PKCE verifier, device identity,
  account session) is written to `isghaa.migration_backup.v1` and
  read back for verification. Backup failure or an oversized
  snapshot (>20M chars) aborts the migration before touching data.
  The slot holds only the latest pre-upgrade copy, is registered in
  the privacy inventory as personal data, never enters the user's
  encrypted backup, and is removed by delete-all.
- The migrated result is computed fully in memory, then changed
  keys are written and read back, and the schema marker is written
  **last**. Any failure (step throws, write returns false, verify
  mismatch, marker write fails) rolls back from the snapshot —
  rewriting only keys that actually differ, removing added keys,
  restoring the original marker — and verifies the rollback.
  Rollback failure is reported honestly (`rollbackFailed`); the
  backup slot and old marker remain for the next launch.
- Crash mid-migration is safe: the marker is still old, steps are
  idempotent, and an existing backup slot for the same
  `from -> to` upgrade is **not** overwritten, so it still holds
  the true pre-upgrade originals.
- Downgrade protection: a marker newer than this app's schema is
  never touched (no writes at all), so old code cannot destroy
  progress written by newer code. A corrupt marker (wrong type,
  negative) fails closed with no writes. A missing step in the
  chain also fails closed before any write.
- Restoring a user backup never writes or removes the marker or
  the migration-backup slot (both are backup-ineligible in the
  registry, and crafted backups containing them are rejected).
  Legacy shapes inside a restored backup are normalized on the way
  in (precise device location rounded, family without `v`
  stamped), so an old backup cannot reintroduce what a migration
  already fixed.

## Current chain

- `0 -> 1`: round precise saved device-location coordinates to
  ~100 m in place (previously rounded only on read/export, while
  the precise value stayed on disk), preserving all other fields.
- `1 -> 2`: stamp legacy family state that has no `v` field with
  `v: 1` explicitly (the shape its reader already accepted
  implicitly), preserving members and unknown fields. The same
  stamping applies on backup export/import so legacy family data
  is neither silently excluded from exports nor rejected on
  import.

## Adding a future step (checklist)

1. Append a `LocalDataMigration(fromVersion: current, ...)` and
   raise `kLocalDataSchemaVersion` by one. Never edit a shipped
   step.
2. Transform must be pure, idempotent, preserve unknown
   keys/fields, and leave corrupt values untouched.
3. Add a fixture of the previous schema's real shapes and tests:
   sequential upgrade from every older schema, progress intact,
   backup-before-write, rollback on step/write/verify failure,
   crash-resume, downgrade no-touch.
4. If a store's inner `v` rises, raise its backup ceiling in
   `_knownInnerVersionCeiling` in the same change.
5. New prefs keys must be registered in `kLocalDataRegistry`
   (privacy guard test) and, if secret, added to
   `kMigrationExcludedKeys` (guard test cross-checks).

## Honest limits

- SharedPreferences writes are sequential, not transactional; the
  snapshot + verify + rollback above is the safety net, and a
  power loss exactly during rollback can still leave a mixed state
  with the pre-upgrade copy preserved in the backup slot for the
  next launch's retry. Since 2026-12-19 that slot also has a
  user-facing manual restore UI (Settings -> manual restore,
  `lib/backup_restore_page.dart`): schema status, diff preview,
  explicit confirmation, a pre-restore safety copy
  (`isghaa.pre_restore_safety.v1`, excluded from migration
  snapshots so snapshots never nest), automatic rollback on
  failure, manual undo, and explicit deletion of either slot.
  Manual restore of the pre-upgrade copy is blocked when the
  device data is from a newer schema than the app or the marker
  is corrupt, unknown keys in the slot are never written, and the
  schema marker itself is never touched by a restore.
- Only SharedPreferences data is covered. Secure-storage secrets,
  content-pack files, recordings, and download files have their
  own formats and are not migrated here.
- Migrations run at startup before the first frame; a future step
  over very large local data could add startup latency and would
  need measuring on a low-end device before shipping.
