# Vendored wx-cli

`vendor/wx-cli/<version>/wx-cli` contains the fixed macOS release binary used by
the App packaging scripts. The current version is pinned by
`backend/version.json` and distributed under
`third_party/pandorafuture-wx-cli/LICENSE`.

`prepare_backend.sh` copies this binary into the App resources and verifies the
SHA-256 recorded in `backend/version.json`. Do not modify the vendored binary
without updating the pinned version and digest.
