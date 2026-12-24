#!/usr/bin/env bash
# Pullfrog pre-push hook for rewse/teslamate: the lint and spell checks that
# CI runs. pullfrog.yml sets up Nix for them. The tests need the PostgreSQL
# and MQTT services of the devenv shell, so they run only in CI.
set -euo pipefail

nix run .#lint -- --ci
# --isolated keeps typos from reading other configuration files, so it
# matches the spell_check job, which reads only .typos.toml.
nix run nixpkgs#typos -- --isolated --config .typos.toml
