# GitHub apps in our store

Two apps come from GitHub releases into our store: Kromite, the phone's browser, and Bitwarden, the vault's app. Our
store carries each one's APK unchanged, with its own signature, under one name, `<package>.apk`. Their updates are
security updates: a new release should reach phones within a day.

```mermaid
flowchart LR
  gh[GitHub release list] -- "hourly CI job per app, on the tower" --> pick[newest release that counts]
  pick --> check{checksum file,<br/>pinned signer,<br/>package, versionCode}
  check -- higher --> inbox[/srv/fdroid/inbox] --> publish[publish.sh] --> s3[S3 + CloudFront<br/>fdroid.otium.run] --> phones
  s3 -- "public index lists it" --> tag[tag kept, green]
  s3 -- "not listed in 10 min" --> red
  check -- same --> green[stops green]
  check -- refused --> red[red job, GitLab mail]
```

## The apps

Each app's values are in `github-apps.json`, under the name its CI job runs it by:

| App | Repo | Releases that count | APK | Checksum file | Package |
|---|---|---|---|---|---|
| kromite | askanen/kromite | every one | arm64_ChromePublic.apk, 337–369 MB | SHA256SUMS | org.askanen.kromite |
| bitwarden | bitwarden/android | tags ending in `-bwpm` | com.x8bit.bitwarden-fdroid.apk, about 95 MB | com.x8bit.bitwarden-fdroid.apk-sha256.txt | com.x8bit.bitwarden |

A new app needs an entry there, its name in the job's matrix in `.gitlab-ci.yml`, and a person who works out its
signer from several releases.

### Kromite

Kromite has no F-Droid repo of its own. From Dec 7 to Dec 23 there were 9 releases, on 7 different days, and every
release has a SHA256SUMS. The README publishes no signing fingerprint: the pin is the one signer of three APKs, arm64
of 159.0.8154.115 (Dec 23) and 159.0.8154.59 (Dec 7), and the x64 APK the ROM pins by sha256.

Its 512 px icon (`metadata/org.askanen.kromite/en-US/icon.png`) is Kromite's own `docs/images/kromite_icon.png`,
scaled up from 256 px; the APK's own icons stop at 192 px.

### Bitwarden

Bitwarden's own F-Droid repo sits on GitHub Pages, which the F-Droid client can't load until it updates its Ktor
library (KTOR-9934). With ours, a phone needs only our store, and its updates come a way we control.

- The repo releases two apps: `-bwpm` tags are the password manager, `-bwa` its authenticator. A `-bwa` release often
  comes out after its `-bwpm` one (2026.12.0: 15 s later), so GitHub's latest release can be the authenticator.
- Not every `-bwpm` release has the F-Droid APK (2026.4.1 has none), so the release that counts is the newest one
  that carries both files. The F-Droid APK is their build without Google's services.
- The checksum file is one line that names the APK by the path it was built at:
  `<sha256>  app/build/outputs/apk/fdroid/release/com.x8bit.bitwarden-fdroid.apk`.
- The pin is the one signer (CN=Bitwarden) of the F-Droid APK in 2026.10.0, 2026.11.1 and 2026.12.0. Their own
  F-Droid repo lists the same signer for all five of its versions, and its APKs are the same files as GitHub's, so a
  phone that has the app from their repo updates from ours.
- About two releases a month, from July to December 2026.

The APK's icon is an adaptive XML icon, which fdroidserver can't turn into a PNG, so the store icon
(`metadata/com.x8bit.bitwarden/en-US/icon.png`) is the 512 px one from Bitwarden's own F-Droid repo.

## Licence and source

Both apps are GPL-3.0, and GPL-3.0 asks whoever hands out the program to say where its source is. So each one's
`metadata/<package>.yml` gives its licence and source address, which phones show next to the APK. fdroid.nix links the
files into the store, and fdroidserver writes a metadata file only for an app that has none.

- Bitwarden: LICENSE.txt is GPL v3 and the repo names no later version, so it's GPL-3.0-only.
- Kromite is published under GPL v3. Bromite's patches in it are GPL v3 only, and Cromite's and Kromite's own are
  GPL-2.0-or-later, so the app as a whole is GPL-3.0-only.

## Picking up a release

