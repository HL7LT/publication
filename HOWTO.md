# HOW-TO: publish an IG release

Short checklist for releasing one HL7 Lithuania IG to [hl7.lt/fhir](https://hl7.lt/fhir). It applies [How to Publish a FHIR Implementation Guide](https://github.com/ElliotSilver/how-to-publish) to this workspace. [README.md](README.md) has the details and troubleshooting.

`{ig}` is the publication suffix (`base`, `lab`, `cvd`, ...). The source directory is `ig-lt-{ig}`, except `eu`, which is `ig-eu-ehds`. Checked against IG Publisher 3.0.11.

## 1. Check the workspace

`_publish.sh` uses the fixed path `/Users/igor/source/hl7lt`. These must exist there:

| Item | Get it with (from the workspace root) |
|---|---|
| `publisher.jar` | `curl -L https://github.com/HL7/fhir-ig-publisher/releases/latest/download/publisher.jar -o publisher.jar` |
| `ig-history/` | `git clone https://github.com/HL7/fhir-ig-history-template.git ig-history` |
| `ig-registry/` | `git clone git@github.com:HL7LT/ig-registry.git` (our fork; work on a branch) |

The one-time site setup from the upstream guide (`publish-setup.json`, feeds, `package-registry.json`, templates) is already done in `docs/` and `templates/`.

## 2. Prepare the IG

Work on a release branch in the IG repository.

1. In `sushi-config.yaml`, set `version`, `status` and `releaseLabel`.
2. Pin every dependency to a published version. The publisher rejects `current` and `dev`. Publish LT dependencies first: `eu`, `base`, then `lifestyle`, `lab` and `vitalsigns`, then the IGs that use them.
3. Create or update `publication-request.json` in the IG root, starting from [the template](publication-request-template.json):
   - `package-id` and `version` match `sushi-config.yaml`.
   - `path` is `https://hl7.lt/fhir/{ig}/{version}`. A version that is already published is rejected.
   - `mode` is `milestone` for a new current release, or `working` to publish without making it current.
   - `desc` says what changed.
   - First release only: `"first": true`, `title`, `category`, `introduction`, `ci-build`, `registry-description`, `registry-country` and `registry-authority`. In `introduction`, write `'` as `&apos;` and `"` as `&quot;`.
4. Do a clean build, then fix the errors in `output/qa.html`. Keep `output/`, because the publisher reads it.

   ```bash
   rm -rf fsh-generated input-cache output temp template ~/.fhir/packages
   ./_genonce.sh
   ```

5. Commit the result.

## 3. Publish to `docs/`

Start with a clean `git status` in this repository, then run the wrapper for your IG:

```bash
./_publish_{ig}.sh
```

The publisher writes the release to `docs/{ig}/{version}/` and updates the current copy in `docs/{ig}/`, the feeds and `ig-registry/fhir-ig-list.json`. The script then creates the root redirects and the `en`/`lt` landing pages. If publishing fails, the script stops with an error before it touches those pages.

## 4. Review

```bash
jekyll serve -s docs
```

At <http://127.0.0.1:4000>, check that:

- `/{ig}/{version}/` opens in English and Lithuanian, and its banner names the right version.
- `/{ig}/history.html` lists the new version and all earlier ones.
- `docs/package-feed.xml` and `docs/publication-feed.xml` contain the new version.

For a first release, also add the IG to `docs/index.html`.

## 5. Go live

1. Commit `docs/` and push to `main`. GitHub Pages deploys in 2-5 minutes.
2. Check the package. Expect HTTP 200:

   ```bash
   curl -I https://hl7.lt/fhir/{ig}/{version}/package.tgz
   ```

3. In `ig-registry/`, review the change to `fhir-ig-list.json`, replace any `"??"` values, push the branch and open a pull request to [FHIR/ig-registry](https://github.com/FHIR/ig-registry).

## 6. Close the release

1. In the IG repository, tag the published commit (`git tag v{version}`) and push the tag.
2. For the next cycle, raise `version`, set `releaseLabel: ci-build`, and return dependencies to `current` if needed.
3. In `publication-request.json`, remove the first-release fields and update `version`, `path` and `desc`.

## Differences from the upstream guide

| Upstream | Here |
|---|---|
| `webroot/` | `docs/`, served by GitHub Pages |
| Run `publisher.jar -go-publish` by hand | `_publish_{ig}.sh` calls `_publish.sh` with the right paths |
| Layout rule `{3}` | `{4}`, because our package ids have four parts (`lt.hl7.fhir.{ig}`) |
| IG root is the full copy of the current release | Same copy, but `_ensure_ig_root.sh` replaces its `index.html` and `en`/`lt` landing pages with redirects to the version folder, and regenerates `history.html` |
| `technical-correction` mode | Not available yet: `templates/tech-correction.template.html` is missing. It also needs a new version number |

## Known issue: canonical URLs return 404

As of 2026-12-21, canonical URLs such as `https://hl7.lt/fhir/base/StructureDefinition/care-plan-lt` don't open. Package downloads and the HTML pages work.

`docs/publish-setup.json` has `"server": "nginx"`, which generates `index.php` redirects. hl7.lt is an nginx proxy in front of GitHub Pages, and neither runs PHP. There are two ways to fix it: use `"server": "cloud"`, which the upstream guide recommends for GitHub Pages, or add redirect rules to the nginx proxy.
