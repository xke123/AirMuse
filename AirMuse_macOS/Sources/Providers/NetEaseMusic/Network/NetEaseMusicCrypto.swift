import CommonCrypto
import CryptoKit
import Foundation

// MARK: - NetEaseMusicCrypto

/// Pure, `Sendable` cryptographic helpers for NetEase Cloud Music (`music.163.com`)
/// `weapi` (AES-128-CBC + unpadded 1024-bit RSA) and `eapi` (MD5 + AES-128-ECB) channels.
public enum NetEaseMusicCrypto: Sendable {

    // MARK: - Protocol Constants

    public static let weapiPresetKey = Data("0CoJUm6Qyw8W8jud".utf8)
    public static let weapiIV = Data("0102030405060708".utf8)
    public static let eapiKey = Data("e82ckenh8dichen8".utf8)

    private static let base62Alphabet: [UInt8] = Array(
        "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".utf8
    )

    /// 1024-bit RSA modulus (256 lowercase hex chars, leading `00` stripped).
    private static let rsaModulusHex =
        "e0b509f6259df8642dbc35662901477df22677ec152b5ff68ace615bb7b72515" +
        "2b3ab17a876aea8a5aa76d2e417629ec4ee341f56135fccf695280104e0312ec" +
        "bda92557c93870114af6c9d05c4f7f0c3685b7a46bee255932575cce10b424d8" +
        "13cfe4875d3e82047b97ddef52741d546b8e289dc6935b3ece0462db0a22b8e7"

    /// Pre-parsed 1024-bit modulus in little-endian 32-bit limbs (`32` limbs).
    private static let rsaModulusLimbs: [UInt32] = BigUInt.fromHex(rsaModulusHex)

    // MARK: - Output Types

    public struct WeapiPayload: Sendable, Equatable {
        public let params: String
        public let encSecKey: String

        public var formEncodedString: String {
            "params=\(NetEaseMusicCrypto.formEncode(params))&encSecKey=\(NetEaseMusicCrypto.formEncode(encSecKey))"
        }

        public var formBody: Data {
            Data(formEncodedString.utf8)
        }
    }

    public struct EapiPayload: Sendable, Equatable {
        public let params: String

        public var formEncodedString: String {
            "params=\(NetEaseMusicCrypto.formEncode(params))"
        }

        public var formBody: Data {
            Data(formEncodedString.utf8)
        }
    }

    public enum CryptoError: Error, Sendable, Equatable {
        case invalidSecretKey
        case aesFailed(status: Int32)
        case jsonEncodingFailed
    }

    // MARK: - weapi

    /// Generates a 16-byte random Base62 secret key for `weapi` requests.
    public static func generateSecretKey() -> Data {
        var bytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<16 {
            let idx = Int.random(in: 0..<base62Alphabet.count)
            bytes[i] = base62Alphabet[idx]
        }
        return Data(bytes)
    }

    /// Encrypts a JSON dictionary for `https://music.163.com/weapi/...`.
    public static func encryptWeapi(
        jsonObject: [String: Any],
        secretKey: Data? = nil
    ) throws -> WeapiPayload {
        guard JSONSerialization.isValidJSONObject(jsonObject),
              let jsonData = try? JSONSerialization.data(withJSONObject: jsonObject, options: []),
              let jsonString = String(data: jsonData, encoding: .utf8) else {
            throw CryptoError.jsonEncodingFailed
        }
        return try encryptWeapi(jsonString: jsonString, secretKey: secretKey)
    }

