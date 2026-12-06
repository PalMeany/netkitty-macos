import Foundation

enum CloudProvider: String, Codable, CaseIterable, Identifiable, Sendable {
    case aws, digitalOcean, azure

    var id: String { rawValue }

    var title: String {
        switch self {
        case .aws: "AWS"
        case .digitalOcean: "DigitalOcean"
        case .azure: "Azure"
        }
    }

    /// The tag on every host imported from this cloud.
    var tag: String {
        switch self {
        case .aws: "aws"
        case .digitalOcean: "do"
        case .azure: "azure"
        }
    }
}

/// A cloud account as this Mac knows it. Nothing secret: the credentials are in the
/// Keychain under `secretKey`.
struct CloudAccount: Codable, Identifiable, Equatable, Sendable {
    var id: String
    var provider: CloudProvider
    var name: String
    /// AWS regions to list, such as `eu-west-1`.
    var regions: [String] = []
    /// The Azure subscription to list.
    var subscriptionId: String?
    /// Import and refresh with private addresses, for a VPN or a bastion in the network.
    var usePrivateAddress = false

    init(
        id: String = UUID().uuidString, provider: CloudProvider, name: String, regions: [String] = [],
        subscriptionId: String? = nil, usePrivateAddress: Bool = false
    ) {
        self.id = id
        self.provider = provider
        self.name = name
        self.regions = regions
        self.subscriptionId = subscriptionId
        self.usePrivateAddress = usePrivateAddress
    }

    var secretKey: String { "cloud_credentials.\(id)" }

    /// What the account list shows under the name.
    var detail: String {
        switch provider {
        case .aws: regions.isEmpty ? "AWS" : "AWS · " + regions.joined(separator: ", ")
        case .digitalOcean: "DigitalOcean"
        case .azure: "Azure · " + (subscriptionId ?? "")
        }
    }
}

/// The user's own credentials for one account. Kept in the Keychain as JSON and never
/// printed: `description` names the kind only.
enum CloudCredentials: Codable, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    case aws(accessKeyId: String, secretAccessKey: String)
    case digitalOcean(token: String)
    case azure(tenantId: String, clientId: String, clientSecret: String)

    var description: String {
        switch self {
        case .aws: "AWS access key"
        case .digitalOcean: "DigitalOcean token"
        case .azure: "Azure service principal"
        }
    }

    var debugDescription: String { description }

    var provider: CloudProvider {
        switch self {
        case .aws: .aws
        case .digitalOcean: .digitalOcean
        case .azure: .azure
        }
    }
}

/// A machine in a cloud account, as the list shows it.
struct CloudInstance: Identifiable, Equatable, Sendable {
    /// The provider's own ID: `i-…`, a droplet number, or an Azure resource ID.
    var id: String
    var name: String
    var region: String
    var publicAddress: String?
    var privateAddress: String?
    /// `running`, `stopped`, `active`… Empty where the list does not say (Azure).
    var state: String
    /// The image's usual login, when the image says what it is.
    var username: String?
    /// The key pair it was launched with, on AWS.
    var keyName: String?
    /// The image or OS, in words.
    var image: String?
    var isWindows = false

    var label: String { name.isEmpty ? id : name }

    func address(preferPrivate: Bool) -> String? {
        preferPrivate ? (privateAddress ?? publicAddress) : (publicAddress ?? privateAddress)
    }
}

/// Lists one account's machines.
protocol CloudInventory: Sendable {
    func listInstances() async throws -> [CloudInstance]
}

enum CloudUsernames {
    /// The login an image's name points to, as the clouds document them. Nil when the
    /// image says nothing recognisable.
    static func guess(_ image: String?) -> String? {
        guard let image = image?.lowercased(), !image.isEmpty else { return nil }
        let rules: [(String, String)] = [
            ("ubuntu", "ubuntu"), ("canonical", "ubuntu"),
            ("debian", "admin"),
            ("amzn", "ec2-user"), ("amazon linux", "ec2-user"), ("al2023", "ec2-user"),
            ("rhel", "ec2-user"), ("red hat", "ec2-user"),
            ("suse", "ec2-user"), ("sles", "ec2-user"),
            ("centos", "centos"),
            ("fedora", "fedora"),
            ("rocky", "rocky"),
            ("almalinux", "ec2-user"),
            ("bitnami", "bitnami"),
            ("freebsd", "ec2-user"),
        ]
        return rules.first { image.contains($0.0) }?.1
    }
}

/// Values the user types: checked before they become part of a URL.
enum CloudField {
    /// AWS region names: `us-east-1`, `eu-central-2`, `us-gov-west-1`.
    static func isRegion(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 32
            && value.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-") }
    }

    /// A tenant (an ID or a domain) or a subscription ID: letters, digits, dots and dashes.
    static func isAzureId(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 128
            && value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == ".") }
    }

    /// Regions from a comma- or space-separated list, cleaned up.
    static func regions(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.lowercased().split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\n" })
            .map(String.init).filter { seen.insert($0).inserted }
    }
}
