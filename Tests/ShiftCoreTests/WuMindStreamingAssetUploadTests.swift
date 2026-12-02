import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import ShiftCore

final class WuMindStreamingAssetUploadTests: XCTestCase {
    private actor Captured {
        var request: URLRequest?
        func set(_ r: URLRequest) { request = r }
    }

    private func tempFile(bytes: Int) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("upload-\(UUID().uuidString).bin")
        try Data((0..<bytes).map { UInt8($0 % 251) }).write(to: url)
        return url
    }

    func testUploadRequestCarriesContentLengthAndNoBufferedBody() throws {
        let client = WuMindGatewayClient()
        let req = try client.makeWorkAssetUploadRequest(
            gatewayURL: "https://worker.example", userToken: "fixture", workID: "WRK 1",
            contentLength: 4_096, mimeType: "video/mp4", kind: "asset"
        )
        XCTAssertEqual(req.httpMethod, "PUT")
        XCTAssertEqual(req.url?.absoluteString, "https://worker.example/v1/works/WRK%201/asset")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Content-Length"), "4096")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Content-Type"), "video/mp4")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
        XCTAssertNil(req.httpBody, "streamed uploads must not pre-buffer the asset in httpBody")

        let project = try client.makeWorkAssetUploadRequest(
            gatewayURL: "https://worker.example", userToken: "fixture", workID: "W",
            contentLength: 1, mimeType: "", kind: "project"
        )
        XCTAssertEqual(project.url?.query, "kind=project")
        XCTAssertEqual(project.value(forHTTPHeaderField: "Content-Type"), "application/octet-stream")
    }

    func testFileUploadSendsExactFileBytesAndDecodesResult() async throws {
        let file = try tempFile(bytes: 70_000)
        defer { try? FileManager.default.removeItem(at: file) }
        let captured = Captured()
        let client = WuMindGatewayClient(dataTransport: { request in
            await captured.set(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(#"{"ok":true,"workID":"W1","kind":"asset","sizeBytes":70000,"sha256":"abc","assetSyncState":"synced"}"#.utf8), response)
        }, streamTransport: { _, _, _ in XCTFail("Unexpected stream") })

        let result = try await client.uploadWorkAssetFile(
            gatewayURL: "https://worker.example", userToken: "fixture", workID: "W1",
            fileURL: file, mimeType: "image/png"
        )
        XCTAssertEqual(result.sizeBytes, 70_000)
        XCTAssertEqual(result.sha256, "abc")
        let sent = await captured.request
        XCTAssertEqual(sent?.httpBody, try Data(contentsOf: file))
        XCTAssertEqual(sent?.value(forHTTPHeaderField: "Content-Length"), "70000")
    }

    func testFileUploadMapsStorageUnconfiguredError() async throws {
        let file = try tempFile(bytes: 16)
        defer { try? FileManager.default.removeItem(at: file) }
        let client = WuMindGatewayClient(dataTransport: { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 503, httpVersion: nil, headerFields: nil)!
            return (Data(#"{"error":"object storage not configured","code":"object_storage_unconfigured"}"#.utf8), response)
        }, streamTransport: { _, _, _ in })
        do {
            _ = try await client.uploadWorkAssetFile(
                gatewayURL: "https://worker.example", userToken: "fixture", workID: "W1",
                fileURL: file, mimeType: "image/png"
            )
            XCTFail("expected failure")
        } catch let error as WuMindGatewayClient.GatewayError {
            XCTAssertNotNil(error.errorDescription)
        }
    }

    func testEmptyOrMissingFileIsRejectedBeforeNetwork() async throws {
        let empty = try tempFile(bytes: 0)
        defer { try? FileManager.default.removeItem(at: empty) }
        let client = WuMindGatewayClient(dataTransport: { _ in
            XCTFail("must not hit network")
            throw URLError(.badURL)
        }, streamTransport: { _, _, _ in })
        do {
            _ = try await client.uploadWorkAssetFile(
                gatewayURL: "https://worker.example", userToken: "t", workID: "W", fileURL: empty, mimeType: "x"
            )
            XCTFail("expected failure")
        } catch {}
        do {
            _ = try await client.uploadWorkAssetFile(
                gatewayURL: "https://worker.example", userToken: "t", workID: "W",
                fileURL: empty.appendingPathExtension("missing"), mimeType: "x"
            )
            XCTFail("expected failure")
        } catch {}
    }
}
