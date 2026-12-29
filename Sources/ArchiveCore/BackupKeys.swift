import CommonCrypto
import CryptoKit
import Foundation
import SQLite3

/// Opens an encrypted backup with its password. The format is undocumented, see the spec.
struct BackupKeys {
    private let classKeys: [UInt32: SymmetricKey]
    private let manifestKey: SymmetricKey

    /// Apple makes this slow on purpose: expect a few seconds.
    init(backup: URL, password: String) throws {
        let data = try Data(contentsOf: backup.appending(path: "Manifest.plist"))
        guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let keyBag = plist["BackupKeyBag"] as? Data, let wrappedManifestKey = plist["ManifestKey"] as? Data,
              let classes = try Self.unlock(keyBag, password: password)
        else { throw Self.damaged }
        classKeys = classes
        manifestKey = try Self.unwrap(wrappedManifestKey, with: classes)
    }

    func decryptManifest(_ source: URL, to destination: URL) throws {
        try Data().write(to: destination)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        try Self.decrypt(source, key: manifestKey.withUnsafeBytes { Data($0) }, isPadded: false) {
            try output.write(contentsOf: $0)
        }
    }

    /// From the `file` column of Manifest.db. Nil for an empty file, which is not encrypted.
    func fileKey(in record: Data) throws -> Data? {
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: record)
        unarchiver.setClass(BackupFileRecord.self, forClassName: "MBFile")
        guard let file = unarchiver.decodeObject(of: BackupFileRecord.self, forKey: NSKeyedArchiveRootObjectKey)
        else { throw Self.damaged }
        return try file.key.map { try Self.unwrap($0, with: classKeys).withUnsafeBytes { Data($0) } }
    }

    private static let damaged = ImportError.unreadable(code: SQLITE_CORRUPT)

    // MARK: - Keys

    /// Nil when something is missing from the key bag.
    private static func unlock(_ keyBag: Data, password: String) throws -> [UInt32: SymmetricKey]? {
        var header: [String: Data] = [:]
        var classes: [[String: Data]] = []
        var rest = keyBag[...]
        while rest.count >= 8 {
            let tag = String(decoding: rest.prefix(4), as: UTF8.self)
            let length = Int(number(rest.dropFirst(4).prefix(4)))
            let value = Data(rest.dropFirst(8).prefix(length))
            rest = rest.dropFirst(8 + length)
            // The first UUID is the bag's own, each one after it starts a class.
            if tag == "UUID", header["UUID"] != nil {
                classes.append([:])
            } else if classes.isEmpty {
                header[tag] = value
            } else {
                classes[classes.count - 1][tag] = value
            }
        }
        guard let firstSalt = header["DPSL"], let firstRounds = header["DPIC"], let salt = header["SALT"],
              let rounds = header["ITER"] else { return nil }
        let first = try derive(
            Data(password.utf8), firstSalt, number(firstRounds), CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256))
        let passwordKey = SymmetricKey(
            data: try derive(first, salt, number(rounds), CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1)))

        var keys: [UInt32: SymmetricKey] = [:]
        for item in classes {
            guard let id = item["CLAS"], let wrapped = item["WPKY"], let wrap = item["WRAP"], number(wrap) & 2 != 0
            else { continue }
            // Unwrapping checks itself, so a failure here means the password.
            guard let key = try? AES.KeyWrap.unwrap(wrapped, using: passwordKey) else {
                throw ImportError.wrongPassword
            }
            keys[number(id)] = key
        }
        return keys
    }

    /// Four bytes with the class, then the key wrapped with that class's key.
    private static func unwrap(_ key: Data, with classKeys: [UInt32: SymmetricKey]) throws -> SymmetricKey {
        guard key.count > 4, let classKey = classKeys[number(Data(key.prefix(4).reversed()))],
              let unwrapped = try? AES.KeyWrap.unwrap(key.dropFirst(4), using: classKey)
        else { throw damaged }
        return unwrapped
    }

    private static func derive(
        _ secret: Data, _ salt: Data, _ rounds: UInt32, _ hash: CCPseudoRandomAlgorithm
    ) throws -> Data {
        var key = Data(count: 32)
        let status = key.withUnsafeMutableBytes { key in
            secret.withUnsafeBytes { secret in
                salt.withUnsafeBytes { salt in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        secret.bindMemory(to: CChar.self).baseAddress, secret.count,
                        salt.bindMemory(to: UInt8.self).baseAddress, salt.count,
                        hash, rounds, key.bindMemory(to: UInt8.self).baseAddress, key.count)
                }
            }
        }
        guard status == kCCSuccess else { throw damaged }
        return key
    }

    private static func number(_ bytes: Data) -> UInt32 {
        bytes.reduce(0) { $0 << 8 | UInt32($1) }
    }

    // MARK: - Files

    /// In pieces, because a chat database can be larger than the memory.
    static func decrypt(
        _ source: URL, key: Data, isPadded: Bool = true, write: (ArraySlice<UInt8>) throws -> Void
    ) throws {
        var cryptor: CCCryptorRef?
        let status = key.withUnsafeBytes {
            CCCryptorCreate(
                CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(isPadded ? kCCOptionPKCS7Padding : 0),
                $0.baseAddress, $0.count, nil, &cryptor)
        }
        guard status == kCCSuccess, let cryptor else { throw damaged }
        defer { CCCryptorRelease(cryptor) }

        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        var buffer = [UInt8](repeating: 0, count: 1 << 20 + kCCBlockSizeAES128)
        var count = 0
        while let piece = try input.read(upToCount: 1 << 20), !piece.isEmpty {
            let status = piece.withUnsafeBytes {
                CCCryptorUpdate(cryptor, $0.baseAddress, $0.count, &buffer, buffer.count, &count)
            }
            guard status == kCCSuccess else { throw damaged }
            try write(buffer[..<count])
        }
        guard CCCryptorFinal(cryptor, &buffer, buffer.count, &count) == kCCSuccess else { throw damaged }
        try write(buffer[..<count])
    }
}

/// The one value this app needs from what Apple stores about a file.
final class BackupFileRecord: NSObject, NSSecureCoding {
    static var supportsSecureCoding: Bool { true }
    /// In the layout `unwrap` takes.
    let key: Data?

    init?(coder: NSCoder) {
        key = coder.decodeObject(of: NSData.self, forKey: "EncryptionKey") as Data?
    }

    func encode(with coder: NSCoder) {}
}
