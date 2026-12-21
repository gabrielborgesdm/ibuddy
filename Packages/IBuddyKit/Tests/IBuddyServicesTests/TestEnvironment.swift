import Foundation

/// Whether the tests run in the iOS Simulator, which lacks some device behaviour: it reports no file protection
/// class, and its loopback listener doesn't answer the test's raw connections.
#if targetEnvironment(simulator)
    let isSimulator = true
#else
    let isSimulator = false
#endif

/// Whether the tests run on a CI runner, which GitHub marks by setting `CI`.
///
/// The runner's macOS virtual machine reports no file protection class and can't compile the Vision
/// text-recognition model, so the tests that need those run only on a real Mac.
let isCI = ProcessInfo.processInfo.environment["CI"] != nil
