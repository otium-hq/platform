# Platform

![](https://img.shields.io/gitlab/pipeline-status/otium-hq/platform?branch=main&logo=gitlab)

Ansible playbooks for what OTIUM runs once to build and deliver the product: the F-Droid repo and the ROM build host. The product that every home deploys is [homecloud](https://gitlab.com/otium-hq/homecloud).

## Run

```sh
ansible-galaxy collection install -r requirements.yml
ansible-playbook -i inventory.ini main.yml
```

`inventory.ini` is gitignored: copy `sample.inventory.ini`. Secrets come from the environment; their names are in `template-secrets.env`. Settings and pinned versions are in `cfg.yml`.
