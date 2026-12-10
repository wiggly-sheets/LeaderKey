# Sparkle Updates

This document applies to the independent
[Wiggly Sheets fork](https://github.com/wiggly-sheets/LeaderKey). The fork is not affiliated with or
endorsed by the upstream Leader Key project.

Updates are disabled in this fork. Nothing contacts an appcast server.

## Current state

- Sparkle is fully removed from the Swift sources. There is no Sparkle import, no
  `FeatureFlags.sparkleUpdates` flag (it no longer exists in `Constants.swift`), no updater
  or delegate code in `AppDelegate`, and no Check for Updates item in `MainMenu.swift` or
  `StatusItem.swift`.
- `Info.plist` has no `SUFeedURL` or `SUPublicEDKey` keys.
- The Sparkle package has been removed from the Xcode project: `project.pbxproj` no longer
  lists a Sparkle frameworks build file, frameworks phase entry, package product dependency,
  or remote package reference. `Package.resolved` may still contain a stale Sparkle entry
  until the next package resolve regenerates it; that entry alone does not link Sparkle.

## Re-enable with your own appcast

Re-adding Sparkle is a fresh integration, not a flag flip:

1. Publish an appcast and a public EdDSA key for this fork.
2. Add the Sparkle package dependency to the Xcode project again.
3. Add both keys to `Leader Key/Support/Info.plist`:

   ```xml
   <key>SUFeedURL</key>
   <string>https://example.com/appcast.xml</string>
   <key>SUPublicEDKey</key>
   <string>YOUR_PUBLIC_KEY</string>
   ```

4. Add an updater and a Check for Updates item wired to it (for example in
   `AppDelegate` and `MainMenu.swift`).
5. Build a signed, notarized release. Sparkle update checks need a stable signing identity.
6. Test one upgrade from the previous version before publishing the feed.

Do not reuse the original appcast or keys. They are not controlled by this fork.