    /// Encrypts a raw JSON string for `https://music.163.com/weapi/...`.
    public static func encryptWeapi(
        jsonString: String,
        secretKey: Data? = nil
    ) throws -> WeapiPayload {
        let key = secretKey ?? generateSecretKey()
        guard key.count == 16 else {
            throw CryptoError.invalidSecretKey
        }

        let firstCipher = try aes128CBC(
            plaintext: Data(jsonString.utf8),
            key: weapiPresetKey,
            iv: weapiIV
        )
        let firstBase64 = firstCipher.base64EncodedString()

        let secondCipher = try aes128CBC(
            plaintext: Data(firstBase64.utf8),
            key: key,
            iv: weapiIV
        )
        let params = secondCipher.base64EncodedString()

        let reversedKey = Data(key.reversed())
        let encSecKey = rsaEncryptNoPadding65537(message: reversedKey)

        return WeapiPayload(params: params, encSecKey: encSecKey)
    }

    // MARK: - eapi

    /// Encrypts a JSON dictionary for `https://interface.music.163.com/eapi/...`.
    /// - Parameter apiPath: The `/api/...` path (e.g. `"/api/song/enhance/player/url/v1"`).
    public static func encryptEapi(
        apiPath: String,
        jsonObject: [String: Any]
    ) throws -> EapiPayload {
        guard JSONSerialization.isValidJSONObject(jsonObject),
              let jsonData = try? JSONSerialization.data(withJSONObject: jsonObject, options: []),
              let jsonString = String(data: jsonData, encoding: .utf8) else {
            throw CryptoError.jsonEncodingFailed
        }
        return try encryptEapi(apiPath: apiPath, jsonString: jsonString)
    }

    /// Encrypts a raw JSON string for `https://interface.music.163.com/eapi/...`.
    public static func encryptEapi(
        apiPath: String,
        jsonString: String
    ) throws -> EapiPayload {
        let signSource = "nobody\(apiPath)use\(jsonString)md5forencrypt"
        let digest = md5Hex(Data(signSource.utf8))
        let payload = "\(apiPath)-36cd479b6b5-\(jsonString)-36cd479b6b5-\(digest)"
        let cipher = try aes128ECB(plaintext: Data(payload.utf8), key: eapiKey, encrypt: true)
        return EapiPayload(params: hexString(cipher, uppercase: true))
    }

    /// Decrypts an `eapi` encrypted binary response payload (when `e_r = true`).
    public static func decryptEapiResponse(_ cipherData: Data) throws -> Data {
        try aes128ECB(plaintext: cipherData, key: eapiKey, encrypt: false)
    }

    // MARK: - Anonymous Device Username Encoding

    /// Computes the NetEase anonymous guest registration `username` token from a device ID.
    public static func encodeAnonymousUsername(deviceID: String) -> String {
        let xorKey = Array("3go8&$8*3*3h0k(2)2".utf8)
        let idBytes = Array(deviceID.utf8)
        var xored = [UInt8](repeating: 0, count: idBytes.count)
        for i in 0..<idBytes.count {
            xored[i] = idBytes[i] ^ xorKey[i % xorKey.count]
        }
        let md5Bytes = Data(Insecure.MD5.hash(data: Data(xored)))
        let digestBase64 = md5Bytes.base64EncodedString()
        let combined = "\(deviceID) \(digestBase64)"
        return Data(combined.utf8).base64EncodedString()
    }

    // MARK: - Low-Level AES / MD5 / Form Encoding

    public static func aes128CBC(plaintext: Data, key: Data, iv: Data) throws -> Data {
        let outCapacity = plaintext.count + kCCBlockSizeAES128
        var outBytes = [UInt8](repeating: 0, count: outCapacity)
        var numBytesEncrypted: size_t = 0

        let status = plaintext.withUnsafeBytes { dataPtr in
            key.withUnsafeBytes { keyPtr in
                iv.withUnsafeBytes { ivPtr in
                    CCCrypt(
                        CCOperation(kCCEncrypt),
                        CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(kCCOptionPKCS7Padding),
                        keyPtr.baseAddress, key.count,
                        ivPtr.baseAddress,
                        dataPtr.baseAddress, plaintext.count,
                        &outBytes, outCapacity,
                        &numBytesEncrypted
                    )
                }
            }
        }
        guard status == kCCSuccess else {
            throw CryptoError.aesFailed(status: status)
        }
        return Data(outBytes.prefix(numBytesEncrypted))
    }