The hourly scheduled pipeline in platform (variable `SCHEDULE=github-apps`) runs `host/fdroid/github-app.sh <app>` on
the tower, one job per app, because a refused release must turn something red that a person sees. A refused app
turns its own job red, and the other still runs. The jobs share a resource group, so they never overlap.

1. Read the repo's release list from GitHub's API, newest first: one call an hour per app, of the 60 GitHub allows.
   The release that counts is the newest one that isn't a prerelease, whose tag matches the app's pattern, and that
   carries both the APK and the checksum file.
2. If that tag is the one the public store last listed (`~/.local/state/<app>/tag`, the runner's), stop green
   without downloading.
3. Download the APK and the checksum file into a new folder beside it.
4. The APK's sha256 must match the line in the checksum file that names it, by file name or by a path ending in it.
   That only proves the download is intact, since both files sit in the same release.
5. `apksigner verify --print-certs` must show a valid signature whose only signer's SHA-256 equals the app's pin.
   This is the real check: someone who takes over the GitHub account can swap both files, but can't sign with the
   developer's key.
6. The package must be the app's (`aapt2 dump badging`). Its versionCode is compared with what the public index
   (`fdroid.otium.run/repo/index-v2.json`) lists for the package, which is what phones see:
   - the same: stop green and keep the tag (after a restore without the tag file, say);
   - lower: refused, because Android won't update to it;
   - higher: it goes on.
7. Move it into the inbox as `<package>.apk`, under a name publish ignores until it's whole; publish.sh does the index
   and the upload. `--check` does every check and stops before this step.
8. Wait up to 10 minutes for the public index to list the new versionCode, as every app's CI job does, and only then
   keep the tag. If it isn't listed by then (an upload that keeps failing, or an APK publish.sh refused), the job goes
   red and the next hour downloads it and tries again.

If any check fails, nothing reaches the store and the job goes red. If a developer ever changes keys for a real
reason, a person checks it and changes the pin.

Tests (`tests/github-apps.nix`): a newer `-bwa` release, a prerelease and a release without the APK are passed over
and never downloaded; another signer, another package and a lower versionCode are refused; a release already in the
public store stops green; and one the public store doesn't list in time turns red without keeping its tag.

## Swapping the file

publish.sh uploads the APKs first, then the index files, and entry.jar last. An upload only becomes visible on S3
once it's complete, so phones get the old APK during the new one's upload (about 75 s for Kromite). A new APK sits
under an old index only from the end of that upload until entry.jar, a few seconds, plus any phone that read the
index before and downloads after.

The F-Droid app sees a wrong hash and is fine again after its next index refresh. Setup has to read the index again
too before it calls a download bad, for these apps and every other app in the store.

A failed upload can leave the new index under the old entry.jar, which phones refuse whole, so systemd runs a failed
publish again every 5 minutes until one goes through, and every boot publishes once. An APK the index leaves out, or
one with a lower versionCode than its app had, goes to `/srv/fdroid/rejected` and the APK it would replace stays.

fdroidserver's `archive_older` is 0, so the repo keeps whatever files it holds. Every app keeps one version, because
each new build reuses its file name.

## How fast

The tower has a new release within an hour, plus about 2 minutes to publish. On the phone, the F-Droid client checks
its repos every 4 hours on Wi-Fi and installs updates once a day on Wi-Fi when the phone is idle, without a tap, since
the ROM makes it the update owner (rom tests/test_fdroid.py). That's about a day, longer for a phone that's rarely on
Wi-Fi, which is fine at these sizes. Those defaults were read in F-Droid's master (2.1.0-alpha1); android-engineer-1
confirms them on the version the image carries.

## Cost

CloudFront pay-as-you-go, US and Europe: the first 1 TB a month is always free, then $0.085 per GB. S3 is $0.023 per
GB a month.

- S3: one version of each, about 0.5 GB, about $0.01 a month.
- Per phone, for a phone that checks daily: Kromite at December's pace of about 12 release days a month is about
  12 × 0.37 GB ≈ 4.4 GB a month, and Bitwarden about 2 × 0.1 GB = 0.2 GB, so about 4.6 GB.
- That's free up to about 215 phones, sharing the 1 TB with the rest of the store. Beyond that it's about $0.39 per
  phone a month. Past about 255 phones, CloudFront's $15 Pro flat-rate plan (50 TB) costs less.
- No new AWS resource: the same bucket, distribution and publisher user.
