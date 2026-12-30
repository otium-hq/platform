# Kromite in our store

Kromite (askanen/kromite on GitHub) is the phone's browser and has no F-Droid repo of its own, so our store carries
its arm64 APK (package org.askanen.kromite) under one name, `org.askanen.kromite.apk`. A browser's updates are
security updates: a new release should reach phones within a day.

```mermaid
flowchart LR
  gh[GitHub release] -- "hourly CI job on the tower" --> check{sha256 in SHA256SUMS,<br/>pinned signer,<br/>package, versionCode}
  check -- higher --> inbox[/srv/fdroid/inbox] --> publish[publish.sh] --> s3[S3 + CloudFront<br/>fdroid.otium.run] --> phones
  s3 -- "public index lists it" --> tag[tag kept, green]
  s3 -- "not listed in 10 min" --> red
  check -- same --> green[stops green]
  check -- refused --> red[red pipeline, GitLab mail]
```

## What's there

- From Dec 7 to Dec 23 there were 9 releases, on 7 different days. arm64_ChromePublic.apk is 337–369 MB, and every
  release has a SHA256SUMS. The README publishes no signing fingerprint.
- publish.sh puts the repo on S3, and CloudFront serves it with caching off, so a new index is live at once. Runners
  are shell executors on the tower, and the inbox is theirs.
- fdroidserver's `archive_older` is 0, so the repo keeps whatever files it holds. Every app keeps one version because
  each new build reuses its file name, and Kromite does the same.

Its 512 px store icon (`metadata/org.askanen.kromite/en-US/icon.png`) is Kromite's own `docs/images/kromite_icon.png`,
scaled up from 256 px; the APK's own icons stop at 192 px.

## Picking up a release

An hourly scheduled pipeline in platform runs `host/fdroid/kromite.sh` on the tower, because a refused release must
turn something red that a person sees.

1. Read GitHub's `releases/latest` (it leaves out prereleases): one call an hour of the 60 GitHub allows.
2. If that tag is the one the public store last listed (`~/.local/state/kromite/tag`, the runner's), stop green
   without downloading.
3. Download arm64_ChromePublic.apk and SHA256SUMS into a new folder beside it.
4. The APK's sha256 must match its line in SHA256SUMS. That only proves the download is intact, since both files sit
   in the same release.
5. `apksigner verify --print-certs` must show a valid signature whose signer's SHA-256 equals the pin in kromite.sh.
   This is the real check: someone who takes over the GitHub account can swap both files, but can't sign with
   askanen's key.
6. The package must be org.askanen.kromite (`aapt2 dump badging`). Its versionCode is compared with what the
   public index (`fdroid.otium.run/repo/index-v2.json`) lists for the package, which is what phones see:
   - the same: stop green and keep the tag (after a restore without the tag file, say);
   - lower: refused, because Android won't update to it;
   - higher: it goes on.
7. Move it into the inbox as `org.askanen.kromite.apk`, under a name publish ignores until it's whole; publish.sh
   does the index and the upload. `--check` does every check and stops before this step.
8. Wait up to 10 minutes for the public index to list the new versionCode, as every app's CI job does, and only then
   keep the tag. If it isn't listed by then (an upload that keeps failing, or an APK publish.sh refused), the
   pipeline goes red and the next hour downloads it and tries again.

If any check fails, nothing reaches the store and the pipeline goes red. If askanen ever changes keys for a real
reason, a person checks it and changes the pin.

The pin is the one signer of three APKs: arm64 of 159.0.8154.115 (Dec 23) and 159.0.8154.59 (Dec 7), and the x64 APK
the ROM pins by sha256.

Tests: an APK with another signer is refused, an APK with another package is refused, a release already in the
public store stops green, and one the public store doesn't list in time turns red without keeping its tag.

## Swapping the file

publish.sh uploads the APKs first, then the index files, and entry.jar last. An upload only becomes visible on S3
once it's complete, so phones get the old APK during the new one's ~75 s upload. A new APK sits under an old index
only from the end of that upload until entry.jar, a few seconds, plus any phone that read the index before and
downloads after.

The F-Droid app sees a wrong hash and is fine again after its next index refresh. Setup has to read the index again
too before it calls a download bad, for Kromite and every other app in the store.

A failed upload can leave the new index under the old entry.jar, which phones refuse whole, so systemd runs a failed
publish again every 5 minutes until one goes through, and every boot publishes once. An APK the index leaves out, or
one with a lower versionCode than its app had, goes to `/srv/fdroid/rejected` and the APK it would replace stays.

## How fast

The tower has a new release within an hour, plus about 2 minutes to publish. On the phone, the F-Droid client checks
its repos every 4 hours on Wi-Fi and installs updates once a day on Wi-Fi when the phone is idle, without a tap, since
the ROM makes it the update owner (rom tests/test_fdroid.py). That's about a day, longer for a phone that's rarely on
Wi-Fi, which is fine at 369 MB. Those defaults were read in F-Droid's master (2.1.0-alpha1); android-engineer-1
confirms them on the version the image carries.

## Cost

CloudFront pay-as-you-go, US and Europe: the first 1 TB a month is always free, then $0.085 per GB. S3 is $0.023 per
GB a month.

- S3: one version, about 0.4 GB, about $0.01 a month.
- Per phone: at December's pace of about 12 release days a month, a phone that checks daily downloads about
  12 × 0.37 GB ≈ 4.4 GB a month.
- That's free up to about 225 phones, sharing the 1 TB with the rest of the store. Beyond that it's about $0.37 per
  phone a month. Past about 265 phones, CloudFront's $15 Pro flat-rate plan (50 TB) costs less.
- No new AWS resource: the same bucket, distribution and publisher user.