    public static func aes128ECB(plaintext: Data, key: Data, encrypt: Bool) throws -> Data {
        let outCapacity = plaintext.count + kCCBlockSizeAES128
        var outBytes = [UInt8](repeating: 0, count: outCapacity)
        var numBytesProcessed: size_t = 0

        let status = plaintext.withUnsafeBytes { dataPtr in
            key.withUnsafeBytes { keyPtr in
                CCCrypt(
                    CCOperation(encrypt ? kCCEncrypt : kCCDecrypt),
                    CCAlgorithm(kCCAlgorithmAES),
                    CCOptions(kCCOptionPKCS7Padding | kCCOptionECBMode),
                    keyPtr.baseAddress, key.count,
                    nil,
                    dataPtr.baseAddress, plaintext.count,
                    &outBytes, outCapacity,
                    &numBytesProcessed
                )
            }
        }
        guard status == kCCSuccess else {
            throw CryptoError.aesFailed(status: status)
        }
        return Data(outBytes.prefix(numBytesProcessed))
    }

    public static func md5Hex(_ data: Data) -> String {
        let digest = Insecure.MD5.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func hexString(_ data: Data, uppercase: Bool) -> String {
        let format = uppercase ? "%02X" : "%02x"
        return data.map { String(format: format, $0) }.joined()
    }

    public static func formEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    // MARK: - Unpadded 1024-bit RSA (m^65537 mod N)

    /// Computes raw textbook RSA `m^65537 mod N` where `m` is big-endian unsigned bytes,
    /// returning a 256-character lowercase hex string.
    static func rsaEncryptNoPadding65537(message: Data) -> String {
        let mod = rsaModulusLimbs
        let base = BigUInt.fromBigEndianBytes(message)
        // 65537 = 2^16 + 1: 16 squarings followed by 1 multiplication by base.
        var acc = BigUInt.modulo(base, by: mod)
        for _ in 0..<16 {
            acc = BigUInt.mulMod(acc, acc, mod: mod)
        }
        acc = BigUInt.mulMod(acc, base, mod: mod)
        return BigUInt.toLowerHex(acc, minHexChars: 256)
    }
}

// MARK: - Minimal Little-Endian BigUInt (1024-bit RSA helper)

private enum BigUInt {
    static func trimmed(_ limbs: [UInt32]) -> [UInt32] {
        var out = limbs
        while out.count > 1 && out.last == 0 {
            out.removeLast()
        }
        return out.isEmpty ? [0] : out
    }

    static func fromBigEndianBytes(_ data: Data) -> [UInt32] {
        let bytes = Array(data)
        guard !bytes.isEmpty else { return [0] }
        let limbCount = (bytes.count + 3) / 4
        var limbs = [UInt32](repeating: 0, count: limbCount)
        for i in 0..<bytes.count {
            let revIdx = bytes.count - 1 - i
            let limbIdx = i / 4
            let shift = (i % 4) * 8
            limbs[limbIdx] |= UInt32(bytes[revIdx]) << shift
        }
        return trimmed(limbs)
    }

    static func fromHex(_ hex: String) -> [UInt32] {
        var clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.count % 2 != 0 {
            clean = "0" + clean
        }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(clean.count / 2)
        var idx = clean.startIndex
        while idx < clean.endIndex {
            let next = clean.index(idx, offsetBy: 2)
            if let b = UInt8(clean[idx..<next], radix: 16) {
                bytes.append(b)
            }
            idx = next
        }
        return fromBigEndianBytes(Data(bytes))
    }

