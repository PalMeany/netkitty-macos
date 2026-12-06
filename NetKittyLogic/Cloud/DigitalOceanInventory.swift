import Foundation

/// Droplets, from `GET /v2/droplets` with a personal access token. Every DigitalOcean image
/// logs in as root.
struct DigitalOceanInventory: CloudInventory {
    let client: HTTPClient
    let token: String

    static let host = "api.digitalocean.com"
    static let firstPage = URL(string: "https://api.digitalocean.com/v2/droplets?page=1&per_page=200")!
    static let maxPages = 50

    func listInstances() async throws -> [CloudInstance] {
        var instances: [CloudInstance] = []
        var next: URL? = Self.firstPage
        var pages = 0
        while let url = next, pages < Self.maxPages {
            var request = URLRequest(url: url)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await client.send(request)
            guard (200..<300).contains(response.statusCode) else {
                throw Self.failure(data, status: response.statusCode)
            }
            guard let page = try? JSONDecoder().decode(Page.self, from: data) else {
                throw CloudError.badAnswer("DigitalOcean")
            }
            instances += page.droplets.map(Self.instance)
            // The token goes only to DigitalOcean's API, whatever a next link says.
            next = page.links?.pages?.next.flatMap(URL.init(string:)).flatMap { url in
                url.scheme == "https" && url.host == Self.host ? url : nil
            }
            pages += 1
        }
        return instances
    }

    static func instance(_ droplet: Droplet) -> CloudInstance {
        let v4 = droplet.networks?.v4 ?? []
        let image = [droplet.image?.distribution, droplet.image?.name].compactMap { $0 }.joined(separator: " ")
        return CloudInstance(
            id: String(droplet.id), name: droplet.name, region: droplet.region?.slug ?? "",
            publicAddress: v4.first { $0.type == "public" }?.ipAddress,
            privateAddress: v4.first { $0.type == "private" }?.ipAddress,
            state: droplet.status ?? "unknown", username: "root", keyName: nil,
            image: image.isEmpty ? nil : image)
    }

    static func failure(_ data: Data, status: Int) -> CloudError {
        if status == 401 {
            return .provider("DigitalOcean did not accept this token. Make a new one with read access.")
        }
        let message = (try? JSONDecoder().decode(APIError.self, from: data))?.message ?? "HTTP \(status)"
        return .provider("DigitalOcean: \(message)")
    }

    struct Page: Decodable {
        var droplets: [Droplet]
        var links: Links?
    }

    struct Links: Decodable {
        var pages: Pages?
        struct Pages: Decodable { var next: String? }
    }

    struct Droplet: Decodable {
        var id: Int64
        var name: String
        var status: String?
        var region: Region?
        var image: Image?
        var networks: Networks?

        struct Region: Decodable { var slug: String }
        struct Image: Decodable {
            var distribution: String?
            var name: String?
        }
        struct Networks: Decodable { var v4: [Address]? }
        struct Address: Decodable {
            var ipAddress: String
            var type: String
            enum CodingKeys: String, CodingKey {
                case ipAddress = "ip_address"
                case type
            }
        }
    }

    struct APIError: Decodable { var message: String }
}
