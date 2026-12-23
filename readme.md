# Platform

![](https://img.shields.io/gitlab/pipeline-status/otium-hq/platform?branch=main&logo=gitlab)

> What OTIUM runs to build and deliver the product: the CI runner, the F-Droid repo, the update server, the order station that flashes and pairs each home's devices, and the nightly end-to-end run of a test home (`e2e/`). The product every home runs is [homecloud](https://gitlab.com/otium-hq/homecloud).

## Diagrams

### Components

```plantuml
cloud gitlab
rectangle "platform host" as host #line.dashed {
    rectangle gitlab_runner
    rectangle caddy
    rectangle fdroid_publish
    rectangle update_server
}
storage "s3 + cloudfront" as delivery
rectangle order_station #line.dashed
collections phones
collections home_servers

gitlab -- gitlab_runner: jobs
gitlab_runner -- fdroid_publish: APKs into the inbox
fdroid_publish -- delivery: the signed repo
gitlab_runner -- update_server: signed releases
phones -u- delivery: fdroid.otium.run
caddy -- update_server: ota.otium.run
phones -u- caddy: https
home_servers -u- caddy: https
order_station -u- gitlab: release artifacts
```

> update_server: phone OTAs and homecloud releases, staged 1% → 10% → 50% → 100%, halted by a failed result; the latest ROM per device, and the device list the website's downloads page reads

### Order: flash and pair

```plantuml
participant order_station
participant router
participant home_server
participant phone
participant dgx_spark

order_station -> router: apply homecloud's router/ with the home's values
order_station -> home_server: write the homecloud image + the home's values to its drive
order_station -> phone: flash the signed ROM + the pairing (domain, enrol token), relock the bootloader
opt DGX Spark
    order_station -> dgx_spark: NVIDIA's setup, the model runner, the home's values
end
order_station -> order_station: box and ship
```

Delivery is in [`delivery/`](delivery/readme.md).

## Run

```sh
ansible-galaxy collection install -r requirements.yml
ansible-playbook -i inventory.ini main.yml
```

`inventory.ini` is gitignored: copy `sample.inventory.ini`. Secrets come from the environment; their names are in `template-secrets.env`. Settings and pinned versions are in `cfg.yml`.
