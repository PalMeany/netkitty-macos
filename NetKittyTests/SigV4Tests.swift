import CryptoKit
import XCTest

@testable import NetKittyLogic

/// AWS's published Signature Version 4 examples: the aws-sig-v4-test-suite cases and the
/// worked IAM example in the AWS General Reference. Example credentials only.
final class SigV4Tests: XCTestCase {
    private let suite = SigV4.Credentials(
        accessKeyId: "AKIDEXAMPLE", secretAccessKey: "wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY")

    func testGetVanilla() {
        let signed = SigV4.sign(
            method: "GET", url: URL(string: "https://example.amazonaws.com/")!,
            headers: ["Host": "example.amazonaws.com", "X-Amz-Date": "20150830T123600Z"], body: Data(),
            credentials: suite, region: "us-east-1", service: "service", amzDate: "20150830T123600Z")
        XCTAssertEqual(
            signed.canonicalRequest,
            """
            GET
            /

            host:example.amazonaws.com
            x-amz-date:20150830T123600Z

            host;x-amz-date
            e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855
            """)
        XCTAssertEqual(
            signed.stringToSign,
            """
            AWS4-HMAC-SHA256
            20150830T123600Z
            20150830/us-east-1/service/aws4_request
            bb579772317eb040ac9ed261061d46c1f17a8133879d6129b6e1c25292927e63
            """)
        XCTAssertEqual(
            signed.authorization,
            "AWS4-HMAC-SHA256 Credential=AKIDEXAMPLE/20150830/us-east-1/service/aws4_request, "
                + "SignedHeaders=host;x-amz-date, "
                + "Signature=5fa00fa31553b73ebf1942676e86291e8372ff2a2260956d9b8aae1d763fbf31")
    }

    func testGetVanillaQueryOrderKeyCase() {
        let signed = SigV4.sign(
            method: "GET", url: URL(string: "https://example.amazonaws.com/?Param2=value2&Param1=value1")!,
            headers: ["Host": "example.amazonaws.com", "X-Amz-Date": "20150830T123600Z"], body: Data(),
            credentials: suite, region: "us-east-1", service: "service", amzDate: "20150830T123600Z")
        XCTAssertTrue(signed.canonicalRequest.contains("\nParam1=value1&Param2=value2\n"))
        XCTAssertEqual(signed.signature, "b97d918cfa904a5beff61c982a1b6f458b799221646efd99d3219ec94cdf2500")
    }

    func testPostFormBody() {
        let signed = SigV4.sign(
            method: "POST", url: URL(string: "https://example.amazonaws.com/")!,
            headers: [
                "Content-Type": "application/x-www-form-urlencoded", "Host": "example.amazonaws.com",
                "X-Amz-Date": "20150830T123600Z",
            ],
            body: Data("Param1=value1".utf8), credentials: suite, region: "us-east-1", service: "service",
            amzDate: "20150830T123600Z")
        XCTAssertEqual(signed.signature, "ff11897932ad3f4e8b18135d722051e5ac45fc38421b1da7b9d196a0fe09473a")
    }

    /// The IAM ListUsers example from "Signing AWS requests with Signature Version 4".
    func testIAMListUsersExample() {
        let signed = SigV4.sign(
            method: "GET", url: URL(string: "https://iam.amazonaws.com/?Action=ListUsers&Version=2010-05-08")!,
            headers: [
                "Content-Type": "application/x-www-form-urlencoded; charset=utf-8",
                "Host": "iam.amazonaws.com", "X-Amz-Date": "20150830T123600Z",
            ],
            body: Data(), credentials: suite, region: "us-east-1", service: "iam", amzDate: "20150830T123600Z")
        XCTAssertTrue(signed.stringToSign.hasSuffix(
            "f536975d06c0309214f805bb90ccff089219ecd68b2577efef23edd43b7e1a59"))
        XCTAssertEqual(signed.signature, "5d672d79c15b13162d9279b0855cfba6789a8edb4c82c400e06b5924a6f2b5d7")
    }

    func testDerivedSigningKey() {
        let key = SigV4.signingKey(
            secret: "wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY", dateStamp: "20120215", region: "us-east-1",
            service: "iam")
        let hex = key.withUnsafeBytes { Data($0) }.map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "f4780e2d9f65fa895f9c67b32ce1baf0b0d8a43505a000a1a9e090d414db404d")
    }

    func testAmzDateIsUTC() {
        XCTAssertEqual(SigV4.amzDate(Date(timeIntervalSince1970: 1_440_938_160)), "20150830T123600Z")
    }

    func testQueryRequestCarriesTheSignatureNotTheSecret() {
        let request = SigV4.queryRequest(
            endpoint: URL(string: "https://ec2.eu-west-1.amazonaws.com/")!,
            form: [("Action", "DescribeInstances"), ("Version", "2016-11-15")], credentials: suite,
            region: "eu-west-1", service: "ec2", date: Date(timeIntervalSince1970: 1_440_938_160))
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Amz-Date"), "20150830T123600Z")
        let authorization = request.value(forHTTPHeaderField: "Authorization") ?? ""
        XCTAssertTrue(authorization.hasPrefix(
            "AWS4-HMAC-SHA256 Credential=AKIDEXAMPLE/20150830/eu-west-1/ec2/aws4_request, "
                + "SignedHeaders=content-type;host;x-amz-date, Signature="))
        let everything = "\(request.allHTTPHeaderFields ?? [:]) \(String(decoding: request.httpBody ?? Data(), as: UTF8.self))"
        XCTAssertFalse(everything.contains(suite.secretAccessKey))
        XCTAssertFalse("\(suite)".contains(suite.secretAccessKey))
    }
}
