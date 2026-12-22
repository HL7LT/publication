# Rebuild the CI builds on build.fhir.org

Use this guide when an IG page at `https://build.fhir.org/ig/HL7LT/...` is missing or out of date.

## Why builds disappear

| | CI build | Published release |
|---|---|---|
| Where | `https://build.fhir.org/ig/HL7LT/{repo}` | `https://hl7.lt/fhir/{ig}/{version}` |
| Purpose | Preview of the latest work | Fixed version for implementers |
| How long it stays | [Deleted after 90 days without activity](https://github.com/FHIR/auto-ig-builder#ig-auto-builder-purge-policy) | Permanent |
| How to create it | Push a commit, or use this guide | [HOWTO.md](HOWTO.md) |

Nothing is lost when a CI build is deleted: the source stays in GitHub, and the build can be run again. To give people a link that doesn't expire, publish a release.

## Option 1: scripts

They need internet access, but no GitHub account, Java or SUSHI. The builds run on the HL7 server.

**1. Check the state.** This changes nothing.

macOS or Linux:

```bash
./_rebuild_ci.sh --status
```

Windows:

```powershell
powershell -ExecutionPolicy Bypass -File .\_rebuild_ci.ps1 -Status
```

| State | Meaning | What to do |
|---|---|---|
| `OK` | The latest build succeeded | Nothing |
| `MISSING` | There is no build on the server | Rebuild |
| `FAILED` | The latest build failed. An older version may still be shown | Fix the cause first. See [When a build fails](#when-a-build-fails) |

**2. Rebuild.** Name the IGs, or use `all`:

```bash
./_rebuild_ci.sh eu base
./_rebuild_ci.sh all
```

```powershell
powershell -ExecutionPolicy Bypass -File .\_rebuild_ci.ps1 eu base
powershell -ExecutionPolicy Bypass -File .\_rebuild_ci.ps1 all
```

IGs depend on each other, so the scripts build them in this order and wait for each stage. They also wait about a minute after each stage, until the server's package index lists the new builds:

1. `eu`
2. `base`
3. `lab`, `lifestyle`, `vitalsigns`
4. `breast`, `cervical`, `colorectal`, `cvd`, `lung`, `prostate`, `espbi`

If a stage fails, the script stops, because the later IGs would fail too. It waits up to 30 minutes per stage. To start the builds without waiting, add `--no-wait` (`-NoWait` on Windows), then check the state later.

## Option 2: GitHub website

For one IG, if you have write access to its repository:

1. Open the repository, for example [HL7LT/ig-lt-base](https://github.com/HL7LT/ig-lt-base/actions/workflows/rebuild-ci.yml).
2. Go to **Actions > Rebuild on build.fhir.org > Run workflow**.

A green check there means that the build was started, not that it succeeded. Follow the order above yourself.

## When a build fails

Running the same build again doesn't help until the cause is fixed. The status command prints a link to the log and lists any packages the build could not find:

```text
FAILED   ig-lt-base  2026-10-03 16:27:49 UTC
         packages not found: lt.hl7.fhir.eu#0.0.3
```

This means that `sushi-config.yaml` asks for a version that was never published. There are two ways to fix it:

- **Work in progress:** set the LT dependency to `current`. The build then uses the latest CI build of that IG, so that IG must be built first.

  ```yaml
  dependencies:
    lt.hl7.fhir.eu: current
  ```

- **Release:** publish the missing version first, following [HOWTO.md](HOWTO.md). The dependent IGs can then keep the fixed version.

Pushing the fix to `main` starts a new build of that IG automatically. For any other error, search the log for `error`.

### State on 2026-12-22

**Working:** all 12 IGs.

These errors had stopped the builds. They are fixed in `main`:

| IG | Error in the log | Fix |
|---|---|---|
| `base`, `lab`, `lifestyle`, `vitalsigns`, `breast`, `cervical`, `colorectal`, `cvd`, `lung`, `prostate` | `Failed to load lt.hl7.fhir...` The versions were never published | Changed all LT dependencies to `current` |
| `breast`, `prostate` | `symbolic link to somewhere outside it: .cursor/rules` | Removed the link from Git |
| `breast`, `cervical`, `prostate` | `Composition.section.code has minimum cardinality 1` | Added the section codes to the example Compositions |
| `cvd` | `descriptions contain raw html` | Removed the angle brackets from a ConceptMap description |
| `espbi` | No log: the build ended without any result, most likely because it needed more than the 30 GB of memory that the server allows | Turned off the Lithuanian pages, which had no translations |

`espbi` is still close to the server's limit, and its build takes about 25 minutes. If it is `MISSING` again after an hour, it has probably grown too large. Leave out more page types or split the IG. Restarting it doesn't help.

**To keep the builds working:**

- Keep LT dependencies on `current` in `main`. Use a fixed version only if it is already published.
- Before a release, change `current` to published versions, as described in [HOWTO.md](HOWTO.md#2-prepare-the-ig). The publisher rejects `current`.
- Merge changes that depend on each other one stage at a time, and wait until each stage is `OK`. Merging to `main` starts a build at once.
- Don't start a build again while it is running. That can cancel it and start from the beginning.
- Run the script with `all` at least every 90 days, or the builds are deleted again.
