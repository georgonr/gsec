# gsec 26.11.1 (D94) — Element remnants in web + desktop

User-visible "Element" / "Element X" / Element logo, before → after. Line numbers are after the change.
Kept on purpose: licence / "based on Element" texts (About, package description), copyright headers, code
comments, identifiers (`ElementCall`, `mx_PersistedElement_*`), developer-only labs / devtools strings (hidden with
`show_labs_settings: false`: `devtools|elementCallUrl`, `devtools|elementCallMockComponent`,
`labs|feature_element_call_react`, `labs|feature_matrixrtc_slots*`, `labs|sliding_sync_description`), upstream
`SdkConfig.DEFAULTS.brand = "Element"` (gsec config.json always sets `brand: "gsec"`; changing the default would
churn ~20 upstream snapshots) and translations in other languages (since b4 gSec builds and ships English only).

## Web (apps/web)

| file:line | before | after |
|---|---|---|
| src/async-components/structures/ErrorView.tsx:35-36 | `themes/element/img/logos/element-app-logo.png`, alt "Element" | `themes/element/img/gsec/gsec-logo.svg`, alt "gsec" |
| src/async-components/structures/ErrorView.tsx:122 | brand fallback "Element" | "gsec" |
| src/components/views/auth/AuthHeaderLogo.tsx:16-17 | fallback `logos/element-logo.svg` | `gsec/gsec-wordmark.svg` |
| src/components/views/auth/AuthHeaderLogo.tsx:21 | alt "Element" | alt = configured brand |
| src/components/structures/HomePage.tsx:103 | fallback `logos/element-logo.svg` | `gsec/gsec-wordmark.svg` |
| src/models/Call.ts:952 | call widget name "Element Call" | `element_call.brand` from config ("gsec call"), else "gsec" |
| src/components/structures/auth/Registration.tsx:160 | device name "Element login check" | "gsec login check" |
| i18n `voip\|element_call` (en_EN.json:4049; useRoomCall.ts:63) | "Element Call" | "gsec call" |
| i18n `console_dev_note` (en_EN.json:653) | "…Element is open-source… github.com/vector-im/element-web…" | "…gsec is open source, see https://github.com/georgonr/gsec-server" |
| i18n `error\|invalid_json` (en_EN.json:1136) | "Your Element configuration contains invalid JSON…" | "Your gsec configuration contains invalid JSON…" |
| i18n `error\|misconfigured` (en_EN.json:1140) | "Your Element is misconfigured" | "gsec is misconfigured" |
| i18n `encryption\|verification\|gsec_open_app_now` (en_EN.json:1060) | "Open gsec (or Element) on your other device…" | "Open gsec on your other device…" |
| i18n `settings\|voip\|echo_cancellation_description`, `noise_suppression_description` (en_EN.json:3110, 3118) | "…This setting also applies to Element Call." | sentence removed |
| i18n `labs\|element_call_video_rooms` (en_EN.json:1539) | "Element Call video rooms" | "gsec call video rooms" |
| src/vector/mobile_guide/index.html:8 | title "Element Mobile Guide" | "gsec" |
| src/vector/mobile_guide/index.html:10 | App Store smart banner of Element X (id1631335820) | removed |
| src/vector/mobile_guide/index.html:22 | `assets/element-logo.svg` alt "Element Logo" | `assets/gsec-logo.svg` (new) alt "gsec" |
| src/vector/mobile_guide/index.html:25, 44 | "Join Element." / "Download Element" | "Join gsec." / "Download gsec" |
| src/vector/mobile_guide/index.html:47, 60, 76 | Element X App Store / Google Play / F-Droid links | https://app.geopot.eu/download/ |
| src/vector/mobile_guide/mobile-apps.ts:31-40, 75 | default variant Element X; "Join … on Element" | new `gsec` variant (default): name "gsec", download page links, no Element sign-in deep link (step 2 hidden); "Join … on gsec" |
| src/vector/mobile_guide/index.ts:26 | "Error loading Element" | "Error loading gsec" |

Already gsec before this change (checked): index.html title / app name, manifest.json, favicon + vector-icons,
incompatible-browser.html and unable-to-load.html logos, auth footer links (config), call brand "gsec call"
(config), notification titles (room / sender names, test notification "gsec").

## Desktop (apps/desktop)

| file:line | before | after |
|---|---|---|
| src/config.ts:36-38 | defaults brand "Element", help element.io, web app.element.io (also in the "Your Element is misconfigured" dialog) | brand "gsec", help github.com/georgonr/gsec-server, web app.geopot.eu |
| electron-builder.ts:180-194 (mac.extendInfo) | no NSCameraUsageDescription / NSMicrophoneUsageDescription (macOS permission dialog without a gsec text) | English gsec texts for camera, microphone and location (NSLocationUsageDescription, NSLocationWhenInUseUsageDescription) |
| build/entitlements.mac.plist:27-29 | — | `com.apple.security.personal-information.location` (D97, hardened runtime) |

Already gsec: productName / window title / tray "gsec", app icon (build/icon.icns from gsec logo), URL schemes,
desktop i18n strings (no "Element" in en_EN).
