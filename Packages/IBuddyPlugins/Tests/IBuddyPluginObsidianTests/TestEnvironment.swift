import Foundation

/// Whether the tests run on a CI runner, which GitHub marks by setting `CI`.
///
/// The runner's macOS virtual machine can't run the Vision text-recognition model, so the tests that read a scanned
/// document run only on a real Mac.
let isCI = ProcessInfo.processInfo.environment["CI"] != nil
