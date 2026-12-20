#!/usr/bin/env bash
# Deletes the demo's kind cluster and everything in it.
set -euo pipefail
kind delete cluster --name spiffe-demo
