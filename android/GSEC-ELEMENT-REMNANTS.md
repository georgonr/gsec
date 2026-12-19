# gsec — Element remnants (D94)

Every place where "Element", "Element X", "ElementX" or the Element logo could reach the user, found by searching
`values/` resources of all modules, all `AndroidManifest.xml` labels, string literals in Kotlin
(`"...Element..."`), and the `element*` drawables. Only English is shipped (D98, English only since b4).

Upstream strings are overridden in the **app module** (`app/src/main/res/values/gsec_overrides.xml`). App resources win over library resources at merge time, so a
Localazy sync of the libraries does not bring the wording back and the library files stay untouched.

## Changed

| Where (upstream definition) | Before → After |
|---|---|
| `features/call/impl/src/main/AndroidManifest.xml:34` label `@string/element_call` (`features/call/impl/src/main/res/values/do_not_translate.xml:9`) — call activity in recents | "Element Call" → "gsec" |
| `features/call/impl/src/main/res/values/localazy.xml:7` `screen_incoming_call_subtitle_android` | "Incoming Element Call" → "Incoming gsec call" |
| `features/call/impl/src/main/res/values/localazy.xml:6` `call_invalid_audio_device_bluetooth_devices_disabled` | "Element Call does not support using Bluetooth audio devices …" → "gsec calls do not support Bluetooth audio devices in this Android version. …" |
| `features/messages/impl/src/main/res/values/localazy.xml:114` `screen_room_timeline_legacy_call` | "… use the new Element X app." → "Unsupported call. Ask if the caller can use the gsec app." |
| `features/preferences/impl/src/main/res/values/localazy.xml:96` `screen_notification_settings_sound_element_default` | "Element Default" → "gsec (default)" |
| `features/preferences/impl/src/main/res/values/localazy.xml:97` `screen_notification_settings_sound_element_fade` | "Element Fade" → "gsec (soft)" |
| `features/preferences/impl/src/main/res/values/localazy.xml:8` `screen_advanced_settings_element_call_base_url` | "Custom Element Call base URL" → "Custom call base URL" |
| `features/preferences/impl/src/main/res/values/localazy.xml:9` `…_base_url_description` | "Set a custom base URL for Element Call." → "Set a custom base URL for calls." |
| `libraries/matrix/impl/src/main/kotlin/io/element/android/libraries/matrix/impl/auth/RustMatrixAuthenticationService.kt:160` `initialDeviceName` (password login; device list seen by the user and other clients) | "Element X Android" → "gsec Android" |
| `features/rageshake/impl/src/main/kotlin/io/element/android/features/rageshake/impl/crash/VectorUncaughtExceptionHandler.kt:42` crash report header | "ElementX" → "gsec" |

## Kept

| Where | Why |
|---|---|
| `libraries/designsystem/src/main/res/drawable*-xxhdpi/element_logo.png` (`ElementLogoAtom`, used only by `OnBoardingContent`) | unreachable: `app/src/main/res/drawable/onboarding_logo.xml` exists, so the onboarding screen shows the gsec logo (`OnBoardingLogo`) instead. |
| `features/login/impl/src/main/res/drawable-xxhdpi/element_pro_logo.png`, `element_foss_logo.png`, strings `screen_onboarding_welcome_title` ("Be in your element"), `screen_missing_key_backup_open_element_classic`, `screen_missing_key_backup_step_1` (`features/login/impl/src/main/res/values/localazy.xml:41,42,58`) | Element Classic migration flow (`LoginWithClassicView`, `MissingKeyBackupView`): reachable only when the Element Classic app (`im.vector.app`) is installed and its exported session service answers gsec — it names that third-party app. Practically unreachable; kept. |
| `screen_change_server_error_element_pro_required_*` (`features/login/impl/src/main/res/values/localazy.xml:11,12`) | unreachable: shown only when a homeserver's enterprise config sets `enforce_element_pro`; gsec servers do not. |
| `features/preferences/impl/.../developer/appsettings/AppDeveloperSettingsView.kt:138` category "Element Call" | developer options only (hidden). |
| `features/login/impl/.../classic/ElementClassicConnection.kt:314` "The homeserver is not compatible with Element X" | Element Classic flow (see above), error text of an unreachable state. |
| `app/src/main/kotlin/io/element/android/x/info/Logs.kt:25` "Element X: https://github.com/element-hq/…/commit/…" | logcat/log file only (attribution of the upstream revision). |
| `appconfig/.../LearnMoreConfig.kt:12-15` "Learn more" links to element.io/help | not "Element" text in the app, but the pages are Element-branded. **Open item for the lead**: gsec has no help pages for encryption/verification/backup yet. |
| `*PreviewParam.kt`, `*Preview*.kt` literals ("Element X", "Element") | Compose previews / screenshot tests only, not in the app. |
| Theme / class / package names (`Theme.ElementX`, `ElementXApplication`, `io.element.android.*`) | not visible (app label is the literal "gsec", D83). |
| About screen license text "modified version of Element …" | legal (kept on purpose, spec §4). |
| Other locales (`values-de/`, `values-fr/`, …) | still in the sources, but **not in the APK/AAB** since b4: `localeFilters` en in `app/build.gradle.kts` and `locales_config.xml` with en only. A phone in any other language gets English. |

## English only (b4)

gSec is English only on every platform. Only `values/` ships (`localeFilters` en, `locales_config.xml` en), the gSec
modules have no `values-sk/` any more, and `ElementXApplication` pins the process and per-app locale to English, so
dates, numbers and the call screen are English whatever the phone language. The former Slovak overrides
(`app/src/main/res/values-sk/gsec_*.xml`, D99) were removed.
