import Foundation

/// Virtual machines in one subscription, through a service principal: an OAuth
/// client-credentials token, then the VMs, their network interfaces and the public IPs,
/// joined by resource ID. The principal needs Reader on the subscription.
struct AzureInventory: CloudInventory {
    let client: HTTPClient
    let tenantId: String
    let clientId: String
    let clientSecret: String
    let subscriptionId: String

    static let loginHost = "login.microsoftonline.com"
    static let managementHost = "management.azure.com"
    static let maxPages = 50

    func listInstances() async throws -> [CloudInstance] {
        guard CloudField.isAzureId(tenantId) else { throw CloudError.invalidField("The tenant ID is not valid.") }
        guard CloudField.isAzureId(subscriptionId) else {
            throw CloudError.invalidField("The subscription ID is not valid.")
        }
        let token = try await accessToken()
        let base = "https://\(Self.managementHost)/subscriptions/\(subscriptionId)/providers"
        let vms: [VM] = try await list("\(base)/Microsoft.Compute/virtualMachines?api-version=2024-07-01", token: token)
        let nics: [NIC] = try await list("\(base)/Microsoft.Network/networkInterfaces?api-version=2024-05-01", token: token)
        let ips: [PublicIP] = try await list(
            "\(base)/Microsoft.Network/publicIPAddresses?api-version=2024-05-01", token: token)
        return Self.join(vms: vms, nics: nics, ips: ips)
    }