    static func toLowerHex(_ limbs: [UInt32], minHexChars: Int) -> String {
        let t = trimmed(limbs)
        var hex = ""
        hex.reserveCapacity(max(minHexChars, t.count * 8))
        for i in stride(from: t.count - 1, through: 0, by: -1) {
            if i == t.count - 1 {
                hex += String(format: "%x", t[i])
            } else {
                hex += String(format: "%08x", t[i])
            }
        }
        if hex.count < minHexChars {
            return String(repeating: "0", count: minHexChars - hex.count) + hex
        }
        return hex
    }

    static func compare(_ a: [UInt32], _ b: [UInt32]) -> Int {
        let ta = trimmed(a)
        let tb = trimmed(b)
        if ta.count != tb.count {
            return ta.count < tb.count ? -1 : 1
        }
        for i in stride(from: ta.count - 1, through: 0, by: -1) {
            if ta[i] != tb[i] {
                return ta[i] < tb[i] ? -1 : 1
            }
        }
        return 0
    }

    /// Computes `a - b` assuming `a >= b`.
    static func subtract(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
        var out = a
        var borrow: Int64 = 0
        for i in 0..<out.count {
            let bv: Int64 = i < b.count ? Int64(b[i]) : 0
            var diff = Int64(out[i]) - bv - borrow
            if diff < 0 {
                diff += (1 << 32)
                borrow = 1
            } else {
                borrow = 0
            }
            out[i] = UInt32(diff)
        }
        return trimmed(out)
    }

    static func multiply(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
        let ta = trimmed(a)
        let tb = trimmed(b)
        var out = [UInt32](repeating: 0, count: ta.count + tb.count)
        for i in 0..<ta.count {
            var carry: UInt64 = 0
            let ai = UInt64(ta[i])
            for j in 0..<tb.count {
                let prod = ai * UInt64(tb[j]) + UInt64(out[i + j]) + carry
                out[i + j] = UInt32(prod & 0xFFFF_FFFF)
                carry = prod >> 32
            }
            if carry > 0 {
                out[i + tb.count] &+= UInt32(carry)
            }
        }
        return trimmed(out)
    }

    static func bitLength(_ a: [UInt32]) -> Int {
        let t = trimmed(a)
        let top = t[t.count - 1]
        if top == 0 { return 0 }
        return (t.count - 1) * 32 + (32 - top.leadingZeroBitCount)
    }

    static func shiftLeft(_ a: [UInt32], by bits: Int) -> [UInt32] {
        if bits <= 0 { return trimmed(a) }
        let ta = trimmed(a)
        if ta.count == 1 && ta[0] == 0 { return [0] }
        let wordShift = bits / 32
        let bitShift = bits % 32
        var out = [UInt32](repeating: 0, count: ta.count + wordShift + (bitShift > 0 ? 1 : 0))
        if bitShift == 0 {
            for i in 0..<ta.count {
                out[i + wordShift] = ta[i]
            }
        } else {
            var carry: UInt32 = 0
            for i in 0..<ta.count {
                let v = ta[i]
                out[i + wordShift] = (v << bitShift) | carry
                carry = v >> (32 - bitShift)
            }
            if carry != 0 {
                out[ta.count + wordShift] = carry
            }
        }
        return trimmed(out)
    }

    static func modulo(_ dividend: [UInt32], by divisor: [UInt32]) -> [UInt32] {
        var rem = trimmed(dividend)
        let div = trimmed(divisor)
        if compare(rem, div) < 0 {
            return rem
        }
        let divBits = bitLength(div)
        while compare(rem, div) >= 0 {
            let remBits = bitLength(rem)
            var shift = remBits - divBits
            var shifted = shiftLeft(div, by: shift)
            if compare(shifted, rem) > 0 {
                shift -= 1
                shifted = shiftLeft(div, by: shift)
            }
            rem = subtract(rem, shifted)
        }
        return rem
    }

    static func mulMod(_ a: [UInt32], _ b: [UInt32], mod: [UInt32]) -> [UInt32] {
        modulo(multiply(a, b), by: mod)
    }
}
