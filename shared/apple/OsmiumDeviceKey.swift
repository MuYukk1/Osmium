import Foundation
import LocalAuthentication
import Security
#if os(iOS)
import Flutter
#else
import FlutterMacOS
#endif

enum OsmiumDeviceKey {
  private enum Failure: Error { case unavailable }
  private static let queue = DispatchQueue(label: "com.osmium.device-key", qos: .userInitiated)

  static func handle(_ method: String, args: [String: Any], result: @escaping FlutterResult) {
    queue.async {
      do {
        let response = try process(method, args: args)
        DispatchQueue.main.async { result(response) }
      } catch {
        DispatchQueue.main.async { result(FlutterError(code: "unavailable", message: nil, details: nil)) }
      }
    }
  }

  private static func process(_ method: String, args: [String: Any]) throws -> Any {
    guard let id = args["id"] as? String, id.utf8.count == 43,
          id.range(of: "^[A-Za-z0-9_-]{43}$", options: .regularExpression) != nil else {
      throw Failure.unavailable
    }
    let tag = Data("com.osmium.key.v1.\(id)".utf8)
    var query: [CFString: Any] = [
      kSecClass: kSecClassKey, kSecAttrKeyClass: kSecAttrKeyClassPrivate,
      kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrApplicationTag: tag,
      kSecAttrTokenID: kSecAttrTokenIDSecureEnclave, kSecAttrSynchronizable: false
    ]
    #if os(macOS)
    query[kSecUseDataProtectionKeychain] = true
    #endif
    if method == "deviceKeyRemove" {
      let status = SecItemDelete(query as CFDictionary)
      guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.unavailable }
      return true
    }
    let create = method == "deviceKeyCreate"
    let action = create ? "register" : "login"
    guard let input = (args["input"] as? FlutterStandardTypedData)?.data, input.count < 100,
          let text = String(data: input, encoding: .ascii),
          text.range(of: "^Osmium device key v1\n\(action)\n[A-Za-z0-9_-]{43}\\z", options: .regularExpression) != nil,
          let reason = args["reason"] as? String, !reason.isEmpty else { throw Failure.unavailable }
    let context = LAContext()
    defer { context.invalidate() }
    context.localizedReason = reason
    var error: Unmanaged<CFError>?
    if create {
      guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        [.privateKeyUsage, .userPresence], &error) else {
        error?.release()
        throw Failure.unavailable
      }
      var attributes: [CFString: Any] = [
        kSecAttrTokenID: kSecAttrTokenIDSecureEnclave, kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
        kSecAttrKeySizeInBits: 256, kSecPrivateKeyAttrs: [
          kSecAttrIsPermanent: true, kSecAttrApplicationTag: tag, kSecAttrAccessControl: access
        ] as [CFString: Any]
      ]
      #if os(macOS)
      attributes[kSecUseDataProtectionKeychain] = true
      #endif
      guard SecKeyCreateRandomKey(attributes as CFDictionary, &error) != nil else {
        error?.release()
        throw Failure.unavailable
      }
    }
    var lookup = query
    lookup[kSecUseAuthenticationContext] = context
    lookup[kSecReturnRef] = true
    lookup[kSecMatchLimit] = kSecMatchLimitOne
    var ref: CFTypeRef?
    guard SecItemCopyMatching(lookup as CFDictionary, &ref) == errSecSuccess, let ref,
          CFGetTypeID(ref) == SecKeyGetTypeID() else {
      if create { SecItemDelete(query as CFDictionary) }
      throw Failure.unavailable
    }
    let key = ref as! SecKey
    guard let publicKey = SecKeyCopyPublicKey(key),
          let raw = SecKeyCopyExternalRepresentation(publicKey, &error),
          let signature = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, input as CFData, &error) else {
      error?.release()
      if create { SecItemDelete(query as CFDictionary) }
      throw Failure.unavailable
    }
    return ["publicKey": FlutterStandardTypedData(bytes: raw as Data),
            "signature": FlutterStandardTypedData(bytes: signature as Data)]
  }
}
