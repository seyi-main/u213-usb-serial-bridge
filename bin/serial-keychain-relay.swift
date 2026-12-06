import CryptoKit
import Darwin
import Foundation
import Network
import Security

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func check(_ result: OSStatus, _ operation: String) {
    guard result == errSecSuccess else {
        fail("\(operation): \(SecCopyErrorMessageString(result, nil) as String? ?? String(result))")
    }
}

func importIdentity(p12: String, passwordFile: String) throws {
    let path = CommandLine.arguments[0]
    var application: SecTrustedApplication?
    var access: SecAccess?
    var keychain: SecKeychain?
    check(SecTrustedApplicationCreateFromPath(path, &application), "Identify relay")
    check(SecAccessCreate("U213 serial bridge client" as CFString, [application!] as CFArray, &access),
          "Create relay-only access control")
    check(SecKeychainCopyDefault(&keychain), "Open default keychain")
    let password = try String(contentsOfFile: passwordFile, encoding: .utf8)
        .trimmingCharacters(in: .newlines) as CFString
    let passphrase = Unmanaged.passRetained(password as CFTypeRef)
    let acl = Unmanaged.passRetained(access!)
    let keyAttributes = Unmanaged.passRetained([kSecAttrIsPermanent, kSecAttrIsSensitive] as CFArray)
    defer {
        passphrase.release()
        acl.release()
        keyAttributes.release()
    }
    var params = SecItemImportExportKeyParameters()
    params.version = UInt32(SEC_KEY_IMPORT_EXPORT_PARAMS_VERSION)
    params.passphrase = passphrase
    params.accessRef = acl
    params.keyAttributes = keyAttributes
    let bundle = try Data(contentsOf: URL(fileURLWithPath: p12)) as CFData
    var format = SecExternalFormat.formatPKCS12
    var kind = SecExternalItemType.itemTypeAggregate
    var items: CFArray?
    check(SecItemImport(bundle, nil, &format, &kind, [], &params, keychain, &items), "Import collector identity")
    print("Imported collector identity into login Keychain.")
}

func certificateData(_ certificate: SecCertificate) -> Data {
    SecCertificateCopyData(certificate) as Data
}

func identity(fingerprint: String) -> SecIdentity {
    let query = [
        kSecClass: kSecClassIdentity,
        kSecReturnRef: true,
        kSecMatchLimit: kSecMatchLimitAll,
    ] as CFDictionary
    var result: CFTypeRef?
    check(SecItemCopyMatching(query, &result), "Look up collector identity")
    for item in (result as? [SecIdentity] ?? []) {
        var certificate: SecCertificate?
        if SecIdentityCopyCertificate(item, &certificate) == errSecSuccess, let certificate {
            let hash = SHA256.hash(data: certificateData(certificate)).map {
                String(format: "%02x", $0)
            }.joined()
            if hash == fingerprint.lowercased() {
                return item
            }
        }
    }
    fail("The requested collector identity was not found in Keychain.")
}

func caCertificate(_ path: String) throws -> SecCertificate {
    let pem = try String(contentsOfFile: path, encoding: .utf8)
    let base64 = pem.replacingOccurrences(of: "-----BEGIN CERTIFICATE-----", with: "")
        .replacingOccurrences(of: "-----END CERTIFICATE-----", with: "")
    guard let der = Data(base64Encoded: base64, options: .ignoreUnknownCharacters),
          let certificate = SecCertificateCreateWithData(nil, der as CFData) else {
        fail("Invalid bridge CA certificate.")
    }
    return certificate
}

final class SerialRelay: @unchecked Sendable {
    private let connection: NWConnection
    private let serial: FileHandle
    private let path: String
    private let queue = DispatchQueue(label: "serial.relay.connection")
    private let serialReader = DispatchQueue(label: "serial.relay.tty")