    static func join(vms: [VM], nics: [NIC], ips: [PublicIP]) -> [CloudInstance] {
        let nicById = Dictionary(nics.map { ($0.id.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        let ipById = Dictionary(ips.map { ($0.id.lowercased(), $0.properties?.ipAddress) }, uniquingKeysWith: { a, _ in a })
        return vms.map { vm in
            let references = vm.properties?.networkProfile?.networkInterfaces ?? []
            // The primary interface first, then the rest in order.
            let ordered = references.filter { $0.properties?.primary == true } + references.filter { $0.properties?.primary != true }
            let configurations = ordered.compactMap { nicById[$0.id.lowercased()] }.flatMap { $0.properties?.ipConfigurations ?? [] }
            let publicAddress = configurations.lazy.compactMap { configuration in
                configuration.properties?.publicIPAddress.flatMap { ipById[$0.id.lowercased()] ?? nil }
            }.first
            let privateAddress = configurations.lazy.compactMap { $0.properties?.privateIPAddress }.first
            let reference = vm.properties?.storageProfile?.imageReference
            let image = [reference?.publisher, reference?.offer, reference?.sku].compactMap { $0 }.joined(separator: " ")
            let isWindows = vm.properties?.storageProfile?.osDisk?.osType?.lowercased() == "windows"
            return CloudInstance(
                id: vm.id, name: vm.name, region: vm.location ?? "", publicAddress: publicAddress,
                privateAddress: privateAddress, state: "",
                username: isWindows ? nil : (vm.properties?.osProfile?.adminUsername ?? CloudUsernames.guess(image)),
                keyName: nil, image: image.isEmpty ? nil : image, isWindows: isWindows)
        }
    }

    // MARK: Requests

    private func accessToken() async throws -> String {
        var request = URLRequest(url: URL(string: "https://\(Self.loginHost)/\(tenantId)/oauth2/v2.0/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(FormEncoding.body([
            ("grant_type", "client_credentials"), ("client_id", clientId), ("client_secret", clientSecret),
            ("scope", "https://management.azure.com/.default"),
        ]).utf8)
        let (data, response) = try await client.send(request)
        guard (200..<300).contains(response.statusCode) else {
            let error = try? JSONDecoder().decode(TokenError.self, from: data)
            if error?.error == "invalid_client" || error?.error == "unauthorized_client" {
                throw CloudError.provider("Azure did not accept this client ID and secret.")
            }
            if error?.error == "invalid_request", error?.errorDescription?.contains("AADSTS90002") == true {
                throw CloudError.provider("Azure does not know this tenant.")
            }
            // The first line only: the rest is trace and correlation IDs.
            let line = error?.errorDescription?.split(separator: "\n").first.map(String.init)
            throw CloudError.provider("Azure sign-in failed: \(line ?? "HTTP \(response.statusCode)")")
        }
        guard let token = try? JSONDecoder().decode(Token.self, from: data) else {
            throw CloudError.badAnswer("Azure")
        }
        return token.accessToken
    }

    private func list<Item: Decodable>(_ first: String, token: String) async throws -> [Item] {
        var items: [Item] = []
        var next = URL(string: first)
        var pages = 0
        while let url = next, pages < Self.maxPages {
            var request = URLRequest(url: url)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let (data, response) = try await client.send(request)
            guard (200..<300).contains(response.statusCode) else {
                throw Self.failure(data, status: response.statusCode)
            }
            guard let page = try? JSONDecoder().decode(ListPage<Item>.self, from: data) else {
                throw CloudError.badAnswer("Azure")
            }
            items += page.value
            // The token goes only to Azure Resource Manager, whatever a next link says.
            next = page.nextLink.flatMap(URL.init(string:)).flatMap { url in
                url.scheme == "https" && url.host == Self.managementHost ? url : nil
            }
            pages += 1
        }
        return items
    }

    static func failure(_ data: Data, status: Int) -> CloudError {
        let error = (try? JSONDecoder().decode(ManagementError.self, from: data))?.error
        switch error?.code {
        case "AuthorizationFailed":
            return .provider("This service principal may not read the subscription. Give it the Reader role.")
        case "SubscriptionNotFound", "InvalidSubscriptionId":
            return .provider("Azure does not know this subscription.")
        default:
            return .provider("Azure: \(error?.message ?? "HTTP \(status)")")
        }
    }

    // MARK: Answers

    struct Token: Decodable {
        var accessToken: String
        enum CodingKeys: String, CodingKey { case accessToken = "access_token" }
    }

    struct TokenError: Decodable {
        var error: String?
        var errorDescription: String?
        enum CodingKeys: String, CodingKey {
            case error
            case errorDescription = "error_description"
        }
    }

    struct ManagementError: Decodable {
        var error: Body?
        struct Body: Decodable {
            var code: String?
            var message: String?
        }
    }

    struct ListPage<Item: Decodable>: Decodable {
        var value: [Item]
        var nextLink: String?
    }

    struct Reference: Decodable { var id: String }

    struct VM: Decodable {
        var id: String
        var name: String
        var location: String?
        var properties: Properties?

        struct Properties: Decodable {
            var osProfile: OSProfile?
            var storageProfile: StorageProfile?
            var networkProfile: NetworkProfile?
        }
        struct OSProfile: Decodable { var adminUsername: String? }
        struct StorageProfile: Decodable {
            var imageReference: ImageReference?
            var osDisk: OSDisk?
        }
        struct ImageReference: Decodable {
            var publisher: String?
            var offer: String?
            var sku: String?
        }
        struct OSDisk: Decodable { var osType: String? }
        struct NetworkProfile: Decodable { var networkInterfaces: [InterfaceReference]? }
        struct InterfaceReference: Decodable {
            var id: String
            var properties: Primary?
            struct Primary: Decodable { var primary: Bool? }
        }
    }

    struct NIC: Decodable {
        var id: String
        var properties: Properties?
        struct Properties: Decodable { var ipConfigurations: [IPConfiguration]? }
        struct IPConfiguration: Decodable {
            var properties: Properties?
            struct Properties: Decodable {
                var privateIPAddress: String?
                var publicIPAddress: Reference?
            }
        }
    }

    struct PublicIP: Decodable {
        var id: String
        var properties: Properties?
        struct Properties: Decodable { var ipAddress: String? }
    }
}
