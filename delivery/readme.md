# delivery

What phones download, as static files on S3 behind CloudFront (otium ADR §26), in OpenTofu:

- the F-Droid repo at https://fdroid.otium.run/repo (`main.tf`). The tower signs it and uploads it; the signing key
  never leaves the tower.
- phone updates at https://ota.otium.run (`ota.tf`), where Lineage's Updater asks for
  `/api/v2/devices/<device>/builds`. The rom signs them on the tower; `publish_ota.py` uploads one named zip by hand.

```mermaid
flowchart LR
    subgraph tower
        inbox
        fdroid_publish
        zips["/srv/rom/zips"]
        publish_ota["publish_ota.py ZIP"]
    end

    fdroid_s3["s3: otium-fdroid"]
    ota_s3["s3: otium-ota"]

    inbox -- new APKs --> fdroid_publish
    fdroid_publish -- APKs, then the index, then entry.jar --> fdroid_s3
    zips -- a build that passed its tests, named by hand --> publish_ota
    publish_ota -- the zip, then the list, then deletes --> ota_s3
    phones -- fdroid.otium.run, ota.otium.run --> cloudfront
    cloudfront -- every request --> fdroid_s3
    cloudfront -- every request --> ota_s3
```

CloudFront doesn't cache: CI reuses APK names, so a cached APK could miss the hash in a newer index, and a phone
must see a new builds list at once.

## Phone updates

Only a build that passed its tests goes out, one at a time and to every phone at once. The bucket holds, per device:

| key | what |
|---|---|
| `api/v2/devices/<device>/builds` | the builds list: the newest build and the one before it, newest first |
| `files/<device>/<build time>/<zip>` | each listed zip; the build time keeps a same-day rebuild from replacing one |

The list is what Lineage 24's Updater parses (`NetworkUpdate.kt`). It drops a build, with no word to the user, when
`files[].filename` is missing (the whole list fails), when `os_sdk_level` is missing (it counts as 0), or when `type`
isn't the phone's `ro.lineage.releasetype`. It skips fields it doesn't know, like our `rollback`. `datetime` is the
build's `ro.build.date.utc`. The Updater asks for the list without following redirects and gives up after 10 s; it
resumes a zip with `Range: bytes=N-`, and an A/B phone streams it with the ranges in `ota_property_files`.

```mermaid
sequenceDiagram
    participant publish_ota
    participant s3
    participant phone
    publish_ota ->> s3: the current list
    publish_ota ->> publish_ota: refuse a zip of another device, type, or not newer than the list
    publish_ota ->> publish_ota: refuse a zip that changes Google's rollback version, or doesn't show it
    publish_ota ->> s3: the zip
    publish_ota ->> s3: the list: the new build and the one before
    publish_ota ->> s3: delete the zips the list no longer names
    phone ->> s3: GET the list, then the zip, only if newer than its build
```

> the one before stays listed: the Updater deletes a half-done download of any build the list stops naming

Google's boot parts carry a rollback version. A phone that starts a higher one takes it over into its fuses and never
starts a lower one again. An update only writes the slot that isn't running, so a higher version kills the other slot,
and a lower one the slot it's written to. `rollback` in the list holds the version of each part, and the next build
has to have the same; a device's first build is compared with `FIRST_ROLLBACK`.

## Run

```sh
tofu init && tofu apply                                  # with AWS account 878287304298's credentials
./check.py                                               # the store phones get now
./check.py "$(tofu output -raw edge)"                    # CloudFront itself, whatever DNS says
./check_ota.py                                           # the updates phones get now; downloads every listed zip
./check_ota.py "$(tofu output -raw ota_edge)"            # CloudFront itself, whatever DNS says
python3 -m unittest discover -s .                        # publish_ota.py's contract
```

Publish a build on the tower, from a platform checkout's `delivery/`:

```sh
sudo sh -c 'set -a && . /etc/ota.env && exec nix shell nixpkgs#python3 nixpkgs#s3cmd --command \
  ./publish_ota.py /srv/rom/zips/shiba/lineage-24.0-YYYYMMDD-UNOFFICIAL-shiba.zip'
./check_ota.py
```

State is in the versioned bucket `otium-tofu-state`, made by hand since it holds this config's own state.

The tower uploads the store as the IAM user `otium-fdroid-publisher`, which can only write `repo/` in its bucket, and
updates as `otium-ota-publisher`, which can only write its own. Make each key with `aws iam create-access-key` and put
it in `/etc/fdroid.env` or `/etc/ota.env` on the tower (names in `../template-secrets.env`).

## DNS

At Namecheap. `fdroid` and `ota` are CNAMEs to their edges (`tofu output -raw edge`, `ota_edge`), and each
`_….fdroid` or `_….ota` CNAME renews its certificate (`validation_record`, `ota_validation_record`), so keep all four.
Namecheap's `setHosts` replaces every record on the domain: read them all with `getHosts` and send them all back,
with `EmailType`.

The first apply waits for the certificate, and the distribution waits for the apply, so `ota` comes in two steps:
`tofu apply -target=aws_acm_certificate.ota`, enter `tofu output ota_validation_record` as a CNAME, then
`tofu apply` and enter `ota` as a CNAME to `tofu output -raw ota_edge`.

To go back to the tower while it still runs Caddy, point `fdroid` at `A 173.211.12.43`.
