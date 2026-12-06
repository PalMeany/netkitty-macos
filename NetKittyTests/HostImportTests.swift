import XCTest

@testable import NetKittyLogic

/// Exports as the other clients write them. Kept in code, not files: a test binary that
/// reads files next to the checkout can raise a privacy prompt.
enum ImportFixtures {
    static let putty = #"""
        Windows Registry Editor Version 5.00

        [HKEY_CURRENT_USER\Software\SimonTatham\PuTTY\Sessions]

        [HKEY_CURRENT_USER\Software\SimonTatham\PuTTY\Sessions\Default%20Settings]
        "HostName"=""
        "PortNumber"=dword:00000016

        [HKEY_CURRENT_USER\Software\SimonTatham\PuTTY\Sessions\Web%20Server%20%231]
        "Present"=dword:00000001
        "HostName"="web1.example.com"
        "LogFileName"="putty.log"
        "Protocol"="ssh"
        "PortNumber"=dword:00000016
        "UserName"="deploy"
        "PublicKeyFile"="C:\\Users\\me\\keys\\deploy.ppk"
        "AgentFwd"=dword:00000001
        "ProxyMethod"=dword:00000002
        "ProxyHost"="socks.example.com"
        "ProxyPort"=dword:00000438
        "ProxyUsername"="proxyuser"
        "ProxyPassword"="never-imported"

        [HKEY_CURRENT_USER\Software\SimonTatham\PuTTY\Sessions\db]
        "HostName"="admin@10.0.0.5"
        "Protocol"="ssh"
        "PortNumber"=dword:000008ae
        "UserName"=""
        "ProxyMethod"=dword:00000000
        "ProxyHost"="proxy"

        [HKEY_CURRENT_USER\Software\SimonTatham\PuTTY\Sessions\switch]
        "HostName"="192.0.2.50"
        "Protocol"="telnet"
        "PortNumber"=dword:00000017

        [HKEY_CURRENT_USER\Software\SimonTatham\PuTTY\Sessions\console]
        "HostName"=""
        "Protocol"="serial"
        "SerialLine"="COM3"
        "SerialSpeed"=dword:00002580

        [HKEY_CURRENT_USER\Software\SimonTatham\PuTTY\Sessions\empty]
        "HostName"=""
        "Protocol"="ssh"

        """#

    static let mobaXterm = #"""
        [Bookmarks]
        SubRep=
        ImgNum=42
        bastion=#109#0%198.51.100.7%22%ec2-user%%-1%-1%%%22%%0%0%0%_ProfileDir_\.ssh\bastion.pem%%-1%0%0%0%%1080%%0%0%1#MobaFont%10%0%0%-1%15%236,236,236%30,30,30%180,180,180%0%-1%0%%xterm%-1%-1%_Std_Colors_0_%80%24%0%1%-1%<none>%%0%0%-1#0# #-1

        [Bookmarks_1]
        SubRep=Production\Web
        ImgNum=41
        web-1=#109#0%10.1.0.11%2222%www%%-1%-1%%%%%0%0%0%%%-1%0%0%0%%1080%%0%0%1#MobaFont%10%0%0%-1%15%236,236,236%30,30,30%180,180,180%0%-1%0%%xterm%-1%-1%_Std_Colors_0_%80%24%0%1%-1%<none>%%0%0%-1#0# #-1
        router=#98#1%192.0.2.1%23%%%2%%%%%0%0%%1080%#MobaFont%10%0%0%-1%15%236,236,236%30,30,30%180,180,180%0%-1%0%%xterm%-1%-1%_Std_Colors_0_%80%24%0%1%-1%<none>%%0%0%-1#0# #-1
        desktop=#91#4%192.0.2.9%3389%admin%0%-1%-1%0%0%0%0%-1%0%0%0%0%0%0%-1%0%-1%0%0%0%%%#MobaFont%10%0%0%-1%15%236,236,236%30,30,30%180,180,180%0%-1%0%%xterm%-1%-1%_Std_Colors_0_%80%24%0%1%-1%<none>%%0%0%-1#0# #-1

