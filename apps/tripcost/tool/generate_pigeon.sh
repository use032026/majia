#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
fvm dart run pigeon --input pigeons/platform_apis.dart
fvm dart format lib/core/platform/generated/platform_apis.g.dart
