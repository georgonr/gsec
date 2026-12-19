# gsec iOS — Element remnants (D94, 26.11.1)

Places where a user could see "Element", "Element X", "ElementX" or Element branding, and what was done.

## Fixed

| Place | Was | Now |
|---|---|---|
| `ElementX/Resources/Localizations/*.lproj/InfoPlist.strings` (they override Info.plist) — camera, microphone, location prompts | "… Element X needs access to the camera / microphone", "… so that Element X can share your location" (40 locales) | en, en-US: gsec texts (location text per spec). All other locales were removed entirely in D98 (their Localizable.strings also said Element X and had no gsec texts); a phone in another language gets English. |
| `localazy.json` | Localazy download wrote `InfoPlist.strings` for every language (would bring "Element X" back) | The two `InfoPlist.json` actions removed — Localazy writes only `Localizable.strings/.stringsdict`. gsec strings live in the `Gsec` table (`Gsec.strings`, `GsecL10n`), which Localazy never touches. |
| `ElementX/SupportingFiles/target.yml` usage descriptions | upstream texts | gsec texts; `NSLocationAlwaysAndWhenInUseUsageDescription` removed (gsec never asks for Always, D97) |
| Notification sounds (`NotificationTone.swift`, `NotificationToneManager.swift`) | "Element Default", "Element Fade" | "gsec default" / "gsec fade"; also shown so for a tone stored by an older build |
| Legacy call invite in the timeline (`CallInviteRoomTimelineView`) | "Unsupported call. Ask if the caller can use the new Element X app." | "Unsupported call. Ask the caller to call again from the gsec app."  |
| Help links (`AppSettings`: encryption, device verification, chat backup, identity pinning, history sharing) | element.io/help#… | https://geopot.eu/support (no per-topic anchors yet) |
| `GsecL10n` | defined inside the notifications screen, formatted arguments twice | own file `ElementX/Sources/Other/GsecL10n.swift`, shared with the NSE and share extension |

## Checked, nothing to change

- **CallKit** (`CXProviderConfiguration`): no `localizedName`, iOS uses the bundle display name `gsec`.
- **CFBundleName / CFBundleDisplayName**: both `$(APP_DISPLAY_NAME)` = gsec (D89). The executable/product name is still `ElementX` (`APP_NAME`), which iOS doesn't show.
- **Screen sharing prompt in calls ("Element X, file://")**: the embedded Element Call web view (`CallScreen.swift`) sets `applicationNameForUserAgent` to the bundle display name (gsec); nothing in the app sets "Element X" for WKWebView, `getDisplayMedia` or the Element Call configuration. WebKit's prompt takes the app name from the bundle (CFBundleName was `ElementX` in build 3, now gsec) and the origin of the bundled page (`file://`). The `file://` part is the local Element Call bundle and can't be changed from the app. **Re-check on a device**; if "Element X" still appears it comes from inside the EmbeddedElementCall/ElementCall packages (page title), not from this repo. There is no broadcast upload extension (none added).
- **Legal text** "gsec is a modified build of Element X iOS by Element Creations Ltd / New Vector Ltd…" in About — kept on purpose (licence).
- **Developer options** text "Element Call web view" — developer options are hidden in release builds.

## Remaining (not reachable in gsec, left as is)

- `screen_change_server_error_element_pro_required_*` ("Element Pro required") — only shown when a homeserver's well-known demands the Element Pro app; chat.geopot.eu doesn't.
- `screen_missing_key_backup_*` ("Open Element Classic") — Element Classic migration is disabled (no classicApp* Info.plist keys).
- `screen_advanced_settings_element_call_base_url*` — not used by any screen.
- `call_invalid_audio_device_bluetooth_devices_disabled` — Android only.
- Previews / mocks / test fixtures mentioning Element (not in the app UI).

## English only (supersedes D98)

gSec is English only. `ElementX/Resources/Localizations/` keeps only `en.lproj` and `en-US.lproj`; `Settings.bundle`
and every gsec package (`Components/*/Sources/*/Resources`) keep only `en.lproj`. The Slovak and all other upstream
translations are removed from the repository (not only from the IPA), so a later upstream merge must not bring them
back. The app, NSE and share extension Info.plists declare `CFBundleDevelopmentRegion` en, `CFBundleLocalizations` [en]
and `CFBundleAllowMixedLocalizations` false; the project's development language is en; the embedded Element Call gets
the language tag en-US. A phone in any language gets English.
