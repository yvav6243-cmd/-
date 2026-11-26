# MangaFlow IPA Build Status

- **Target IPA Output Path**: `dist/MangaFlow.ipa` (signed) or `dist/MangaFlow-unsigned.ipa` (unsigned `arm64` hardware bundle for Sideloadly / AltStore).
- **Current Host Environment**: Windows 11 (`Win32NT 10.0.26200.0`) — Apple's `xcodebuild`, `iPhoneOS.sdk`, and Darwin `arm64` linker (`ld64`) are macOS-exclusive, and no `.p12` signing certificate or `.mobileprovision` profile is present on this machine.
- **No Fake IPA Policy**: Per project requirements, no fake, empty, or simulator `.ipa` was generated.

## Generate `dist/MangaFlow.ipa` Immediately

### Option A — Cloud Build from Windows (GitHub Actions macOS-15 Runner, Free)
1. Push this directory to a GitHub repository.
2. Open **Actions → Build iOS IPA (arm64 Release) → Run workflow** (uses [.github/workflows/build-ios-ipa.yml](../.github/workflows/build-ios-ipa.yml)).
3. Download the `MangaFlow-iOS-IPA` artifact containing the compiled `arm64` Release `.ipa`.

### Option B — Local macOS Build with Xcode 16+
Run [scripts/build_ipa.sh](../scripts/build_ipa.sh):
```bash
chmod +x ./scripts/build_ipa.sh
./scripts/build_ipa.sh YOUR_APPLE_TEAM_ID adhoc
```
This archives `Release` for `generic/platform=iOS` (`arm64`) and exports `dist/MangaFlow.ipa`.
