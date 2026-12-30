# Auger on TestFlight

`scripts/testflight` builds the Apple TV app on a Mac and uploads it for internal
testers. It uses no GitHub secrets. Upstream's `fastlane` files and `release.yml`
still carry Silo's app IDs and are not used here.

You need:

- Xcode and XcodeGen
- one Apple Distribution certificate in the keychain
- an App Store Connect API key, with `APP_STORE_CONNECT_KEY_ID`,
  `APP_STORE_CONNECT_ISSUER_ID` and `APP_STORE_CONNECT_KEY_PATH` set in the
  environment or in `~/.appstoreconnect/env`
- the app group `group.com.metisary.auger`, assigned to `com.metisary.auger` and
  `com.metisary.auger.topshelf` at developer.apple.com (Xcode cannot assign it here)
- an App Store Connect app record for `com.metisary.auger` with tvOS enabled

Run the `SiloTV` tests, then from an up-to-date `main`:

```sh
scripts/testflight
```

`--no-upload` stops after signing and works on any branch. The build number is
the commit count, so each upload needs a new commit.

Builds are marked for internal testing only. Before inviting external testers,
publish the [source archive](../../THIRD_PARTY_NOTICES.md) and an Auger privacy
policy.

Apple keeps crash reports from TestFlight in Xcode, under Window > Organizer >
Crashes. The app cannot read its own crash details on tvOS.
