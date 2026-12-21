# Architecture Decision Records

We record significant decisions as [MADR](https://adr.github.io/madr/) files: `NNNN-title.md`, numbered and never reused. To supersede a decision, add a new ADR and mark the old one `Superseded by NNNN`.

| # | Decision | Status |
|---|---|---|
| [0001](0001-record-architecture-decisions.md) | Record architecture decisions | Accepted |
| [0002](0002-native-swift-swiftui.md) | Native Swift + SwiftUI, iOS 26+ (iOS 27+ since [0019](0019-ios-27-minimum.md)) | Accepted |
| [0003](0003-plain-xcode-project-local-packages.md) | Plain Xcode project, logic in local packages, xcconfig signing | Accepted |
| [0004](0004-openspec-and-tdd.md) | OpenSpec + scenario-driven TDD | Accepted, TDD part superseded by 0014 |
| [0005](0005-byok-proxy-later.md) | Bring your own keys now, self-hostable proxy later | Accepted |
| [0006](0006-dependency-policy.md) | Dependency policy | Accepted |
| [0007](0007-plugins-compiled-in-plus-mcp.md) | Plugins: compiled-in native + remote MCP | Accepted |
| [0008](0008-email-over-imap.md) | Email over IMAP with app-specific passwords | Accepted |
| [0009](0009-knowledge-as-plugin.md) | RAG is a general Knowledge plugin | Superseded by 0023 |
| [0010](0010-projects-in-core.md) | Projects are core | Accepted |
| [0011](0011-distribution-xcode-testflight-first.md) | Xcode + TestFlight before the App Store | Accepted |
| [0012](0012-process-boundaries.md) | Process and data boundaries | Accepted |
| [0013](0013-m0-implementation-decisions.md) | Decisions made while building M0 | Accepted |
| [0014](0014-try-on-device-before-tests.md) | Try it on a device before writing the tests | Accepted |
| [0015](0015-on-device-dictation.md) | Dictation runs on the device and never goes through the agent | Accepted |
| [0016](0016-chatgpt-sign-in-on-ios.md) | Sign in with ChatGPT works on iOS through a loopback redirect | Accepted |
| [0017](0017-stop-instead-of-switch.md) | A turn stops and offers another model instead of switching on its own | Accepted |
| [0018](0018-on-device-attachment-extraction.md) | Attachments are read on the device, with an in-house OOXML reader | Accepted |
| [0019](0019-ios-27-minimum.md) | iOS 27 and macOS 27 are the minimum | Accepted |
| [0020](0020-plugins-as-skills.md) | The model that answers chooses the plugins it needs | Accepted |
| [0021](0021-lighter-lock-in.md) | Lock in with fewer scenarios, the cheapest test, and the Simulator before a release | Accepted |
| [0023](0023-retrieval-as-platform-service.md) | Retrieval is a platform service, with an on-device search model downloaded on first use | Accepted |
