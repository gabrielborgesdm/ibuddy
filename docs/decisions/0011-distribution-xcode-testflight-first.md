# 0011: Xcode + TestFlight before the App Store

- Status: Accepted
- Date: 2026-12-09

## Context
We want to live with the app for a while before going public, and App Review adds friction while the app changes quickly.

## Decision
- Daily builds are installed from Xcode onto a device in Developer Mode, using a paid developer team.
- Longer-lived builds go through **TestFlight internal testing** (no App Review, up to 100 team members, each build lasts 90 days).
- The App Store is decided in M13.
- Signing and upload are manual until an ADR automates them in CI.

## Consequences
We can move fast and test the release configuration early. Until M13, nobody outside the team can install the app, apart from Ad Hoc or external TestFlight builds.