        [Bookmarks_2]
        SubRep=Production
        ImgNum=41
        db=#109#0%db.internal%22%postgres%%-1%-1%%%%%0%0%0%%%-1%0%0%0%%1080%%0%0%1#MobaFont#0# #-1

        [Misc]
        Something=#109#0%ignored%22

        """#

    static let secureCRT = #"""
        <?xml version="1.0" encoding="UTF-8"?>
        <VanDyke version="3.0">
          <key name="Sessions">
            <key name="Default">
              <string name="Hostname"></string>
              <string name="Protocol Name">SSH2</string>
            </key>
            <key name="__FolderData__">
              <string name="Folder List">Production</string>
            </key>
            <key name="Production">
              <key name="Web">
                <key name="web-1">
                  <string name="Hostname">10.2.0.11</string>
                  <string name="Username">deploy</string>
                  <string name="Protocol Name">SSH2</string>
                  <dword name="[SSH2] Port">2200</dword>
                  <string name="Identity Filename V2">C:\keys\id_ed25519::rawkey</string>
                  <string name="Firewall Name">None</string>
                </key>
              </key>
              <key name="db &amp; cache">
                <string name="Hostname">10.2.0.20</string>
                <string name="Username">root</string>
                <string name="Protocol Name">SSH2</string>
                <dword name="[SSH2] Port">22</dword>
              </key>
            </key>
            <key name="lab switch">
              <string name="Hostname">192.0.2.60</string>
              <string name="Protocol Name">Telnet</string>
              <dword name="Port">23</dword>
            </key>
          </key>
        </VanDyke>
        """#

    static let csv = """
        Name,Host,Port,User,Folder,Tags
        web-1,203.0.113.10,22,ubuntu,Production/Web,nginx;web
        "db, primary",db.example.com,2222,postgres,Production,database
        bare,ops@198.51.100.4:2022,,,,
        ,,,,,
        bad port,192.0.2.4,ssh,,,

