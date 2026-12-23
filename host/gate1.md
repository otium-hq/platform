# Gate 1: every repo of cfg.nix's four runners on nixvm

Each repo's pipeline ran on nixvm's runner toolset (gitlab-ci-local), at the commit shown. A red blocks the wipe
unless it's red today too. Jobs that publish, deploy, tag, release or push weren't run: they're listed, to check
right after the install. Every repo's `git push --mirror --dry-run` to GitHub passed with the runner's key; the
repos that run only that mirror job (context-mgmt, tooling-playbooks, brand, emvpt, otium, otium-hq/website)
have no row. Archived and deletion-scheduled repos are left out.

| repo | commit | ran on nixvm | not run | result | note |
|---|---|---|---|---|---|
| engineering-with-ai/electrical-pcb | ca1efec | checks | mirror | pass | setdefault landed (2758761), real pipeline green |
| engineering-with-ai/industrial-design | 1e134f8 | checks | mirror | pass |  |
| engineering-with-ai/java-spring-jpa | e60ed27 | check | publish,mirror | pass | JAVA_HOME export dropped in the proof copy (approved, lands after the wipe) |
| engineering-with-ai/kotlin-android | 83f0d32 | check | mirror | pass |  |
| engineering-with-ai/mechanical-model | ccaa982 | checks | mirror | pass |  |
| engineering-with-ai/python-base | 79873a2 | checks | mirror | pass | lock update 835ed05: real pipeline green |
| engineering-with-ai/python-circuitpython | deac0de | checks | mirror | pass | Pi steps out of CI (owner): real pipeline green. Pi off the tailnet since ~13 Oct |
| engineering-with-ai/python-fastapi | e8078d3 | checks,verify | build,mirror | pass |  |
| engineering-with-ai/python-fastapi-tortoise | 15835cc | checks | build,mirror | pass |  |
| engineering-with-ai/python-mcp-server | bbd601a | checks | mirror | pass | lock update 1dff083 + orjson's 3 named ignores: real pipeline green |
| engineering-with-ai/python-ml-pipeline | c5e1c15 | checks | build,mirror | pass | lock update 0cff6b7 + pillow's named ignore: real pipeline green |
| engineering-with-ai/python-pydantic-ai | ff8b9d0 | checks | mirror | pass | reads sibling ../python-mcp-server (runbook runs mcp-server first; fix later) |
| engineering-with-ai/rust-base | 368175e | check | mirror | pass | lock update a338ee2: real pipeline green |
| engineering-with-ai/rust-embassy | 88f59ee | check | mirror | pass | lock update 3f98b24: real pipeline green, board steps included. Needs nightly rust-src (runbook). Board steps removed in the proof copy |
| engineering-with-ai/typescript-base | 4ea8dec | check | mirror | pass |  |
| engineering-with-ai/typescript-nestjs-typeorm | 4856226 | check | publish,mirror | pass |  |
| engineering-with-ai/typescript-react-mobile | 6bffc4b | check | deploy,mirror | pass | AVD made by hand, as today (runbook). Its deploy job (no only:, runs on every push) copies into /home/admin/fdroid, the old unserved fsenergy repo: not in the backup and no fdroid on the new runner, so red after the wipe; owner asked to drop it |
| engineering-with-ai/typescript-react-web | 7037008 | check | publish,mirror | pass | Playwright --with-deps dropped in the proof copy (approved, lands after the wipe) |
| otium-hq/agents | 73e8299 | checks | mirror | pass |  |
| otium-hq/desktop-tiles | c030831 | checks | mirror | pass |  |
| otium-hq/dotfiles | bca0dcb | checks | release,mirror | pass |  |
| otium-hq/epub-audiobook | d9e540a | checks | build-image,mirror | pass |  |
| otium-hq/model-router | 7e8a1e8 | checks | mirror | pass |  |
| otium-hq/ntfy-android | c123b2f | build | publish,mirror | pass |  |
| otium-hq/openclaw-android | 15f5bb6 | node-sudo,settings,build | publish,mirror | pass |  |
| otium-hq/openclaw-designer | a52c701 | checks | release,mirror | pass | caused by the move (/bin/bash in its test PATH): fixed a52c701 |
| otium-hq/pay-client | 248df06 | check | publish,mirror | pass | needs its submodule and a real pipeline number (gitlab-ci-local numbers pipelines 0) |
| otium-hq/pay-server | 834be02 | checks | build,mirror | pass |  |
| otium-hq/platform | b1e6378 | check | mirror | pass |  |
| otium-hq/rom | 19b7928 | checks | kernel,node,rom,boot-test,e2e-push,keys,devices,release,mirror | pass | caused by the move (#!/bin/bash hooks): fixed 19b7928. Build-host jobs not run (in docker, unaffected) |
| otium-hq/setup | 1b7b3df | check | publish,mirror | pass | needs a real pipeline number (gitlab-ci-local numbers pipelines 0) |
| otium-hq/tv-launcher | e4c903b | check | mirror | pass |  |
| otium-hq/watch | 76690e9 | check | mirror | pass |  |
| otium-hq/wger | 8deb8dc89 | checks | build-image,mirror | pass |  |
| arcnode-io/dlr-line-loading-sim | b7b987c | check | mirror | pass | lock update: real pipeline green. Board steps removed in the proof copy |
| arcnode-io/dlr-rtu-firmware | 899549f | checks | mirror | Pi only | lock update: every step green but the Pi ones (Pi off the tailnet since ~13 Oct), red since 4 Oct. Fix: Pi steps out of CI, as python-circuitpython |
| arcnode-io/dlr-rtu-pcb | 56f0562 | checks | mirror | pass | caused by the move (forced /usr/share/kicad): setdefault a0c8e68, real pipeline green. Reads sibling ../dlr-rtu-firmware (runbook order) |
| arcnode-io/edp-api | bf1d390 | checks | build,deploy,publish_device_api,mirror | pass | lock update: real pipeline green, build and deploy included. graphviz fixed host-side (platform 38cc71e) |
| arcnode-io/edp-interface-plates | 1187c5c | checks | deploy,mirror | pass |  |
| arcnode-io/edp-module-assemblies | c00dc5f | checks,build | deploy,mirror | pass |  |
| arcnode-io/ems-analyst | 6413f05 | checks-mcp,checks-agent,checks-server,aggregate-coverage | publish,mirror | pass | lock update: real pipeline green, publish included. testcontainers fixed host-side (overlay2, platform 30e4e5e) |
| arcnode-io/ems-analyst-model | 5e3cfa4 | checks | build,deploy,mirror | audit only | audit fails today too; lock update ready, held by the owner; its deploy job runs git pull + compose up in /home/admin on the runner host |
| arcnode-io/ems-der-control-api | 1242de3 | check | publish,mirror | pass | DOMPurify in swagger-ui suppressed by name (owner): real pipeline green, publish included |
| arcnode-io/ems-device-api | cfd77a9 | check | publish,mirror | pass |  |
| arcnode-io/ems-hmi | 5298c64 | check-web,check-mobile | build-web,publish-apk,mirror | pass | Playwright --with-deps dropped in the proof copy (approved, lands after the wipe) |
| arcnode-io/ems-industrial-fixtures | 79fabc3 | check | publish-mock-modbus-server,publish-mock-snmp-agent,publish-mock-redfish-service,publish-mock-dnp3-outstation,publish-mock-bacnet-device,mirror | audit only | audit fails today too; lock update ready, held by the owner: a push republishes its libraries |
| arcnode-io/ems-industrial-gateway | 934faa5 | check | build,mirror | audit only | audit fails today too; lock update ready, held by the owner: a push republishes its libraries |
| arcnode-io/mock-derms-dispatch-api | 731dffb | check | publish,mirror | pass | as ems-der-control-api |
| arcnode-io/platform-api | e354099 | checks,shell | build,build_telemetry_writer,build_hivemq,publish_compose,publish_iso,deploy_platform,e2e_commercial,e2e_defense,mirror | publish_iso | lock update: checks, builds and publish_compose green. publish_iso red: build.sh's Debian 13.7.0 netinst URL moved (404). Fix: Debian's archive URL, same sha256 |
| otium-hq/homecloud |  |  |  | not run | its check job (otium-hq runner) still to run on nixvm's toolset |
| arcnode-io/website |  |  | deploy | skipped | deploy only: check after the install |
| engineering-with-ai/website |  |  | deploy,mirror | skipped | deploy only: check after the install |
