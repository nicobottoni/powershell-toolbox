# File Migration Manager

A lightweight, interactive PowerShell console wrapper for managing multiple **Robocopy** migration jobs. Designed for administrators migrating Windows file-server folders, shares, or volumes using local or UNC paths.

**Release:** v1.0.0 (portfolio release). **Target:** Windows PowerShell 5.1 on Windows with `robocopy.exe` available.

## Features

- Projects with CSV-based jobs, readable folders, and per-project logs and history.
- Preview, read-only dry run (`/L`), initial copy, delta sync, and manually confirmed final sync.
- Permission profiles: `DataOnly` (`/COPY:DAT`), `DataWithACL` (`/COPY:DATS`), `FullSecurity` (`/COPYALL`).
- Configurable Robocopy threads (1–128, default 16), `/TEE` console output and `/NP` reduced progress noise.
- Basic source/destination checks, status and exit-code reporting, and a read-only project overview.
- No automatic destination deletion: `/MIR` and `/PURGE` are not used.

## Requirements

- Windows PowerShell 5.1; Windows with `robocopy.exe` in `PATH`.
- Read access to source and appropriate write access to destination for real copies.
- Network access to both SMB shares when launched from a management workstation or VM.
- Sufficient target capacity; **the tool does not estimate required capacity**.

## Quick start

```powershell
cd C:\Tools\FileMigrationManager
.\Start-FileMigration.ps1
```

1. Select **Create project** and enter a project name, e.g. `LabMigration`.
2. Select **Add job** and provide absolute source and destination paths.
3. Select **Robocopy preview** to inspect the command.
4. Select **Dry run** to list differences without modifying data.
5. Only after reviewing paths, permissions and target capacity, select **Initial copy** and confirm `COPY`.
6. Use **Delta sync** for subsequent passes; use **Final sync** only after stopping source writes externally.

The tool creates `Data/` and `Projects/` on first launch. A project creates `Projects/<Name>/Jobs.csv`, `History.csv` after the first run, and `Logs/`.

## Job CSV

See [`Examples/Jobs.csv`](Examples/Jobs.csv). It is an **example only**, not imported automatically. To use it, first create a project through the menu, then edit that project's generated `Jobs.csv` with the same column names. Preserve unique job IDs and use `Enabled=True` explicitly. Do not edit the CSV while the tool is running.

| Column | Description |
|---|---|
| `Id` | Unique job identifier (GUID) |
| `Name` | Unique job name within project |
| `Source` | Absolute local or UNC source directory |
| `Destination` | Absolute local or UNC destination directory |
| `PermissionMode` | `DataOnly`, `DataWithACL`, `FullSecurity` |
| `ExtraOptions` | Must be empty; arbitrary switches are not supported |
| `Enabled` | `True` to allow execution, otherwise blocked |
| `Threads` | Integer from 1 to 128; defaults to 16 when blank |

## Copy behavior and NTFS security

- **DataOnly** transfers file data, attributes and timestamps, but not source NTFS ACLs. Newly created destination files normally inherit destination folder permissions; **existing destination ACLs are not reset**.
- **DataWithACL** includes file security (`S`) but not owner or audit metadata.
- **FullSecurity** uses `/COPYALL`, which includes owner and audit metadata and requires appropriate privileges.
- Directory metadata uses `/DCOPY:DAT`. `/XJ` excludes junction points.
- Initial, delta and final phases use `/E`: they can create or overwrite destination files but **do not delete destination-only files**.
- Final sync requires an operator statement (`FROZEN`) and a separate `COPY` confirmation; the tool **does not enforce a write freeze or perform cutover**.

## Logs and status

Robocopy writes to per-project `Logs/` while `/TEE` also displays console output; `/NP` suppresses per-file percentage output. History records start/end timestamps, mode, exit code and log path. Robocopy exit codes 0–3 are routine results; 4–7 require review; 8+ indicate failures. A successful exit code is **not** independent data-integrity verification.

## Known limitations

- Lexical path overlap checks do not resolve SMB aliases, DFS links, or all reparse points.
- Basic preflight checks accessibility, not guaranteed write access to existing files or sufficient free capacity.
- Force termination or power loss can leave a run without a final history record.
- Summary extraction assumes an English Robocopy log format; raw log remains authoritative.
- No file-content hashing, automated cutover, scheduling, or multi-job parallelism.
- When copying between two SMB servers from a management VM, file data usually traverses that VM.
- Test with disposable data first; review security and storage impact before production use.

## Privacy and publication

`Data/`, `Projects/`, and `Logs/` are ignored by Git. **Never commit real migration histories, customer file names, UNC paths, credentials, or environment-specific screenshots.** The example uses fictional server names only.
