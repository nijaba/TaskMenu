import CLinuxServices
import Foundation

public typealias OSStatus = Int32
public let errSecSuccess: OSStatus = 0
public let errSecInteractionNotAllowed: OSStatus = -25308
public let errSecItemNotFound: OSStatus = -25300
public let errSecDuplicateItem: OSStatus = -25299
public let errSecMissingEntitlement: OSStatus = -34018
/// The desktop's password store refused, or there is none.
public let errSecNotAvailable: OSStatus = -25291

public nonisolated(unsafe) let kSecRandomDefault: OpaquePointer? = nil

/// Swift's system generator reads the kernel's (`getrandom`).
public func SecRandomCopyBytes(_ generator: OpaquePointer?, _ count: Int, _ bytes: UnsafeMutablePointer<UInt8>) -> OSStatus {
    var system = SystemRandomNumberGenerator()
    for index in 0..<count { bytes[index] = system.next() }
    return errSecSuccess
}

/// Text items in the desktop's password store (GNOME Keyring, KWallet), over
/// the Secret Service. There is no fallback to a file: without a password
/// store nothing is saved.
public enum SecretStore {
    private static let schemaName = "dev.nijaba.TaskMenu.SignIn"
    private static let lock = NSLock()
    private nonisolated(unsafe) static var storedFailure: String?

    /// Why the last save failed; nil once one works.
    public static var saveFailure: String? { lock.withLock { storedFailure } }

    public static func save(service: String, key: String, text: String) -> OSStatus {
        withAttributes(service: service, key: key) { schema, attributes in
            var error: UnsafeMutablePointer<GError>?
            let saved = secret_password_storev_sync(
                schema, attributes, SECRET_COLLECTION_DEFAULT, "TaskMenu sign-in (\(key))", text, nil, &error
            )
            let failure = message(consuming: error)
            lock.withLock { storedFailure = saved != 0 ? nil : failure ?? "The password store refused." }
            return saved != 0 ? errSecSuccess : errSecNotAvailable
        }
    }

    public static func read(service: String, key: String) -> (status: OSStatus, text: String?) {
        withAttributes(service: service, key: key) { schema, attributes in
            var error: UnsafeMutablePointer<GError>?
            let text = secret_password_lookupv_sync(schema, attributes, nil, &error)
            defer { secret_password_free(text) }
            if message(consuming: error) != nil { return (errSecNotAvailable, nil) }
            guard let text else { return (errSecItemNotFound, nil) }
            return (errSecSuccess, String(cString: text))
        }
    }

    public static func delete(service: String, key: String) -> OSStatus {
        withAttributes(service: service, key: key) { schema, attributes in
            var error: UnsafeMutablePointer<GError>?
            let removed = secret_password_clearv_sync(schema, attributes, nil, &error)
            if message(consuming: error) != nil { return errSecNotAvailable }
            return removed != 0 ? errSecSuccess : errSecItemNotFound
        }
    }

    /// The names of everything saved for `service`. Reads no secret.
    public static func keys(service: String) -> (status: OSStatus, keys: [String]) {
        withAttributes(service: service, key: nil) { schema, attributes in
            var error: UnsafeMutablePointer<GError>?
            let found = secret_password_searchv_sync(schema, attributes, SECRET_SEARCH_ALL, nil, &error)
            defer { g_list_free_full(found) { g_object_unref($0) } }
            if message(consuming: error) != nil { return (errSecNotAvailable, []) }
            var keys: [String] = []
            var next = found
            while let entry = next {
                if let item = entry.pointee.data, let table = secret_retrievable_get_attributes(OpaquePointer(item)) {
                    if let name = g_hash_table_lookup(table, "account") {
                        keys.append(String(cString: name.assumingMemoryBound(to: CChar.self)))
                    }
                    g_hash_table_unref(table)
                }
                next = entry.pointee.next
            }
            return (errSecSuccess, keys)
        }
    }

    private static func withAttributes<Result>(
        service: String,
        key: String?,
        _ body: (UnsafeMutablePointer<SecretSchema>?, OpaquePointer?) -> Result
    ) -> Result {
        // The names belong to the tables, which free them.
        func table() -> OpaquePointer? { g_hash_table_new_full(g_str_hash, g_str_equal, g_free, nil) }
        let types = table()
        for name in ["service", "account"] {
            g_hash_table_insert(types, g_strdup(name), UnsafeMutableRawPointer(bitPattern: UInt(SECRET_SCHEMA_ATTRIBUTE_STRING.rawValue)))
        }
        let schema = secret_schema_newv(schemaName, SECRET_SCHEMA_NONE, types)
        let attributes = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, g_free)
        g_hash_table_insert(attributes, g_strdup("service"), g_strdup(service))
        if let key { g_hash_table_insert(attributes, g_strdup("account"), g_strdup(key)) }
        defer {
            g_hash_table_unref(attributes)
            secret_schema_unref(schema)
            g_hash_table_unref(types)
        }
        return body(schema, attributes)
    }

    private static func message(consuming error: UnsafeMutablePointer<GError>?) -> String? {
        guard let error else { return nil }
        defer { g_error_free(error) }
        return String(cString: error.pointee.message)
    }
}