    init(connection: NWConnection) {
        self.connection = connection
        var master: Int32 = -1
        var slave: Int32 = -1
        guard openpty(&master, &slave, nil, nil, nil) == 0 else {
            fail("Could not open a temporary serial port.")
        }
        var mode = termios()
        guard tcgetattr(slave, &mode) == 0 else { fail("Could not read serial port settings.") }
        cfmakeraw(&mode)
        guard tcsetattr(slave, TCSANOW, &mode) == 0, let name = ttyname(slave) else {
            fail("Could not configure the temporary serial port.")
        }
        self.path = String(cString: name)
        self.serial = FileHandle(fileDescriptor: master, closeOnDealloc: true)
        // Keep the slave descriptor open for the life of this process so the
        // bridge can wait for NUT and survive a temporary driver disconnect.
    }

    func run() -> Never {
        connection.stateUpdateHandler = { [self] state in
            switch state {
            case .ready:
                print(path)
                fflush(stdout)
                receive()
                send()
            case let .failed(error), let .waiting(error):
                fail("TLS relay: \(error)")
            case .cancelled:
                exit(0)
            default:
                break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 10) { [self] in
            if case .ready = connection.state { return }
            fail("TLS connection timed out.")
        }
        dispatchMain()
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 512) {
            [self] data, _, finished, error in
            if let error { fail("TLS read: \(error)") }
            if let data, !data.isEmpty {
                do { try serial.write(contentsOf: data) }
                catch { fail("Serial write: \(error)") }
            }
            if finished { fail("U213 closed the connection.") }
            receive()
        }
    }

    private func send() {
        serialReader.async { [self] in
            var buffer = [UInt8](repeating: 0, count: 512)
            let count = buffer.withUnsafeMutableBytes {
                Darwin.read(serial.fileDescriptor, $0.baseAddress, $0.count)
            }
            guard count > 0 else { fail("Temporary serial port read failed.") }
            let bytes = Data(buffer.prefix(count))
            connection.send(content: bytes, completion: .contentProcessed { [self] error in
                if let error { fail("TLS write: \(error)") }
                send()
            })
        }
    }
}

let args = Array(CommandLine.arguments.dropFirst())
if args.first == "--import", args.count == 3 {
    try importIdentity(p12: args[1], passwordFile: args[2])
    exit(0)
}
check(SecKeychainSetUserInteractionAllowed(false), "Disable interactive Keychain prompts")
if args.first == "--check-key", args.count == 2 {
    let credential = identity(fingerprint: args[1])
    var key: SecKey?
    check(SecIdentityCopyPrivateKey(credential, &key), "Open collector private key")
    var error: Unmanaged<CFError>?
    let challenge = Data("U213 serial relay Keychain check".utf8)
    guard SecKeyCreateSignature(key!, .ecdsaSignatureMessageX962SHA256, challenge as CFData, &error) != nil else {
        fail("Keychain signing denied: \(String(describing: error?.takeRetainedValue()))")
    }
    print("Keychain signature succeeded without an interactive prompt.")
    exit(0)
}
guard (4...5).contains(args.count), let port = UInt16(args[1]), let endpointPort = NWEndpoint.Port(rawValue: port) else {
    fail("Usage: serial-keychain-relay HOST PORT CA_PEM CLIENT_SHA256 [CONNECT_ADDRESS]")
}

let host = args[0]
let ca = try caCertificate(args[2])
let credential = identity(fingerprint: args[3])
let tls = NWProtocolTLS.Options()
let options = tls.securityProtocolOptions
sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
guard let local = sec_identity_create(credential) else { fail("Could not open the collector TLS identity.") }
sec_protocol_options_set_local_identity(options, local)
sec_protocol_options_set_tls_server_name(options, host)
sec_protocol_options_set_verify_block(options, { _, wrappedTrust, complete in
    let trust = sec_trust_copy_ref(wrappedTrust).takeRetainedValue()
    guard SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, host as CFString)) == errSecSuccess,
          SecTrustSetAnchorCertificates(trust, [ca] as CFArray) == errSecSuccess,
          SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess else {
        complete(false)
        return
    }
    complete(SecTrustEvaluateWithError(trust, nil))
}, DispatchQueue(label: "serial.relay.verify"))
let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
let address = args.count == 5 ? args[4] : host
SerialRelay(connection: NWConnection(host: NWEndpoint.Host(address), port: endpointPort,
                                    using: parameters)).run()