        """
}

final class PuttyImportTests: XCTestCase {
    func testReadsSessionsAndLeavesOutDefaultsAndEmpty() {
        let parse = PuttyImport.parse(ImportFixtures.putty)
        XCTAssertEqual(parse.hosts.map(\.label), ["Web Server #1", "db", "switch", "console"])
        XCTAssertEqual(parse.skipped, 1, "the session with no host name")
    }

    func testFieldsComeAcross() throws {
        let web = try XCTUnwrap(PuttyImport.parse(ImportFixtures.putty).hosts.first)
        XCTAssertEqual(web.address, "web1.example.com")
        XCTAssertEqual(web.port, 22)
        XCTAssertEqual(web.username, "deploy")
        XCTAssertEqual(web.keyFile, #"C:\Users\me\keys\deploy.ppk"#)
        XCTAssertTrue(web.agentForwarding)
        XCTAssertEqual(web.proxy?.kind, "socks5")
        XCTAssertEqual(web.proxy?.host, "socks.example.com")
        XCTAssertEqual(web.proxy?.port, 1080)
        XCTAssertEqual(web.proxy?.username, "proxyuser")
        XCTAssertNil(web.proxy?.password, "passwords are never imported")
        XCTAssertTrue(web.remarks.contains("The proxy password was not imported."))
    }

    func testUserInHostNameAndHexPort() throws {
        let db = try XCTUnwrap(PuttyImport.parse(ImportFixtures.putty).hosts.first { $0.label == "db" })
        XCTAssertEqual(db.address, "10.0.0.5")
        XCTAssertEqual(db.username, "admin")
        XCTAssertEqual(db.port, 2222)
        XCTAssertNil(db.proxy, "ProxyMethod 0 is no proxy, whatever ProxyHost says")
    }

    func testOtherProtocols() {
        let hosts = PuttyImport.parse(ImportFixtures.putty).hosts
        XCTAssertEqual(hosts.first { $0.label == "switch" }?.protocolKind, .telnet)
        let console = hosts.first { $0.label == "console" }
        XCTAssertEqual(console?.protocolKind, .serial)
        XCTAssertEqual(console?.address, "COM3")
        XCTAssertEqual(console?.port, 0)
    }

    func testRegExportIsUTF16WithAMark() throws {
        var data = Data([0xFF, 0xFE])
        data.append(ImportFixtures.putty.replacingOccurrences(of: "\n", with: "\r\n").data(using: .utf16LittleEndian)!)
        let parse = try HostImportSource.putty.parse(data)
        XCTAssertEqual(parse.hosts.count, 4)
    }

    func testAFileWithNoSessionsSaysSo() {
        XCTAssertThrowsError(try HostImportSource.putty.parse(Data("hello".utf8))) { error in
            XCTAssertEqual(error as? HostImportError, .nothingFound("PuTTY"))
        }
    }
}

final class MobaXtermImportTests: XCTestCase {
    func testSessionsAndFolders() {
        let parse = MobaXtermImport.parse(ImportFixtures.mobaXterm)
        XCTAssertEqual(parse.hosts.map(\.label), ["bastion", "web-1", "router", "desktop", "db"])
        XCTAssertEqual(parse.hosts.map(\.groupPath), [[], ["Production", "Web"], ["Production", "Web"], ["Production", "Web"], ["Production"]])
        XCTAssertEqual(parse.skipped, 0)
    }

    func testFields() throws {
        let hosts = MobaXtermImport.parse(ImportFixtures.mobaXterm).hosts
        let bastion = try XCTUnwrap(hosts.first)
        XCTAssertEqual(bastion.address, "198.51.100.7")
        XCTAssertEqual(bastion.port, 22)
        XCTAssertEqual(bastion.username, "ec2-user")
        XCTAssertEqual(bastion.protocolKind, .ssh)
        XCTAssertEqual(bastion.keyFile, #"_ProfileDir_\.ssh\bastion.pem"#)
        let web = try XCTUnwrap(hosts.first { $0.label == "web-1" })
        XCTAssertEqual(web.port, 2222)
        XCTAssertEqual(web.username, "www")
        XCTAssertNil(web.keyFile)
        XCTAssertEqual(hosts.first { $0.label == "router" }?.protocolKind, .telnet)
        XCTAssertEqual(hosts.first { $0.label == "router" }?.username, nil)
        XCTAssertEqual(hosts.first { $0.label == "desktop" }?.protocolKind, .rdp)
    }
}

final class SecureCRTImportTests: XCTestCase {
    func testSessionsInFolders() throws {
        let parse = try SecureCRTImport.parse(Data(ImportFixtures.secureCRT.utf8))
        XCTAssertEqual(parse.hosts.map(\.label), ["web-1", "db & cache", "lab switch"])
        XCTAssertEqual(parse.hosts.map(\.groupPath), [["Production", "Web"], ["Production"], []])
    }

    func testFields() throws {
        let hosts = try SecureCRTImport.parse(Data(ImportFixtures.secureCRT.utf8)).hosts
        XCTAssertEqual(hosts[0].address, "10.2.0.11")
        XCTAssertEqual(hosts[0].port, 2200)
        XCTAssertEqual(hosts[0].username, "deploy")
        XCTAssertEqual(hosts[0].keyFile, #"C:\keys\id_ed25519"#)
        XCTAssertTrue(hosts[0].remarks.isEmpty, "Firewall None is no firewall")
        XCTAssertEqual(hosts[2].protocolKind, .telnet)
        XCTAssertEqual(hosts[2].port, 23)
    }

    func testNotXML() {
        XCTAssertThrowsError(try HostImportSource.secureCRT.parse(Data("label,address".utf8)))
    }
}

final class CSVHostImportTests: XCTestCase {
    func testHeaderByNameAndQuotedCells() {
        let parse = CSVHostImport.parse(ImportFixtures.csv)
        XCTAssertEqual(parse.hosts.map(\.label), ["web-1", "db, primary", "bare"])
        XCTAssertEqual(parse.skipped, 1, "the row whose port is not a number; the blank row is not counted")
        let web = parse.hosts[0]
        XCTAssertEqual(web.address, "203.0.113.10")
        XCTAssertEqual(web.username, "ubuntu")
        XCTAssertEqual(web.groupPath, ["Production", "Web"])
        XCTAssertEqual(web.tags, ["nginx", "web"])
        XCTAssertEqual(parse.hosts[1].port, 2222)
    }

    func testUserAndPortInTheAddress() {
        let bare = CSVHostImport.parse(ImportFixtures.csv).hosts[2]
        XCTAssertEqual(bare.address, "198.51.100.4")
        XCTAssertEqual(bare.port, 2022)
        XCTAssertEqual(bare.username, "ops")
    }

    func testNoHeaderTakesTheTemplateOrder() {
        let parse = CSVHostImport.parse("web,192.0.2.1,2200,root,Lab,a;b\n")
        XCTAssertEqual(parse.hosts.first?.label, "web")
        XCTAssertEqual(parse.hosts.first?.port, 2200)
        XCTAssertEqual(parse.hosts.first?.groupPath, ["Lab"])
    }

    func testSemicolonFiles() {
        let parse = CSVHostImport.parse("label;address;port\nweb;192.0.2.1;22\n")
        XCTAssertEqual(parse.hosts.first?.address, "192.0.2.1")
    }

    func testIPv6StaysWhole() {
        let parse = CSVHostImport.parse("label,address\nv6,2001:db8::1\n")
        XCTAssertEqual(parse.hosts.first?.address, "2001:db8::1")
        XCTAssertEqual(parse.hosts.first?.port, 22)
    }

    func testTheTemplateImports() throws {
        let parse = try HostImportSource.csv.parse(Data(CSVHostImport.template.utf8))
        XCTAssertEqual(parse.hosts.count, 2)
        XCTAssertEqual(parse.skipped, 0)
    }

    func testQuotesAndLineBreaksInCells() {
        let rows = CSVHostImport.rows("a,\"b \"\"q\"\"\",\"c\nd\"\r\ne,f\n")
        XCTAssertEqual(rows, [["a", "b \"q\"", "c\nd"], ["e", "f"]])
    }
}

@MainActor
final class HostImportPlanTests: XCTestCase {
    func testDuplicatesAndOtherProtocolsStartUnticked() {
        let parse = PuttyImport.parse(ImportFixtures.putty)
        let existing: Set = [HostImportKey(address: "WEB1.example.com", port: 22, username: "deploy")]
        let plan = HostImportPlan.build(parse, source: .putty, existing: existing)
        XCTAssertEqual(plan.candidates.map(\.isIncluded), [false, true, false, false])
        XCTAssertEqual(plan.candidates[0].note, "Already in your vault.")
        XCTAssertEqual(plan.candidates[2].note, "Telnet. NetKitty connects over SSH only.")
        XCTAssertFalse(plan.candidates[3].canInclude, "a serial line has nothing to connect to")
        XCTAssertEqual(plan.summary, "4 hosts found, 1 already in your vault, 1 entry with no address.")
    }

    func testTheSameHostTwiceInOneFileIsADuplicate() {
        let parse = CSVHostImport.parse("label,address,username\na,192.0.2.1,root\nb,192.0.2.1,root\nc,192.0.2.1,admin\n")
        let plan = HostImportPlan.build(parse, source: .csv, existing: [])
        XCTAssertEqual(plan.candidates.map(\.isDuplicate), [false, true, false])
    }

    func testAKeyFileIsNotedByName() {
        let plan = HostImportPlan.build(PuttyImport.parse(ImportFixtures.putty), source: .putty, existing: [])
        XCTAssertEqual(plan.candidates[0].note, "Uses the key file deploy.ppk. Add the key in Keychain.")
        XCTAssertNil(plan.candidates[1].note)
    }

    func testTheFlowGoesFromFileToReviewToDone() async throws {
        let app = try makeTestApp()
        try await app.createLocalVault()
        let flow = HostImportFlow()
        flow.source = .csv
        flow.load(Data("nothing here\n".utf8), fileName: "x.csv", existing: [])
        XCTAssertEqual(flow.step, .source)
        XCTAssertEqual(flow.error, "No hosts found. Check that this is a CSV export.")
        flow.load(Data(CSVHostImport.template.utf8), fileName: "hosts.csv", existing: [])
        XCTAssertEqual(flow.step, .review)
        XCTAssertNil(flow.error)
        flow.importSelected(into: app.vault, under: nil)
        XCTAssertEqual(flow.step, .done)
        XCTAssertEqual(flow.result?.hosts, 2)
        XCTAssertEqual(Set(app.vault.hosts.map(\.label)), ["web-1", "db"])
        XCTAssertEqual(Set(app.vault.hosts.flatMap(\.tags)), ["nginx", "web", "database"])
        flow.startOver()
        XCTAssertEqual(flow.step, .source)
    }

    func testTickingAll() {
        var plan = HostImportPlan.build(PuttyImport.parse(ImportFixtures.putty), source: .putty, existing: [])
        plan.setAll(true)
        XCTAssertEqual(plan.selected.count, 3, "everything but the serial line")
        plan.setIncluded(3, true)
        XCTAssertEqual(plan.selected.count, 3)
        plan.setAll(false)
        XCTAssertTrue(plan.selected.isEmpty)
    }

    func testApplyMakesGroupsAndUsernameOnlyIdentities() async throws {
        let app = try makeTestApp()
        try await app.createLocalVault()
        // An identity with a password is not reused: the import knows only the username.
        var withPassword = IdentityRecord.draft()
        withPassword.label = "postgres (pw)"
        withPassword.username = "postgres"
        withPassword.password = "secret"
        try app.vault.save(withPassword)
        var existingGroup = GroupRecord.draft()
        existingGroup.name = "production"
        let productionId = try app.vault.save(existingGroup)

        let parse = try SecureCRTImport.parse(Data(ImportFixtures.secureCRT.utf8))
        var plan = HostImportPlan.build(parse, source: .secureCRT, existing: HostImportKey.existing(in: app.vault))
        plan.setIncluded(2, true)
        let result = try plan.apply(to: app.vault)
        XCTAssertEqual(result, HostImportResult(hosts: 3, groups: 1, identities: 2))
        XCTAssertEqual(result.summary, "Imported 3 hosts, 1 group and 2 identities.")

        let web = try XCTUnwrap(app.vault.hosts.first { $0.label == "web-1" })
        XCTAssertEqual(web.port, 2200)
        XCTAssertEqual(app.vault.group(web.groupId)?.name, "Web")
        XCTAssertEqual(app.vault.group(web.groupId)?.parentId, productionId, "the existing group, matched without case")
        XCTAssertEqual(app.vault.identity(web.identityId)?.username, "deploy")
        XCTAssertNil(app.vault.identity(web.identityId)?.password)
        XCTAssertTrue(web.notes?.contains(#"C:\keys\id_ed25519"#) == true)
        XCTAssertEqual(ExtraFields.string(HostRecord.importSourceKey, in: web.extraJson), "securecrt")
        let db = try XCTUnwrap(app.vault.hosts.first { $0.label == "db & cache" })
        XCTAssertEqual(db.groupId, productionId)
        let telnet = try XCTUnwrap(app.vault.hosts.first { $0.label == "lab switch" })
        XCTAssertEqual(telnet.tags, ["telnet"])
        XCTAssertNil(telnet.identityId)

        // Importing again finds every host already there.
        let again = HostImportPlan.build(parse, source: .secureCRT, existing: HostImportKey.existing(in: app.vault))
        XCTAssertTrue(again.candidates.allSatisfy(\.isDuplicate))
        XCTAssertTrue(again.selected.isEmpty)
    }

    func testApplyReusesAUsernameOnlyIdentityAndKeepsTheProxy() async throws {
        let app = try makeTestApp()
        try await app.createLocalVault()
        var deploy = IdentityRecord.draft()
        deploy.label = "deploy"
        deploy.username = "deploy"
        let deployId = try app.vault.save(deploy)
        let plan = HostImportPlan.build(PuttyImport.parse(ImportFixtures.putty), source: .putty, existing: [])
        let result = try plan.apply(to: app.vault)
        XCTAssertEqual(result.hosts, 2)
        XCTAssertEqual(result.identities, 1, "admin is new, deploy is reused")
        let web = try XCTUnwrap(app.vault.hosts.first { $0.label == "Web Server #1" })
        XCTAssertEqual(web.identityId, deployId)
        XCTAssertEqual(web.proxy?.kind, "socks5")
        XCTAssertTrue(web.agentForwarding)
        XCTAssertEqual(app.vault.identities.count, 2)
    }
}
