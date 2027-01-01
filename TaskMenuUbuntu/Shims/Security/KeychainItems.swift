import Foundation

// The Keychain calls the shared `KeychainService` makes, for generic passwords
// that hold text. Access groups and protection classes don't exist here: the
// desktop keeps everything in the person's own password store.

public typealias CFDictionary = [String: Any]

public let kSecClass = "class"
public let kSecClassGenericPassword = "genp"
public let kSecAttrService = "svce"
public let kSecAttrAccount = "acct"
public let kSecAttrAccessGroup = "agrp"
public let kSecAttrAccessible = "pdmn"
public let kSecAttrAccessibleAfterFirstUnlock = "ck"
public let kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly = "cku"
public let kSecUseDataProtectionKeychain = "nleg"
public let kSecValueData = "v_Data"
public let kSecReturnData = "r_Data"
public let kSecReturnAttributes = "r_Attributes"
public let kSecMatchLimit = "m_Limit"
public let kSecMatchLimitOne = "m_LimitOne"
public let kSecMatchLimitAll = "m_LimitAll"

public func SecItemAdd(_ item: CFDictionary, _: UnsafeMutablePointer<AnyObject?>?) -> OSStatus { save(item, item) }

/// The password store replaces an item with the same name, so this works
/// whether or not there is one: it never says `errSecItemNotFound`.
public func SecItemUpdate(_ query: CFDictionary, _ changes: CFDictionary) -> OSStatus { save(query, changes) }

public func SecItemCopyMatching(_ query: CFDictionary, _ result: UnsafeMutablePointer<AnyObject?>?) -> OSStatus {
    guard let service = query[kSecAttrService] as? String else { return errSecNotAvailable }
    guard let key = query[kSecAttrAccount] as? String else {
        let (status, keys) = SecretStore.keys(service: service)
        guard status == errSecSuccess else { return status }
        result?.pointee = keys.map { [kSecAttrAccount: $0] as [String: Any] } as AnyObject
        return keys.isEmpty ? errSecItemNotFound : errSecSuccess
    }
    let (status, text) = SecretStore.read(service: service, key: key)
    if let text { result?.pointee = Data(text.utf8) as AnyObject }
    return status
}

public func SecItemDelete(_ query: CFDictionary) -> OSStatus {
    guard let service = query[kSecAttrService] as? String, let key = query[kSecAttrAccount] as? String
    else { return errSecNotAvailable }
    return SecretStore.delete(service: service, key: key)
}

private func save(_ query: CFDictionary, _ item: CFDictionary) -> OSStatus {
    guard let service = query[kSecAttrService] as? String, let key = query[kSecAttrAccount] as? String,
          let data = item[kSecValueData] as? Data, let text = String(data: data, encoding: .utf8)
    else { return errSecNotAvailable }
    return SecretStore.save(service: service, key: key, text: text)
}
