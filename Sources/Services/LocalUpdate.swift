import AppKit
import CryptoKit
import Foundation
import Security

/// Manifest bytes are signed by the same publisher as the public appcast.
/// A trusted connection alone never authorises an install.
struct LocalRelease: Codable {
  let format: String
  let bundle: String
  let version: String
  let build, size: Int
  let sha256: String
  static let maxSize = 512 * 1024 * 1024

  static func verify(_ data: Data, _ signature: Data, key: Data, bundle: String, current: Int)
    throws -> Self
  {
    guard data.count <= 1024, signature.count == 64,
      try Curve25519.Signing.PublicKey(rawRepresentation: key).isValidSignature(
        signature, for: data)
    else { throw LocalUpdateError.signature }
    let meta = try JSONDecoder().decode(Self.self, from: data)
    guard meta.format == "maclink.local.v1", meta.bundle == bundle, meta.build > current,
      (1...maxSize).contains(meta.size),
      meta.version.range(of: #"^\d+\.\d+\.\d+$"#, options: .regularExpression) != nil,
      meta.sha256.range(of: #"^[a-f0-9]{64}$"#, options: .regularExpression) != nil
    else { throw LocalUpdateError.signature }
    return meta
  }
}
enum LocalUpdateError: Error { case signature, invalid, disk, unpack, app, path }
struct UpdateNote: Codable {
  enum Kind: String, Codable { case offer, request, cancel }
  let kind: Kind
  let transfer: UUID
  var manifest: Data?
  var signature: Data?
  var index: Int?
}

// Pull at most one window at a time, over the original authenticated peer connection.
enum UpdateWire {
  static let marker: UInt8 = 0xD2
  static let chunk = 60 * 1024, window = 16, header = 21
  static func packet(_ data: Data, _ token: UUID, _ index: Int) -> Data {
    var part = Data([marker])
    withUnsafeBytes(of: token.uuid) { part.append(contentsOf: $0) }
    withUnsafeBytes(of: UInt32(index).littleEndian) { part.append(contentsOf: $0) }
    part.append(data)
    return part
  }
}

final class LocalDownload {
  let release: LocalRelease, transfer: UUID, directory: URL, archive: URL
  private let file: FileHandle
  private var hash = SHA256()
  private(set) var index = 0, received = 0
  init(_ release: LocalRelease, _ transfer: UUID, base: URL) throws {
    self.release = release
    self.transfer = transfer
    directory = base.appendingPathComponent(UUID().uuidString)
    let fm = FileManager.default
    try fm.createDirectory(
      at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    archive = directory.appendingPathComponent("Update.zip")
    guard fm.createFile(atPath: archive.path, contents: nil, attributes: [.posixPermissions: 0o600])
    else { throw LocalUpdateError.disk }
    file = try FileHandle(forWritingTo: archive)
  }
  func append(_ data: Data) throws -> Bool {
    guard data.startIndex == 0, data.count > UpdateWire.header, data[0] == UpdateWire.marker,
      data[1..<17].elementsEqual(withUnsafeBytes(of: transfer.uuid) { Data($0) })
    else { return false }
    let i = data.withUnsafeBytes {
      Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 17, as: UInt32.self)))
    }
    guard i == index,
      data.count - UpdateWire.header == min(UpdateWire.chunk, release.size - received)
    else { throw LocalUpdateError.invalid }
    let body = data.dropFirst(UpdateWire.header)
    try file.write(contentsOf: body)
    hash.update(data: body)
    received += body.count
    index += 1
    if received == release.size {
      try file.close()
      guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == release.sha256 else {
        throw LocalUpdateError.signature
      }
    }
    return true
  }
  func discard() {
    try? file.close()
    try? FileManager.default.removeItem(at: directory)
  }
}

enum LocalInstaller {
  static let base = FileManager.default.urls(
    for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("io.github.lucka643.MacLink/LocalUpdates", isDirectory: true)

  static func validate(_ app: URL, _ release: LocalRelease, key: Data) throws {
    var code: SecStaticCode?
    guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
      SecStaticCodeCheckValidity(
        code, SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckNestedCode), nil)
        == errSecSuccess,
      let info = try PropertyListSerialization.propertyList(
        from: Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")), format: nil)
        as? [String: Any],
      info["CFBundleIdentifier"] as? String == release.bundle,
      info["CFBundleVersion"] as? String == String(release.build),
      info["CFBundleShortVersionString"] as? String == release.version,
      info["SUPublicEDKey"] as? String == key.base64EncodedString()
    else { throw LocalUpdateError.app }
  }

  // Only a verified archive may be opened. Keep extra resources outside Applications.
  static func prepare(_ download: LocalDownload, key: Data, base: URL = base) throws -> URL {
    guard download.received == download.release.size else { throw LocalUpdateError.invalid }
    let bytes = try Data(contentsOf: download.archive, options: .mappedIfSafe)
    guard
      SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined()
        == download.release.sha256
    else { throw LocalUpdateError.signature }
    let dir = download.directory.appendingPathComponent("Contents")
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    task.arguments = ["-x", "-k", download.archive.path, dir.path]
    task.standardOutput = FileHandle.nullDevice
    task.standardError = FileHandle.nullDevice
    try task.run()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else { throw LocalUpdateError.unpack }
    let app = dir.appendingPathComponent("MacLink.app")
    try validate(app, download.release, key: key)
    let fm = FileManager.default
    let resources = dir.appendingPathComponent("Resources")
    if fm.fileExists(atPath: resources.path) {
      let pending = base.appendingPathComponent("Resources-\(download.release.build)")
      if fm.fileExists(atPath: pending.path) {
        try fm.moveItem(at: pending, to: download.directory.appendingPathComponent("OldResources"))
      }
      try fm.moveItem(at: resources, to: pending)
      try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: pending.path)
    }
    return app
  }
  static func swap(_ incoming: URL, _ current: URL) throws {
    guard current.lastPathComponent == "MacLink.app", incoming.lastPathComponent == "MacLink.app",
      current.resolvingSymlinksInPath().standardizedFileURL.path
        == current.standardizedFileURL.path,
      renamex_np(incoming.path, current.path, UInt32(RENAME_SWAP)) == 0
    else { throw LocalUpdateError.path }
  }
}
