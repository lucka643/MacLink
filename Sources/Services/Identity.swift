import CryptoKit
import Foundation

/// A per-installation key. Discovery exposes only the public half, never device inventory.
struct MacIdentity {
  private let key: Curve25519.KeyAgreement.PrivateKey
  let publicName: String
  init(_ key: Curve25519.KeyAgreement.PrivateKey = .init()) {
    self.key = key
    publicName = Self.encode(key.publicKey.rawRepresentation)
  }
  static func load(in directory: URL) throws -> Self {
    try FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    let file = directory.appendingPathComponent("identity")
    if !FileManager.default.fileExists(atPath: file.path) {
      let newKey = Curve25519.KeyAgreement.PrivateKey()
      guard
        FileManager.default.createFile(
          atPath: file.path, contents: newKey.rawRepresentation,
          attributes: [.posixPermissions: 0o600])
      else { throw CocoaError(.fileWriteUnknown) }
    }
    return try Self(.init(rawRepresentation: Data(contentsOf: file)))
  }
  static func load() throws -> Self {
    let root = try FileManager.default.url(
      for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    return try load(
      in: root.appendingPathComponent(Bundle.main.bundleIdentifier ?? "MacLink", isDirectory: true))
  }
  private static func encode(_ data: Data) -> String {
    data.base64EncodedString().replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "=", with: "")
  }
  static func peerID(_ name: String) -> String {
    SHA256.hash(data: Data(name.utf8)).prefix(16).map { String(format: "%02X", $0) }.joined()
  }
  static func label(_ name: String) -> String {
    let id = peerID(name)
    return String(id.prefix(6)) + " " + String(id.dropFirst(6).prefix(6))
  }
  static func peerKey(_ name: String) -> Curve25519.KeyAgreement.PublicKey? {
    guard name.utf8.count == 43,
      let data = Data(
        base64Encoded: name.replacingOccurrences(of: "_", with: "/").replacingOccurrences(
          of: "-", with: "+") + "="),
      Self.encode(data) == name
    else { return nil }
    return try? .init(rawRepresentation: data)
  }
  func sharedKey(for name: String) -> String? {
    guard name != publicName, let other = Self.peerKey(name),
      let shared = try? key.sharedSecretFromKeyAgreement(with: other)
    else { return nil }
    let pair = [publicName, name].sorted().joined(separator: "/")
    let psk = shared.hkdfDerivedSymmetricKey(
      using: SHA256.self, salt: Data("MacLink / TLS PSK / v2".utf8), sharedInfo: Data(pair.utf8),
      outputByteCount: 32)
    return psk.withUnsafeBytes { Self.encode(Data($0)) }
  }
}
