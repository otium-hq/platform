# Platform

![](https://img.shields.io/gitlab/pipeline-status/otium-hq/platform?branch=main&logo=gitlab)

> What OTIUM runs to build and deliver the product: the CI runner, the F-Droid repo, the update server, the order station that flashes and pairs each home's devices, and the nightly end-to-end run of a test home (`e2e/`). The product every home runs is [homecloud](https://gitlab.com/otium-hq/homecloud).

## Diagrams

### Components

```mermaid
flowchart TD
    subgraph host ["platform host"]
        gitlab_runner
        fdroid_publish
        publish_ota
        update_server
        caddy
    end

    delivery["s3 + cloudfront"]

    gitlab -- release artifacts --> order_station
    gitlab -- jobs --> gitlab_runner
    gitlab_runner -- APKs into the inbox --> fdroid_publish
    gitlab_runner -- signed releases --> update_server
    fdroid_publish -- the signed repo --> delivery
    publish_ota -- one named phone build --> delivery
    update_server -- homecloud releases --> caddy

    delivery -- fdroid.otium.run, ota.otium.run --> phones
    caddy -- https --> home_servers
```

> update_server: homecloud releases, staged 1% → 10% → 50% → 100%, halted by a failed result; the latest ROM per device, and the device list the website's downloads page reads
>
> publish_ota: a phone build that passed its tests goes out by hand, one named build to every phone at once (`delivery/`)

### Order: flash and pair

```mermaid
sequenceDiagram
    participant order_station
    participant router
    participant home_server
    participant phone
    participant dgx_spark

    order_station ->> router: flash homecloud's router image, the same one for every home
    order_station ->> home_server: write the homecloud image + the home's values to its drive
    order_station ->> phone: flash the signed ROM + the pairing (domain, enrol token), relock the bootloader
    opt DGX Spark
        order_station ->> dgx_spark: NVIDIA's setup, the model runner, the home's values
    end
    order_station ->> order_station: box and ship
```

Delivery is in [`delivery/`](delivery/readme.md).

## Run

The tower runs NixOS from [`host/`](host/readme.md), whose readme says how to check a change and deploy it. The
F-Droid repo's script, config and icons are in `host/fdroid/`. The signing key, the repo's APKs and
`/etc/fdroid.env` come back from the backup; the env file's names are in `template-secrets.env`.
