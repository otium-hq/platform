# delivery

What phones download, as static files on S3 behind CloudFront (otium ADR §26), in OpenTofu. Today that's the
F-Droid repo at https://fdroid.otium.run/repo. The tower signs it and uploads it; the signing key never leaves the tower.

```plantuml
rectangle tower {
    folder inbox
    rectangle fdroid_publish
}
storage "s3: otium-fdroid" as s3
cloud cloudfront
collections phones

inbox -> fdroid_publish: new APKs
fdroid_publish -> s3: APKs, then the index, then entry.jar
s3 <- cloudfront: every request
cloudfront <- phones: fdroid.otium.run
```

CloudFront doesn't cache: CI reuses APK names, so a cached APK could miss the hash in a newer index.

## Run

```sh
tofu init && tofu apply                                  # with AWS account 878287304298's credentials
./check.py                                               # what phones get now
./check.py "$(tofu output -raw edge)"                    # CloudFront itself, whatever DNS says
```

State is in the versioned bucket `otium-tofu-state`, made by hand since it holds this config's own state.

The tower uploads as the IAM user `otium-fdroid-publisher`, which can only write `repo/` in the bucket. Make its key
with `aws iam create-access-key` and put it in `~/.secrets.env` (names in `../template-secrets.env`).

## DNS

At Namecheap. `fdroid` is a CNAME to the edge, and the `_….fdroid` CNAME renews the certificate, so keep both.
Namecheap's `setHosts` replaces every record on the domain: read them all with `getHosts` and send them all back,
with `EmailType`.

To go back to the tower while it still runs Caddy, point `fdroid` at `A 173.211.12.43`.
