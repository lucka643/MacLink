import CryptoKit
import XCTest

@testable import MacLink

final class LocalUpdateTests: XCTestCase {
  private let bundle = "com.example.App"
  private func manifest(_ bytes: Data) -> LocalRelease {
    LocalRelease(
      format: "maclink.local.v1", bundle: bundle, version: "1.2.3", build: 2, size: bytes.count,
      sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
  }
  func testPublisherAndTarget() throws {
    let signing = Curve25519.Signing.PrivateKey()
    let key = signing.publicKey.rawRepresentation
    let data = try JSONEncoder().encode(manifest(Data([1])))
    let signature = try signing.signature(for: data)
    XCTAssertEqual(
      try LocalRelease.verify(data, signature, key: key, bundle: bundle, current: 1).build, 2)
    XCTAssertThrowsError(
      try LocalRelease.verify(data + Data([32]), signature, key: key, bundle: bundle, current: 1))
    XCTAssertThrowsError(
      try LocalRelease.verify(data, signature, key: key, bundle: "other", current: 1))
    XCTAssertThrowsError(
      try LocalRelease.verify(data, signature, key: key, bundle: bundle, current: 2))
    XCTAssertThrowsError(
      try LocalRelease.verify(
        data, signature, key: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation,
        bundle: bundle, current: 1))
    let empty = try JSONEncoder().encode(manifest(Data()))
    XCTAssertThrowsError(
      try LocalRelease.verify(
        empty, signing.signature(for: empty), key: key, bundle: bundle, current: 1))
  }
  func testFramesAndDiscard() throws {
    let fm = FileManager.default
    let body = Data(repeating: 4, count: UpdateWire.chunk)
    let final = Data([1, 2, 3])
    let release = manifest(body + final)
    let id = UUID()
    let file = try LocalDownload(release, id, base: fm.temporaryDirectory)
    defer { file.discard() }
    XCTAssertFalse(try file.append(UpdateWire.packet(body, UUID(), 0)))
    XCTAssertThrowsError(try file.append(UpdateWire.packet(body, id, 1)))
    XCTAssertThrowsError(try file.append(UpdateWire.packet(final, id, 0)))
    XCTAssertTrue(try file.append(UpdateWire.packet(body, id, 0)))
    XCTAssertThrowsError(try file.append(UpdateWire.packet(body, id, 0)))
    XCTAssertThrowsError(try LocalInstaller.prepare(file, key: Data()))
    XCTAssertTrue(try file.append(UpdateWire.packet(final, id, 1)))
    XCTAssertEqual(try Data(contentsOf: file.archive), body + final)
    let bad = try LocalDownload(manifest(final), id, base: fm.temporaryDirectory)
    XCTAssertThrowsError(try bad.append(UpdateWire.packet(Data([3, 2, 1]), id, 0)))
    XCTAssertThrowsError(try LocalInstaller.prepare(bad, key: Data()))
    bad.discard()
    XCTAssertFalse(fm.fileExists(atPath: bad.directory.path))
  }
}
