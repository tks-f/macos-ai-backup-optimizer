# Signing and testing TimeMachineSift

The default build uses ad hoc signatures and cannot register a privileged helper or change exclusions. Scans, localization and tutorial screens remain available. The CLI has a separate authorization path.

## Distribution

Use an authorized Developer ID Application identity with its private key. Choose the intended team explicitly. The build takes a certificate fingerprint and never auto-selects a team. Apple Development certificates do not satisfy the runtime check.

```sh
security find-identity -v -p codesigning
mkdir -p .build
BUILD_DIR=$(mktemp -d .build/release.XXXXXXXX) || exit 1
export BUILD_DIR
/bin/bash build-app.sh --developer-id "$CERTIFICATE_SHA1"
app="$BUILD_DIR/TimeMachineSift.app"
codesign --verify --deep --strict --verbose=2 "$app"
codesign -dv --verbose=4 "$app"
codesign -dv --verbose=4 "$app/Contents/MacOS/SiftHelper"
```

Check the same TeamIdentifier on both binaries. The helper identifier must equal the launchd label and Mach service name. Keep the signing credentials and notarization profile outside the repository. Submit only a build authorized for upload to Apple.

```sh
ditto -c -k --keepParent "$app" .build/TimeMachineSift.zip
xcrun notarytool submit .build/TimeMachineSift.zip --keychain-profile "$NOTARY_PROFILE" --wait
```

Only after an Accepted result, staple the ticket, validate the application, then recreate the archive for distribution.

```sh
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute --verbose=4 "$app"
ditto -c -k --keepParent "$app" .build/TimeMachineSift-stapled.zip
```

The app and helper use the XPC interface introduced in build 3. Update both together. Each change has a 70-second budget including queue time. The client waits up to 90 seconds for the response. After a timeout, check the refreshed fixed paths before retrying.

## Acceptance checks on a test Mac

1. Install the notarized bundle in Applications. Register the helper from Settings and approve in Login Items. Verify cancellation and disabled-service behavior first.
2. Verify the registered daemon and app satisfy each other's Developer ID, team and identifier checks. Reject connections from an unrelated or unsigned build. Verify the helper rejects paths outside the caller's home, symlinks, mismatched path states, and oversized requests.
3. Confirm Full Disk Access separately. The app's read-only probe cannot establish the helper's effective access. A denied write must leave an actionable error and trigger a rescan.
4. With permission, use disposable data to test adding and removing one fixed path. Verify both the fixed list and effective backup status. Exercise partial failure, including parent removal between consolidation batches, only with test data.
5. Unregister in Settings before moving, replacing or removing the app. Verify a disabled helper cannot be used. Re-register after updating the daemon or plist.

The developer preview and mock tests do not establish successful registration, real backup coverage or restoration. See [Apple Service Management](https://developer.apple.com/documentation/servicemanagement/smappservice) and [Developer ID](https://developer.apple.com/developer-id/).
