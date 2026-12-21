---
name: release-testflight
description: Prepare and ship an IBuddy build to TestFlight internal testing (version bump, changelog, checks, archive, upload). Use when the user asks to release, ship a build, or push to TestFlight.
---

# Release to TestFlight (internal)

1. Confirm `main` is green in CI and the working tree is clean.
2. Decide the version: bump `MARKETING_VERSION` in `Config/Base.xcconfig` if the milestone changed, and always bump `CURRENT_PROJECT_VERSION`.
3. Add a `CHANGELOG.md` entry from the Conventional Commits since the last tag, grouped by feat, fix and other.
4. Run all checks locally with `scripts/gate.sh --force`, so nothing is skipped from the cache, then the iOS Simulator gates, with the full-screen accessibility audits, with `scripts/gate.sh --force simulator` (ADR 0021). Fix or record each finding before shipping.
5. **Ask the user to confirm** before archiving and uploading, because this is visible to testers.
6. Archive: `xcodebuild -project IBuddy.xcodeproj -scheme IBuddy -configuration Release -archivePath build/IBuddy.xcarchive archive`. Then upload through Xcode Organizer (or `xcodebuild -exportArchive` with `ExportOptions.plist`, method `app-store-connect`).
7. Tag the release: `git tag v<version>-b<build>`. Report the version, the build number and the TestFlight "What to Test" notes.
