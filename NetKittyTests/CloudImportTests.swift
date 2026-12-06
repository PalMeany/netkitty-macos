import XCTest

@testable import NetKittyLogic

/// Answers as the clouds send them, trimmed to the fields NetKitty reads. Recorded shapes,
/// made-up values: documentation addresses and example IDs.
enum CloudFixtures {
    static let ec2PageOne = """
        <?xml version="1.0" encoding="UTF-8"?>
        <DescribeInstancesResponse xmlns="http://ec2.amazonaws.com/doc/2016-11-15/">
          <requestId>8f7724cf-496f-496e-8fe3-example</requestId>
          <reservationSet>
            <item>
              <reservationId>r-1234567890abcdef0</reservationId>
              <instancesSet>
                <item>
                  <instanceId>i-0aaa1111</instanceId>
                  <imageId>ami-ubuntu</imageId>
                  <instanceState><code>16</code><name>running</name></instanceState>
                  <privateIpAddress>10.0.1.10</privateIpAddress>
                  <ipAddress>203.0.113.10</ipAddress>
                  <keyName>deploy-key</keyName>
                  <platformDetails>Linux/UNIX</platformDetails>
                  <networkInterfaceSet><item><privateIpAddress>10.9.9.9</privateIpAddress></item></networkInterfaceSet>
                  <tagSet>
                    <item><key>env</key><value>prod</value></item>
                    <item><key>Name</key><value>web-1</value></item>
                  </tagSet>
                </item>
                <item>
                  <instanceId>i-0bbb2222</instanceId>
                  <imageId>ami-gone</imageId>
                  <instanceState><code>48</code><name>terminated</name></instanceState>
                </item>
              </instancesSet>
            </item>
          </reservationSet>
          <nextToken>page-two</nextToken>
        </DescribeInstancesResponse>
        """

    static let ec2PageTwo = """
        <DescribeInstancesResponse xmlns="http://ec2.amazonaws.com/doc/2016-11-15/">
          <reservationSet>
            <item>
              <instancesSet>
                <item>
                  <instanceId>i-0ccc3333</instanceId>
                  <imageId>ami-amzn</imageId>
                  <instanceState><code>80</code><name>stopped</name></instanceState>
                  <privateIpAddress>10.0.1.20</privateIpAddress>
                  <platformDetails>Linux/UNIX</platformDetails>
                </item>
                <item>
                  <instanceId>i-0ddd4444</instanceId>
                  <imageId>ami-win</imageId>
                  <instanceState><code>16</code><name>running</name></instanceState>
                  <ipAddress>203.0.113.40</ipAddress>
                  <privateIpAddress>10.0.1.40</privateIpAddress>
                  <platform>windows</platform>
                  <platformDetails>Windows</platformDetails>
                  <tagSet><item><key>Name</key><value>ad-1</value></item></tagSet>
                </item>
              </instancesSet>
            </item>
          </reservationSet>
        </DescribeInstancesResponse>
        """

    static let ec2Images = """
        <DescribeImagesResponse xmlns="http://ec2.amazonaws.com/doc/2016-11-15/">
          <imagesSet>
            <item><imageId>ami-ubuntu</imageId><name>ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-20240101</name></item>
            <item><imageId>ami-amzn</imageId><name>al2023-ami-2023.4.20240401.1-kernel-6.1-x86_64</name></item>
            <item><imageId>ami-win</imageId><name>Windows_Server-2022-English-Full-Base</name></item>
          </imagesSet>
        </DescribeImagesResponse>
        """

    static let ec2Empty = """
        <DescribeInstancesResponse xmlns="http://ec2.amazonaws.com/doc/2016-11-15/"><reservationSet/></DescribeInstancesResponse>
        """

