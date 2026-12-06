import Foundation

/// EC2 instances through the Query API: DescribeInstances in each region, then
/// DescribeImages for the images' names, which say what login the image has.
struct AWSInventory: CloudInventory {
    let client: HTTPClient
    let credentials: SigV4.Credentials
    let regions: [String]
    var now: @Sendable () -> Date = { Date() }

    static let apiVersion = "2016-11-15"
    /// Pages, per region, before giving up on a runaway answer.
    static let maxPages = 50

    static func endpoint(_ region: String) -> URL? {
        guard CloudField.isRegion(region) else { return nil }
        return URL(string: "https://ec2.\(region).amazonaws.com/")
    }

    func listInstances() async throws -> [CloudInstance] {
        guard !regions.isEmpty else { throw CloudError.invalidField("Add at least one region, such as us-east-1.") }
        var all: [CloudInstance] = []
        for region in regions {
            all += try await instances(in: region)
        }
        return all
    }

    func instances(in region: String) async throws -> [CloudInstance] {
        guard let endpoint = Self.endpoint(region) else {
            throw CloudError.invalidField("\(region) is not a region name, such as us-east-1.")
        }
        var instances: [CloudInstance] = []
        var imageIds: [String: [Int]] = [:]
        var token: String?
        var pages = 0
        repeat {
            var form = [("Action", "DescribeInstances"), ("Version", Self.apiVersion), ("MaxResults", "1000")]
            if let token { form.append(("NextToken", token)) }
            let root = try await call(endpoint, form: form, region: region)
            for reservation in root["reservationSet"]?.all("item") ?? [] {
                for item in reservation["instancesSet"]?.all("item") ?? [] {
                    guard let instance = Self.instance(item, region: region) else { continue }
                    if let image = item.value("imageId") {
                        imageIds[image, default: []].append(instances.count)
                    }
                    instances.append(instance)
                }
            }
            token = root.value("nextToken")
            pages += 1
        } while token != nil && pages < Self.maxPages

        // Image names give the login. A failure here costs only the guess.
        if !imageIds.isEmpty, let names = try? await imageNames(Array(imageIds.keys), endpoint: endpoint, region: region) {
            for (image, indexes) in imageIds {
                guard let name = names[image] else { continue }
                for index in indexes {
                    instances[index].image = name
                    if !instances[index].isWindows {
                        instances[index].username = CloudUsernames.guess(name) ?? instances[index].username
                    }
                }
            }
        }
        return instances
    }

    static func instance(_ item: XMLTree, region: String) -> CloudInstance? {
        guard let id = item.value("instanceId") else { return nil }
        let state = item.value("instanceState", "name") ?? "unknown"
        // Gone, or going; nothing to connect to.
        if state == "terminated" || state == "shutting-down" { return nil }
        let name = item["tagSet"]?.all("item").first { $0.value("key") == "Name" }?.value("value")
        let platform = item.value("platformDetails") ?? item.value("platform")
        let isWindows = item.value("platform") == "windows" || (platform?.lowercased().contains("windows") ?? false)
        return CloudInstance(
            id: id, name: name ?? "", region: region, publicAddress: item.value("ipAddress"),
            privateAddress: item.value("privateIpAddress"), state: state,
            username: isWindows ? nil : CloudUsernames.guess(platform), keyName: item.value("keyName"),
            image: platform, isWindows: isWindows)
    }

    private func imageNames(_ ids: [String], endpoint: URL, region: String) async throws -> [String: String] {
        var form = [("Action", "DescribeImages"), ("Version", Self.apiVersion)]
        for (index, id) in ids.sorted().enumerated() { form.append(("ImageId.\(index + 1)", id)) }
        let root = try await call(endpoint, form: form, region: region)
        var names: [String: String] = [:]
        for item in root["imagesSet"]?.all("item") ?? [] {
            if let id = item.value("imageId"), let name = item.value("name") ?? item.value("description") {
                names[id] = name
            }
        }
        return names
    }

    private func call(_ endpoint: URL, form: [(String, String)], region: String) async throws -> XMLTree {
        let request = SigV4.queryRequest(
            endpoint: endpoint, form: form, credentials: credentials, region: region, service: "ec2", date: now())
        let (data, response) = try await client.send(request)
        guard (200..<300).contains(response.statusCode) else {
            throw Self.failure(data, status: response.statusCode, region: region)
        }
        guard let root = XMLTree.parse(data) else { throw CloudError.badAnswer("AWS") }
        return root
    }

    /// `<Response><Errors><Error><Code>…<Message>…`, in a sentence.
    static func failure(_ data: Data, status: Int, region: String) -> CloudError {
        let error = XMLTree.parse(data)?.first(named: "Error")
        let code = error?.value("Code")
        switch code {
        case "AuthFailure", "InvalidClientTokenId", "SignatureDoesNotMatch":
            return .provider("AWS did not accept this access key. Check the key ID and secret.")
        case "UnauthorizedOperation":
            return .provider("This access key may not list instances in \(region). It needs ec2:DescribeInstances.")
        case "OptInRequired":
            return .provider("\(region) is not enabled for this account.")
        default:
            let message = error?.value("Message") ?? "HTTP \(status)"
            return .provider("AWS (\(region)): \(code.map { "\($0). " } ?? "")\(message)")
        }
    }
}
