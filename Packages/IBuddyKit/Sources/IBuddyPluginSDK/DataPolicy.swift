/// Whether data may be sent to cloud models.
public struct DataPolicy: Sendable, Hashable, Codable {
    /// `false` keeps the data on the device: only on-device providers may see it.
    public var cloudAllowed: Bool

    /// Creates a policy.
    public init(cloudAllowed: Bool) { self.cloudAllowed = cloudAllowed }

    /// Data that may go to the cloud.
    public static let unrestricted = Self(cloudAllowed: true)
    /// Data that must stay on the device.
    public static let onDeviceOnly = Self(cloudAllowed: false)
}