    static let ec2AuthFailure = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Response><Errors><Error><Code>AuthFailure</Code><Message>AWS was not able to validate the provided access credentials</Message></Error></Errors><RequestID>example</RequestID></Response>
        """

    static let dropletsPageOne = """
        {"droplets":[{"id":3164444,"name":"api-1","status":"active","region":{"slug":"ams3"},
          "image":{"distribution":"Ubuntu","name":"24.04 (LTS) x64"},
          "networks":{"v4":[{"ip_address":"10.110.0.2","type":"private"},{"ip_address":"198.51.100.21","type":"public"}]}}],
         "links":{"pages":{"next":"https://api.digitalocean.com/v2/droplets?page=2&per_page=200"}},"meta":{"total":2}}
        """

    static let dropletsPageTwo = """
        {"droplets":[{"id":3164445,"name":"worker","status":"off","region":{"slug":"fra1"},
          "image":{"distribution":"Debian","name":"12 x64"},
          "networks":{"v4":[{"ip_address":"198.51.100.22","type":"public"}]}}],
         "links":{"pages":{"prev":"https://api.digitalocean.com/v2/droplets?page=1&per_page=200",
                           "next":"https://evil.example.net/v2/droplets?page=3"}},"meta":{"total":2}}
        """

    static let azureToken = #"{"token_type":"Bearer","expires_in":3599,"access_token":"eyJ0eXAi.example.token"}"#

    static let azureBadClient = """
        {"error":"invalid_client","error_description":"AADSTS7000215: Invalid client secret provided.\\r\\nTrace ID: 0000\\r\\nCorrelation ID: 1111","error_codes":[7000215]}
        """

    static let sub = "00000000-1111-2222-3333-444444444444"

    static let azureVMs = """
        {"value":[
          {"id":"/subscriptions/\(sub)/resourceGroups/RG/providers/Microsoft.Compute/virtualMachines/app-vm","name":"app-vm","location":"westeurope",
           "properties":{"osProfile":{"adminUsername":"azureuser"},
             "storageProfile":{"imageReference":{"publisher":"Canonical","offer":"ubuntu-24_04-lts","sku":"server"},"osDisk":{"osType":"Linux"}},
             "networkProfile":{"networkInterfaces":[{"id":"/subscriptions/\(sub)/resourceGroups/RG/providers/Microsoft.Network/networkInterfaces/app-nic","properties":{"primary":true}}]}}},
          {"id":"/subscriptions/\(sub)/resourceGroups/RG/providers/Microsoft.Compute/virtualMachines/win-vm","name":"win-vm","location":"northeurope",
           "properties":{"osProfile":{"adminUsername":"winadmin"},
             "storageProfile":{"osDisk":{"osType":"Windows"}},
             "networkProfile":{"networkInterfaces":[{"id":"/subscriptions/\(sub)/resourceGroups/rg/providers/Microsoft.Network/networkInterfaces/win-nic"}]}}}
        ],"nextLink":"https://evil.example.net/next"}
        """

    static let azureNICs = """
        {"value":[
          {"id":"/subscriptions/\(sub)/resourceGroups/RG/providers/Microsoft.Network/networkInterfaces/APP-NIC",
           "properties":{"ipConfigurations":[{"properties":{"privateIPAddress":"10.1.0.4",
             "publicIPAddress":{"id":"/subscriptions/\(sub)/resourceGroups/RG/providers/Microsoft.Network/publicIPAddresses/app-ip"}}}]}},
          {"id":"/subscriptions/\(sub)/resourceGroups/RG/providers/Microsoft.Network/networkInterfaces/win-nic",
           "properties":{"ipConfigurations":[{"properties":{"privateIPAddress":"10.1.0.5"}}]}}
        ]}
        """

    static let azureIPs = """
        {"value":[{"id":"/subscriptions/\(sub)/resourceGroups/RG/providers/Microsoft.Network/publicIPAddresses/app-ip",
                   "properties":{"ipAddress":"20.50.60.70"}}]}
        """

    static let awsSecret = "wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY"
    static let doToken = "dop_v1_exampletoken0000"
    static let azureSecret = "azure~client~secret~example"

    typealias Route = StubURLProtocol.Route

    static var awsRoutes: [Route] {
        [
            Route(method: "POST", host: "ec2.eu-west-1.amazonaws.com", path: "/", matching: "NextToken=page-two",
                  status: 200, body: ec2PageTwo),
            Route(method: "POST", host: "ec2.eu-west-1.amazonaws.com", path: "/", matching: "Action=DescribeInstances",
                  status: 200, body: ec2PageOne),
            Route(method: "POST", host: "ec2.eu-west-1.amazonaws.com", path: "/", matching: "Action=DescribeImages",
                  status: 200, body: ec2Images),
            Route(method: "POST", host: "ec2.us-east-1.amazonaws.com", path: "/", matching: "Action=DescribeInstances",
                  status: 200, body: ec2Empty),
        ]
    }

    static var doRoutes: [Route] {
        [
            Route(method: "GET", host: "api.digitalocean.com", path: "/v2/droplets", matching: "?page=2",
                  status: 200, body: dropletsPageTwo),
            Route(method: "GET", host: "api.digitalocean.com", path: "/v2/droplets", matching: "?page=1",
                  status: 200, body: dropletsPageOne),
        ]
    }

    static var azureRoutes: [Route] {
        let base = "/subscriptions/\(sub)/providers"
        return [
            Route(method: "POST", host: "login.microsoftonline.com", path: "/contoso.onmicrosoft.com/oauth2/v2.0/token",
                  matching: nil, status: 200, body: azureToken),
            Route(method: "GET", host: "management.azure.com", path: "\(base)/Microsoft.Compute/virtualMachines",
                  matching: nil, status: 200, body: azureVMs),
            Route(method: "GET", host: "management.azure.com", path: "\(base)/Microsoft.Network/networkInterfaces",
                  matching: nil, status: 200, body: azureNICs),
            Route(method: "GET", host: "management.azure.com", path: "\(base)/Microsoft.Network/publicIPAddresses",
                  matching: nil, status: 200, body: azureIPs),
        ]
    }

    /// Every secret in these tests, which no request may carry anywhere but where it belongs.
    static func assertNoSecretLeaks(file: StaticString = #filePath, line: UInt = #line) {
        for request in StubURLProtocol.requests {
            let text = "\(request.url) \(request.headers) \(request.body)"
            XCTAssertFalse(text.contains(awsSecret), "the AWS secret went out", file: file, line: line)
            if request.url.host != "api.digitalocean.com" {
                XCTAssertFalse(text.contains(doToken), "the token went to \(request.url)", file: file, line: line)
            }
            if request.url.host != "login.microsoftonline.com" {
                XCTAssertFalse(text.contains(azureSecret), "the client secret went to \(request.url)", file: file, line: line)
            }
            XCTAssertNotEqual(request.url.host, "evil.example.net", file: file, line: line)
        }
    }
}

final class AWSInventoryTests: XCTestCase {
    private func inventory(_ regions: [String]) -> AWSInventory {
        AWSInventory(
            client: StubURLProtocol.client(),
            credentials: SigV4.Credentials(accessKeyId: "AKIDEXAMPLE", secretAccessKey: CloudFixtures.awsSecret),
            regions: regions, now: { Date(timeIntervalSince1970: 1_440_938_160) })
    }

    func testListsEveryPageAndRegionAndReadsImages() async throws {
        StubURLProtocol.reset(CloudFixtures.awsRoutes)
        let instances = try await inventory(["eu-west-1", "us-east-1"]).listInstances()
        XCTAssertEqual(instances.map(\.id), ["i-0aaa1111", "i-0ccc3333", "i-0ddd4444"], "terminated is left out")
        let web = instances[0]
        XCTAssertEqual(web.name, "web-1")
        XCTAssertEqual(web.region, "eu-west-1")
        XCTAssertEqual(web.publicAddress, "203.0.113.10")
        XCTAssertEqual(web.privateAddress, "10.0.1.10", "the instance's own, not an interface's")
        XCTAssertEqual(web.keyName, "deploy-key")
        XCTAssertEqual(web.username, "ubuntu")
        XCTAssertEqual(instances[1].username, "ec2-user")
        XCTAssertNil(instances[1].publicAddress)
        XCTAssertEqual(instances[1].state, "stopped")
        XCTAssertTrue(instances[2].isWindows)
        XCTAssertNil(instances[2].username)

        let requests = StubURLProtocol.requests
        XCTAssertEqual(requests.count, 4, "two pages, the images, and the empty region")
        XCTAssertTrue(requests[0].body.contains("Action=DescribeInstances&Version=2016-11-15"))
        XCTAssertTrue(requests[2].body.contains("ImageId.1=ami-amzn&ImageId.2=ami-ubuntu&ImageId.3=ami-win"))
        let authorization = requests[0].headers["Authorization"] ?? ""
        XCTAssertTrue(authorization.hasPrefix(
            "AWS4-HMAC-SHA256 Credential=AKIDEXAMPLE/20150830/eu-west-1/ec2/aws4_request, SignedHeaders=content-type;host;x-amz-date, Signature="))
        XCTAssertEqual(requests[0].headers["X-Amz-Date"], "20150830T123600Z")
        CloudFixtures.assertNoSecretLeaks()
    }

    func testARejectedKeySaysSo() async {
        StubURLProtocol.reset([
            .init(method: "POST", host: "ec2.eu-west-1.amazonaws.com", path: "/", matching: nil, status: 401,
                  body: CloudFixtures.ec2AuthFailure)
        ])
        do {
            _ = try await inventory(["eu-west-1"]).listInstances()
            XCTFail("wanted an error")
        } catch {
            XCTAssertEqual(error.displayMessage, "AWS did not accept this access key. Check the key ID and secret.")
            XCTAssertFalse(error.displayMessage.contains(CloudFixtures.awsSecret))
        }
    }

    func testABadRegionSendsNothing() async {
        StubURLProtocol.reset([])
        do {
            _ = try await inventory(["eu-west-1.evil.example.net/"]).listInstances()
            XCTFail("wanted an error")
        } catch {
            XCTAssertEqual(error as? CloudError, .invalidField("eu-west-1.evil.example.net/ is not a region name, such as us-east-1."))
        }
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
    }

    func testANetworkFailureNamesTheHost() async {
        StubURLProtocol.reset([])
        do {
            _ = try await inventory(["ap-south-1"]).listInstances()
            XCTFail("wanted an error")
        } catch {
            XCTAssertTrue(error.displayMessage.hasPrefix("Could not reach ec2.ap-south-1.amazonaws.com"), error.displayMessage)
        }
    }
}

final class DigitalOceanInventoryTests: XCTestCase {
    func testFollowsPagesOnlyOnDigitalOcean() async throws {
        StubURLProtocol.reset(CloudFixtures.doRoutes)
        let instances = try await DigitalOceanInventory(client: StubURLProtocol.client(), token: CloudFixtures.doToken)
            .listInstances()
        XCTAssertEqual(instances.map(\.name), ["api-1", "worker"])
        XCTAssertEqual(instances[0].id, "3164444")
        XCTAssertEqual(instances[0].publicAddress, "198.51.100.21")
        XCTAssertEqual(instances[0].privateAddress, "10.110.0.2")
        XCTAssertEqual(instances[0].region, "ams3")
        XCTAssertEqual(instances[0].username, "root")
        XCTAssertEqual(instances[0].image, "Ubuntu 24.04 (LTS) x64")
        XCTAssertEqual(instances[1].state, "off")
        let requests = StubURLProtocol.requests
        XCTAssertEqual(requests.count, 2, "the next link to another host is not followed")
        XCTAssertEqual(requests[0].headers["Authorization"], "Bearer \(CloudFixtures.doToken)")
        CloudFixtures.assertNoSecretLeaks()
    }

    func testABadTokenSaysSo() async {
        StubURLProtocol.reset([
            .init(method: "GET", host: "api.digitalocean.com", path: "/v2/droplets", matching: nil, status: 401,
                  body: #"{"id":"unauthorized","message":"Unable to authenticate you"}"#)
        ])
        do {
            _ = try await DigitalOceanInventory(client: StubURLProtocol.client(), token: "x").listInstances()
            XCTFail("wanted an error")
        } catch {
            XCTAssertEqual(error.displayMessage, "DigitalOcean did not accept this token. Make a new one with read access.")
        }
    }
}

final class AzureInventoryTests: XCTestCase {
    private func inventory() -> AzureInventory {
        AzureInventory(
            client: StubURLProtocol.client(), tenantId: "contoso.onmicrosoft.com", clientId: "app-client-id",
            clientSecret: CloudFixtures.azureSecret, subscriptionId: CloudFixtures.sub)
    }

    func testTokenThenVMsJoinedToTheirPublicIPs() async throws {
        StubURLProtocol.reset(CloudFixtures.azureRoutes)
        let instances = try await inventory().listInstances()
        XCTAssertEqual(instances.map(\.name), ["app-vm", "win-vm"])
        XCTAssertEqual(instances[0].publicAddress, "20.50.60.70", "joined by resource ID, whatever the case")
        XCTAssertEqual(instances[0].privateAddress, "10.1.0.4")
        XCTAssertEqual(instances[0].username, "azureuser")
        XCTAssertEqual(instances[0].region, "westeurope")
        XCTAssertNil(instances[1].publicAddress)
        XCTAssertEqual(instances[1].privateAddress, "10.1.0.5")
        XCTAssertTrue(instances[1].isWindows)

        let requests = StubURLProtocol.requests
        XCTAssertEqual(requests.count, 4, "the next link to another host is not followed")
        let form = requests[0].body
        XCTAssertTrue(form.contains("grant_type=client_credentials"))
        XCTAssertTrue(form.contains("client_id=app-client-id"))
        XCTAssertTrue(form.contains("scope=https%3A%2F%2Fmanagement.azure.com%2F.default"))
        XCTAssertEqual(requests[1].headers["Authorization"], "Bearer eyJ0eXAi.example.token")
        XCTAssertTrue(requests[1].url.query?.contains("api-version=") == true)
        CloudFixtures.assertNoSecretLeaks()
    }

    func testABadSecretSaysSoWithoutTheTrace() async {
        StubURLProtocol.reset([
            .init(method: "POST", host: "login.microsoftonline.com", path: "/contoso.onmicrosoft.com/oauth2/v2.0/token",
                  matching: nil, status: 401, body: CloudFixtures.azureBadClient)
        ])
        do {
            _ = try await inventory().listInstances()
            XCTFail("wanted an error")
        } catch {
            XCTAssertEqual(error.displayMessage, "Azure did not accept this client ID and secret.")
        }
    }

    func testATenantThatIsNotAnIdSendsNothing() async {
        StubURLProtocol.reset([])
        let bad = AzureInventory(
            client: StubURLProtocol.client(), tenantId: "evil.example.net/x?", clientId: "c", clientSecret: "s",
            subscriptionId: CloudFixtures.sub)
        do {
            _ = try await bad.listInstances()
            XCTFail("wanted an error")
        } catch {
            XCTAssertEqual(error as? CloudError, .invalidField("The tenant ID is not valid."))
        }
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
    }
}

final class CloudUsernameTests: XCTestCase {
    func testGuesses() {
        XCTAssertEqual(CloudUsernames.guess("ubuntu/images/hvm-ssd/ubuntu-noble-24.04"), "ubuntu")
        XCTAssertEqual(CloudUsernames.guess("debian-12-amd64-20240101"), "admin")
        XCTAssertEqual(CloudUsernames.guess("amzn2-ami-hvm-2.0"), "ec2-user")
        XCTAssertEqual(CloudUsernames.guess("RHEL-9.3.0_HVM"), "ec2-user")
        XCTAssertEqual(CloudUsernames.guess("CentOS Stream 9"), "centos")
        XCTAssertNil(CloudUsernames.guess("my-golden-image"))
        XCTAssertNil(CloudUsernames.guess(nil))
    }
}

@MainActor
final class CloudAccountTests: XCTestCase {
    func testCredentialsGoToTheSecretStoreAndAreDeletedWithTheAccount() throws {
        let secrets = MemorySecretStore()
        let defaults = MemoryPreferences()
        let store = CloudAccountStore(defaults: defaults, secrets: secrets)
        let account = CloudAccount(provider: .aws, name: "Prod", regions: ["eu-west-1"])
        let credentials = CloudCredentials.aws(accessKeyId: "AKIDEXAMPLE", secretAccessKey: CloudFixtures.awsSecret)
        try store.add(account, credentials: credentials)

        XCTAssertNotNil(try secrets.get(key: "cloud_credentials.\(account.id)"))
        let saved = String(decoding: defaults.object(forKey: CloudAccountStore.preferencesKey) as? Data ?? Data(), as: UTF8.self)
        XCTAssertTrue(saved.contains("Prod"))
        XCTAssertFalse(saved.contains(CloudFixtures.awsSecret), "preferences hold no secret")
        XCTAssertFalse(saved.contains("AKIDEXAMPLE"))
        XCTAssertEqual(try store.credentials(for: account), credentials)
        XCTAssertEqual("\(credentials)", "AWS access key")
        XCTAssertFalse(String(reflecting: credentials).contains(CloudFixtures.awsSecret))

        // A second store on the same preferences finds the account.
        XCTAssertEqual(CloudAccountStore(defaults: defaults, secrets: secrets).accounts, [account])

        try store.remove(account.id)
        XCTAssertNil(try secrets.get(key: "cloud_credentials.\(account.id)"))
        XCTAssertTrue(store.accounts.isEmpty)
        XCTAssertThrowsError(try store.credentials(for: account))
    }

    func testTheFormChecksBeforeSaving() {
        var form = CloudAccountForm()
        XCTAssertEqual(form.problem, "Enter the access key ID and secret.")
        form.accessKeyId = "AKID"
        form.secretAccessKey = "s"
        form.regions = "eu-west-1, us-east-1 eu-west-1"
        XCTAssertNil(form.problem)
        XCTAssertEqual(form.make()?.0.regions, ["eu-west-1", "us-east-1"])
        XCTAssertEqual(form.make()?.0.name, "AWS")
        form.regions = "eu-west-1, eu_west_2"
        XCTAssertEqual(form.problem, "eu_west_2 is not a region name.")
        form.provider = .azure
        XCTAssertEqual(form.problem, "Enter the tenant, client ID, client secret and subscription.")
        form.tenantId = "contoso.onmicrosoft.com"
        form.clientId = "c"
        form.clientSecret = "s"
        form.subscriptionId = "../../x"
        XCTAssertEqual(form.problem, "The subscription ID is not valid.")
    }
}

@MainActor
final class CloudImportModelTests: XCTestCase {
    private func model(_ app: AppModel) -> CloudImportModel {
        CloudImportModel(
            store: CloudAccountStore(defaults: MemoryPreferences(), secrets: MemorySecretStore()),
            client: StubURLProtocol.client())
    }

    func testImportsIntoAccountAndRegionGroupsThenRefreshesAddresses() async throws {
        let app = try makeTestApp()
        try await app.createLocalVault()
        let cloud = model(app)
        var form = CloudAccountForm()
        form.name = "Prod"
        form.accessKeyId = "AKIDEXAMPLE"
        form.secretAccessKey = CloudFixtures.awsSecret
        form.regions = "eu-west-1"
        XCTAssertTrue(cloud.add(form))
        let account = try XCTUnwrap(cloud.selected)

        StubURLProtocol.reset(CloudFixtures.awsRoutes)
        await cloud.load(vault: app.vault)
        XCTAssertNil(cloud.error)
        XCTAssertEqual(cloud.instances.map(\.label), ["ad-1", "i-0ccc3333", "web-1"])
        XCTAssertEqual(cloud.chosenCount, 3, "the stopped one has a private address")

        cloud.chosen = ["i-0aaa1111", "i-0ccc3333"]
        cloud.importChosen(into: app.vault)
        XCTAssertEqual(cloud.status, "Imported 2 hosts, 2 groups and 2 identities.")
        let web = try XCTUnwrap(app.vault.hosts.first { $0.label == "web-1" })
        XCTAssertEqual(web.address, "203.0.113.10")
        XCTAssertEqual(web.tags, ["aws"])
        XCTAssertEqual(app.vault.identity(web.identityId)?.username, "ubuntu")
        XCTAssertEqual(app.vault.group(web.groupId)?.name, "eu-west-1")
        XCTAssertEqual(app.vault.groupPath(to: web.groupId).map(\.name), ["Prod", "eu-west-1"])
        XCTAssertEqual(web.cloudSource?.account, account.id)
        XCTAssertEqual(web.cloudSource?.instance, "i-0aaa1111")
        let stopped = try XCTUnwrap(app.vault.hosts.first { $0.label == "i-0ccc3333" })
        XCTAssertEqual(stopped.address, "10.0.1.20", "no public address, so the private one")
        XCTAssertFalse(cloud.canChoose(cloud.instances.first { $0.id == "i-0aaa1111" }!), "imported")

        // The machine got a new public address, and another went away.
        let moved = CloudFixtures.ec2PageOne.replacingOccurrences(of: "203.0.113.10", with: "203.0.113.99")
        let gone = CloudFixtures.ec2PageTwo.replacingOccurrences(of: "i-0ccc3333", with: "i-0eee5555")
        StubURLProtocol.reset([
            .init(method: "POST", host: "ec2.eu-west-1.amazonaws.com", path: "/", matching: "NextToken=page-two",
                  status: 200, body: gone),
            .init(method: "POST", host: "ec2.eu-west-1.amazonaws.com", path: "/", matching: "Action=DescribeInstances",
                  status: 200, body: moved),
            .init(method: "POST", host: "ec2.eu-west-1.amazonaws.com", path: "/", matching: "Action=DescribeImages",
                  status: 200, body: CloudFixtures.ec2Images),
        ])
        await cloud.load(vault: app.vault)
        XCTAssertEqual(cloud.status, "Updated 1 address. 1 imported host is no longer listed.")
        XCTAssertEqual(app.vault.hosts.first { $0.label == "web-1" }?.address, "203.0.113.99")
        XCTAssertEqual(app.vault.hosts.count, 2, "a host whose machine is gone stays")

        // Private addresses, chosen later, move the imported hosts over.
        cloud.setUsePrivateAddress(true, vault: app.vault)
        XCTAssertEqual(app.vault.hosts.first { $0.label == "web-1" }?.address, "10.0.1.10")
        CloudFixtures.assertNoSecretLeaks()
    }

    func testRemovingTheAccountDeletesItsCredentialsAndKeepsTheHosts() async throws {
        let app = try makeTestApp()
        try await app.createLocalVault()
        let secrets = MemorySecretStore()
        let cloud = CloudImportModel(
            store: CloudAccountStore(defaults: MemoryPreferences(), secrets: secrets), client: StubURLProtocol.client())
        var form = CloudAccountForm()
        form.provider = .digitalOcean
        form.token = CloudFixtures.doToken
        XCTAssertTrue(cloud.add(form))
        let account = try XCTUnwrap(cloud.selected)
        XCTAssertEqual(account.name, "DigitalOcean")
        StubURLProtocol.reset(CloudFixtures.doRoutes)
        await cloud.load(vault: app.vault)
        cloud.importChosen(into: app.vault)
        XCTAssertEqual(Set(app.vault.hosts.map(\.label)), ["api-1", "worker"])
        XCTAssertEqual(app.vault.hosts.first?.tags, ["do"])
        XCTAssertEqual(app.vault.identities.map(\.username), ["root"])

        cloud.remove(account.id)
        XCTAssertNil(try secrets.get(key: account.secretKey))
        XCTAssertNil(cloud.selected)
        XCTAssertTrue(cloud.instances.isEmpty)
        XCTAssertEqual(app.vault.hosts.count, 2)
    }
}
