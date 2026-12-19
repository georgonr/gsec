# gSec

Source code of **gSec Secure Chat**: end-to-end encrypted messaging and calls on the open
[Matrix](https://matrix.org) protocol, run on our own servers in the EU at [geopot.eu](https://geopot.eu).

This repository is a source snapshot without history. It contains the gSec clients and the server stack:

| Folder | What it is | Based on |
|---|---|---|
| [`android/`](android) | gSec for Android | [Element X Android](https://github.com/element-hq/element-x-android) |
| [`ios/`](ios) | gSec for iPhone | [Element X iOS](https://github.com/element-hq/element-x-ios) |
| [`web/`](web) | gSec for the web and desktop (Windows, macOS, Linux) | [Element Web / Desktop](https://github.com/element-hq/element-web) |
| [`server/`](server) | Server stack: Synapse, Matrix Authentication Service, LiveKit calls, push gateway, web pages and deployment scripts | [Synapse](https://github.com/element-hq/synapse), [MAS](https://github.com/element-hq/matrix-authentication-service) and others |

## Features on top of the upstream clients

- Accounts on geopot.eu with username and password; no phone number needed.
- End-to-end encrypted messages, files, voice and video calls (calls are relayed through the server).
- Notifications without Google services (UnifiedPush) next to Firebase Cloud Messaging and APNs.
- Short LoRa text messages through a gSecCore radio module (MeshCore protocol) paired over Bluetooth.
- Communities, channels, folders, contact names, checklists, round video messages and other additions.

## What the server can and cannot see

End-to-end encryption protects content, not metadata. The server cannot read messages, files or calls. It does see
who communicates with whom and when, IP addresses of connected devices, account and group names and member lists.

## Building

Each folder keeps the build instructions of its upstream project (see `android/README.md`, `ios/README.md`,
`web/README.md`, `server/README.md`). Notes:

- No signing keys, keystores, Firebase configuration (`google-services.json`), `.env` files or other secrets are
  included. Android debug builds need your own `android/app/signature/debug.keystore`
  (`keytool -genkeypair -keystore debug.keystore -alias androiddebugkey -storepass android -keypass android
  -dname "CN=Android Debug,O=Android,C=US" -keyalg RSA -validity 10000`).
- Some protocol identifiers (Matrix event types, the identifiers of existing app installs, LoRa storage names
  of older installs, server API paths and internal database and service names) keep their earlier values, so that
  clients and servers that are already deployed keep working together.
- Android builds in two editions from one code base: `GSEC_EDITION=play` (Firebase push only, no LoRa or UnifiedPush)
  and `GSEC_EDITION=full` (everything, for direct download). The full edition always has the higher version code.
- The Android client downloads a patched `matrix-rust-sdk` build; see `android/libraries/rustsdk/`.
- Reference images for screenshot and snapshot tests, and a few test media files, are stored with Git LFS upstream
  and are not included here; those tests need the upstream images.

## Licence

gSec is free software under the **GNU Affero General Public License v3.0** ([LICENSE](LICENSE)). Each folder keeps the
licence files and file headers of its upstream project unchanged (for example `android/LICENSE`, `web/LICENSE-AGPL-3.0`);
upstream projects are © New Vector Ltd / Element Creations Ltd and their contributors.
Photo credits for the website are in [`server/www/assets/img/CREDITS.md`](server/www/assets/img/CREDITS.md).

Google, Android and Google Play are trademarks of Google LLC. Apple, iPhone and App Store are trademarks of Apple Inc.

## Contact

[info@geopot.eu](mailto:info@geopot.eu) · [geopot.eu](https://geopot.eu)
