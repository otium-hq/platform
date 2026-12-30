# Kromite in our store

Design, not built. Kromite (askanen/kromite on GitHub) is the phone's browser and has no F-Droid repo of its own, so
our store carries its arm64 APK (package org.askanen.kromite). A browser's updates are security updates: a new
release should reach phones within a day.

```mermaid
flowchart LR
  gh[GitHub release] -- "hourly CI job on the tower" --> check{sha256 in SHA256SUMS,<br/>pinned signer,<br/>package, higher versionCode}
  check -- ok --> inbox[/srv/fdroid/inbox] --> publish[publish.sh] --> s3[S3 + CloudFront<br/>fdroid.otium.run] --> phones
  check -- refused --> red[red pipeline, GitLab mail]
```

## What's there

- From Dec 7 to Dec 23 there were 9 releases, on 7 different days. arm64_ChromePublic.apk is 337–369 MB, and every
  release has a SHA256SUMS. The README publishes no signing fingerprint.
- publish.sh puts the repo on S3, and CloudFront serves it with caching off, so a new index is live at once. Runners
  are shell executors on the tower, and the inbox is theirs.

## Picking up a release

I recommend an hourly scheduled pipeline in platform that runs `host/fdroid/kromite.sh` on the tower, because a
refused release must turn something red that a person sees. The alternative, a systemd timer in host/, holds no
runner slot, but its failures only reach the journal unless we add an alert.

1. Read GitHub's `releases/latest` (it leaves out prereleases): one call an hour of the 60 GitHub allows.
2. If that tag's APK is already in the repo, stop green.
3. Download arm64_ChromePublic.apk and SHA256SUMS into a new folder, over the tower's own line (about 75 s).
4. The APK's sha256 must match its line in SHA256SUMS. That only proves the download is intact, since both files sit
   in the same release.
5. `apksigner verify --print-certs` must show a valid signature whose signer's SHA-256 equals the pin in host/. This
   is the real check: someone who takes over the GitHub account can swap both files, but can't sign with askanen's key.
6. The package must be org.askanen.kromite, with a versionCode higher than the newest in the repo (`aapt2 dump
   badging`), because Android won't update to an equal or lower one.
7. Move the APK into the inbox; publish.sh does the index and the upload. The first time only, the script stops
   before this step and the architect gives the go-ahead.

If any check fails, nothing reaches the store and the pipeline goes red. If askanen ever changes keys for a real
reason, a person checks it and changes the pin.

The pin is set once at the first pick-up, after the newest arm64 APK, an older release's arm64 APK, and the x64 APK
the ROM already pins by sha256 all show the same signer.

Tests: an APK with another signer is refused, an APK with another package is refused, and a version already in the
repo stops green.

## How fast

The tower has a new release within an hour, plus about 2 minutes to publish. On the phone, the F-Droid client checks
its repos every 4 hours on Wi-Fi and installs updates once a day on Wi-Fi when the phone is idle, without a tap, since
the ROM makes it the update owner (rom tests/test_fdroid.py). That's about a day, longer for a phone that's rarely on
Wi-Fi, which is fine at 369 MB. Those defaults were read in F-Droid's master (2.1.0-alpha1); android-engineer-1
confirms them on the version the image carries.

## Versions kept

Three, set as `ArchivePolicy: 3` in metadata/org.askanen.kromite.yml. The two older ones cover a phone that read the
index just before a new release. fdroidserver moves anything older to archive/, which publish.sh doesn't upload; a
tmpfiles rule removes files there after 7 days, so the tower keeps about 1.1 GB plus one week of archive.

## Cost

CloudFront pay-as-you-go, US and Europe: the first 1 TB a month is always free, then $0.085 per GB. S3 is $0.023 per
GB a month.

- S3: 3 × 0.37 GB ≈ 1.1 GB, about $0.03 a month in total.
- Per phone: at December's pace of about 12 release days a month, a phone that checks daily downloads about
  12 × 0.37 GB ≈ 4.4 GB a month.
- That's free up to about 225 phones, sharing the 1 TB with the rest of the store. Beyond that it's about $0.38 per
  phone a month. Past about 265 phones, CloudFront's $15 Pro flat-rate plan (50 TB) costs less.
- No new AWS resource: the same bucket, distribution and publisher user.
