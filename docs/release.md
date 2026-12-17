# Releasing AgentDM

[한국어](release.ko.md)

AgentDM runs on **Apple silicon only, macOS 14 or later**. There is no Intel build.

Releases are currently **ad-hoc signed and not notarized**. Users have to approve the app once in System Settings; the release notes explain how. Signing and notarization can be turned on later without changing any script.

## Now: release without notarization

No Apple account or secrets are needed.

1. Change `VERSION` (the only place the version lives), commit, and merge to `main`.
2. Optional local check. `--launch` starts the app in the background with a temporary data folder and stops it again:

```sh
scripts/package.sh
scripts/verify-dmg.sh "build/dist/AgentDM-$(cat VERSION).dmg" --launch
```

3. Tag that commit. The tag must be `v` + `VERSION`, or the workflow stops:

```sh
git checkout main && git pull
git tag "v$(cat VERSION)" && git push origin "v$(cat VERSION)"
```

4. The **Release** workflow creates a **draft** release with `AgentDM-<version>.dmg` and its `.sha256`. Nothing is public yet.
5. Check the draft. The notes must contain the "not notarized" warning and **How to open it**. Download the DMG in a browser and follow those steps yourself, ideally on another Mac.
6. Press **Publish release**.

### What users see

macOS blocks the first launch. They open **System Settings → Privacy & Security** and click **Open Anyway**, then confirm. This is needed again after each update. Macs managed by a company may not allow it at all. macOS notifications may also be refused for an ad-hoc signed app; chatting still works.

Point people to these steps only. Do not tell them to strip the quarantine attribute in Terminal: that skips the macOS check altogether.

## Later (optional): turn on signing and notarization

Do this once. Afterwards the release steps above stay the same, but the app opens without the block, and the release notes switch to "notarized" by themselves.

### 1. Join the Apple Developer Program

Enroll at <https://developer.apple.com/programs/enroll/> (paid, yearly). Wait until the membership is active, then note the 10-character **Team ID** under *Membership details* on <https://developer.apple.com/account>.

The name on the membership is visible to anyone who inspects the app's signature. For an individual account that is your legal name.

### 2. Create a Developer ID Application certificate

Only the Account Holder can do this.

1. Xcode → Settings → Accounts → select your team → **Manage Certificates…**
2. **+** → **Developer ID Application**. ("Apple Development" and "Developer ID Installer" are different certificates and will not work.)
3. Check that it is there, and copy the full name in quotes:

```sh
security find-identity -v -p codesigning | grep "Developer ID Application"
```

### 3. Create an app-specific password

At <https://account.apple.com> → Sign-In and Security → **App-Specific Passwords**, create one named `agentdm-notary`. This is not your Apple Account password.

### 4. Save it as a notarytool profile on your Mac

```sh
xcrun notarytool store-credentials agentdm-notary
```

Press Return at the API key question to skip it, then enter your Apple Account, the app-specific password and the Team ID. They are stored in your login keychain, not in this repository.

Now a notarized build on your Mac is:

```sh
SIGN_IDENTITY="Developer ID Application: YOUR NAME (TEAMID)" \
NOTARY_PROFILE=agentdm-notary \
scripts/package.sh
```

### 5. Register GitHub Secrets

Needed only for releases built by GitHub Actions.

1. In Keychain Access → login → My Certificates, right-click the Developer ID Application certificate → **Export…** → `.p12`, and set a password. Save it **outside this repository**.
2. Add the five secrets. The commands ask for each value, so it does not land in your shell history:

```sh
base64 -i ~/Desktop/certificate.p12 | gh secret set MACOS_CERTIFICATE_P12 -R ryuyeon0403/AgentDM
gh secret set MACOS_CERTIFICATE_PASSWORD -R ryuyeon0403/AgentDM
gh secret set APPLE_ID -R ryuyeon0403/AgentDM
gh secret set APPLE_TEAM_ID -R ryuyeon0403/AgentDM
gh secret set APPLE_APP_PASSWORD -R ryuyeon0403/AgentDM
```

| Secret | Value |
|---|---|
| `MACOS_CERTIFICATE_P12` | the `.p12` file, base64 |
| `MACOS_CERTIFICATE_PASSWORD` | the password you set when exporting |
| `APPLE_ID` | your Apple Account |
| `APPLE_TEAM_ID` | Team ID from step 1 |
| `APPLE_APP_PASSWORD` | app-specific password from step 3 |

3. Move the `.p12` to a safe place (a password manager) and delete the copy on the Desktop. Whoever has it and its password can sign apps as you.

Set all five or none. With none, the workflow builds an unnotarized DMG and says so in the release notes; with only some, it stops.

## Homebrew cask

`packaging/agentdm.rb` is a draft. Do not publish it before a notarized release is public. Then create a `homebrew-tap` repository, copy the file to `Casks/agentdm.rb`, and fill in `version` and `sha256` (from the `.sha256` file).

## Scripts

| Command | What it does |
|---|---|
| `./build.sh` | local development build |
| `scripts/package.sh` | release build → sign → DMG → notarize (if configured) → SHA-256, in `build/dist/` |
| `scripts/verify-dmg.sh <dmg> [--launch]` | mount, check contents, version, architecture and signature, optionally start and stop the app |

The app uses the hardened runtime with no entitlements: it is not sandboxed, so network access and running `claude`, `codex` or `git` need none. One consequence: if an agent tries to control another app with AppleScript (`osascript`), macOS may refuse. Allowing that would take the `com.apple.security.automation.apple-events` entitlement and an `NSAppleEventsUsageDescription` text.

## If notarization fails

`scripts/package.sh` prints Apple's log. To see it again:

```sh
xcrun notarytool history --keychain-profile agentdm-notary
xcrun notarytool log <submission-id> --keychain-profile agentdm-notary
```
