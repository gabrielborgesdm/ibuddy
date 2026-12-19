/// Whether the tests run in the iOS Simulator, which lacks some device behaviour: it reports no file protection
/// class, and its loopback listener doesn't answer the test's raw connections.
#if targetEnvironment(simulator)
    let isSimulator = true
#else
    let isSimulator = false
#endif
