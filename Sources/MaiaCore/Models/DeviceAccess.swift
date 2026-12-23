import Foundation

/// GET /api/device-access?modelId=...
public struct DeviceAccessResponse: Decodable, Sendable {
    public let policy: DeviceAccessPolicy
    public let devices: [PairedDevice]
    public let stepUp: DeviceStepUpState?
}

public struct DeviceAccessPolicy: Decodable, Hashable, Sendable {
    public let modelId: String
    public let enabled: Bool
    public let deviceId: String?
    public let scopes: [String]
    public let destructivePolicy: String
    public let revision: Int
}

public struct PairedDevice: Decodable, Hashable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let platform: String?
    public let hostname: String?
    public let online: Bool?
    public let status: String?
    public let agentVersion: String?
    public let lastSeenAt: String?
    public let scopes: [String]?

    public var isOnline: Bool { online == true || status == "online" }
}

public struct DeviceStepUpState: Decodable, Hashable, Sendable {
    public let unlocked: Bool
    public let expiresAt: String?
    public let recentSignInAvailable: Bool?
    public let passwordAvailable: Bool?
}

public struct DevicePairingCode: Decodable, Sendable {
    public let id: String
    public let code: String
    public let expiresAt: String
    public let command: String
}

/// Local summary read from ~/.maiachat/device-bridge.json on this Mac.
public struct LocalBridgeConfig: Decodable, Sendable {
    public let serverUrl: String?
    public let server: String?
    public let deviceId: String?
    public let deviceName: String?
    public let scopes: [String]?
    public let destructivePolicy: String?

    public var effectiveServer: String? { serverUrl ?? server }
}
