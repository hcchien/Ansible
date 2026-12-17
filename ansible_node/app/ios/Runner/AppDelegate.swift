import Flutter
import DeviceCheck
import NaturalLanguage
import CryptoKit
import LocalAuthentication
import CoreNFC
import NFCPassportReader
import Security
import UIKit
import WebKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  /// Pending Flutter results waiting for an APNS device token (see
  /// registerPushTokenChannel). Completed by the register-success/-failure
  /// callbacks below; APNS wakes are content-free (`{"hint":"sync"}`), so no
  /// notification payload ever crosses this channel.
  private var pendingPushTokenResults: [FlutterResult] = []
  private var pushTokenChannel: FlutterMethodChannel?
  private let zkPassportProver = ZKPassportProver()
  private let zkPassportInputRuntime = ZKPassportInputRuntime()
  private var passportMRZScanner: PassportMRZScanner?
  // Core NFC permits only one reader session. Guard the platform boundary as
  // well as Flutter so duplicate method calls cannot terminate both sessions.
  private var passportNfcScanInProgress = false
  // Exists only for the duration of one explicit sync. It is never persisted
  // and is passed only to Secure Enclave key loading for nonce-bound proofs.
  private var syncAuthenticationContext: LAContext?
  private var myDataDownloadController: MyDataNativeDownloadController?
  private var myDataScratchFiles: [String: URL] = [:]

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    registerBackupPolicyChannel(messenger: messenger)
    registerEmbeddingChannel(messenger: messenger)
    registerPushTokenChannel(messenger: messenger)
    registerHardwareIdentityKeyChannel(messenger: messenger)
    registerPassportNfcChannel(messenger: messenger)
    registerZKPassportProverChannel(messenger: messenger)
    registerPassportMRZChannel(messenger: messenger)
    registerMyDataDownloadChannel(messenger: messenger)
    registerClientIntegrityChannel(messenger: messenger)
  }

  /// V3 Phase 1 — P0 Apple App Attest bridge (`io.trisaura.ansible_node/client_integrity`).
  // A single installation key across account switches. Never synchronize it
  // with iCloud or silently replace an inaccessible Keychain item.
  private static func communityKey() throws -> Curve25519.Signing.PrivateKey {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "elix.community.device.v1",
      kSecAttrAccount as String: "signing",
      kSecAttrSynchronizable as String: false,
    ]
    var read = query
    read[kSecReturnData as String] = true
    var value: CFTypeRef?
    let status = SecItemCopyMatching(read as CFDictionary, &value)
    if status == errSecSuccess, let data = value as? Data {
      return try Curve25519.Signing.PrivateKey(rawRepresentation: data)
    }
    guard status == errSecItemNotFound else { throw CocoaError(.fileReadNoPermission) }
    let key = Curve25519.Signing.PrivateKey()
    var insert = query
    insert[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    insert[kSecValueData as String] = key.rawRepresentation
    guard SecItemAdd(insert as CFDictionary, nil) == errSecSuccess else {
      throw CocoaError(.fileWriteNoPermission)
    }
    return key
  }

  private func registerClientIntegrityChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "io.trisaura.ansible_node/client_integrity",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      if #available(iOS 14.0, *) {
        let service = DCAppAttestService.shared
        switch call.method {
        case "isSupported":
          result(service.isSupported)
        case "communityOpen":
          let auth = LAContext()
          auth.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "確認本人以管理社群見證憑證") { ok, _ in
            DispatchQueue.main.async {
              guard ok, let key = try? AppDelegate.communityKey() else {
                result(FlutterError(code: "verification_pending", message: nil, details: nil))
                return
              }
              result(FlutterStandardTypedData(bytes: key.publicKey.rawRepresentation))
            }
          }
        case "communitySign":
          guard let data = (call.arguments as? FlutterStandardTypedData)?.data,
                data.count <= 8192, let text = String(data: data, encoding: .utf8),
                !text.isEmpty else {
            result(FlutterError(code: "verification_pending", message: nil, details: nil))
            return
          }
          let sign: (Bool) -> Void = { approved in
            guard approved, let signature = try? AppDelegate.communityKey().signature(for: data) else {
              result(FlutterError(code: "verification_pending", message: nil, details: nil))
              return
            }
            result(FlutterStandardTypedData(bytes: signature))
          }
          if text.hasPrefix("elix:cv:grant:v1:") {
            sign(true)
          } else if let parts = try? JSONSerialization.jsonObject(with: data) as? [Any],
                    parts.count == 4, parts[0] as? String == "elix:cv:v1",
                    let command = parts[3] as? [String: Any],
                    let action = command["action"] as? String {
            if action == "confirm" && command["accept"] as? Bool == true {
              let auth = LAContext()
              auth.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "確認本人同意本次社群見證") { ok, _ in
                DispatchQueue.main.async { sign(ok) }
              }
            } else {
              sign(true)
            }
          } else {
            sign(false)
          }
        case "communityRecall":
          guard DCDevice.current.isSupported else {
            result(FlutterError(code: "device_unavailable", message: nil, details: nil))
            return
          }
          DCDevice.current.generateToken { token, _ in
            DispatchQueue.main.async {
              guard let token = token else {
                result(FlutterError(code: "device_unavailable", message: nil, details: nil))
                return
              }
              result(token.base64EncodedString())
            }
          }
        case "attestKey":
          guard service.isSupported else {
            result(FlutterError(
              code: "app_attest_unsupported",
              message: "Apple App Attest is not supported on this device.",
              details: nil
            ))
            return
          }
          guard let args = call.arguments as? [String: Any],
                let nonce = args["challenge_nonce"] as? String,
                !nonce.isEmpty else {
            result(FlutterError(
              code: "app_attest_invalid_arguments",
              message: "Missing challenge_nonce.",
              details: nil
            ))
            return
          }
          service.generateKey { keyId, keyError in
            if let keyError {
              result(FlutterError(
                code: "app_attest_key_generation_failed",
                message: keyError.localizedDescription,
                details: nil
              ))
              return
            }
            guard let keyId else {
              result(FlutterError(
                code: "app_attest_key_generation_failed",
                message: "Empty App Attest key ID.",
                details: nil
              ))
              return
            }
            let clientDataHash = Data(SHA256.hash(data: Data(nonce.utf8)))
            service.attestKey(keyId, clientDataHash: clientDataHash) { attestation, attestError in
              if let attestError {
                result(FlutterError(
                  code: "app_attest_failed",
                  message: attestError.localizedDescription,
                  details: nil
                ))
                return
              }
              guard let attestation else {
                result(FlutterError(
                  code: "app_attest_empty_response",
                  message: "Empty attestation object.",
                  details: nil
                ))
                return
              }
              result([
                "platform": "ios_app_attest",
                "key_id": keyId,
                "attestation_object": attestation.base64EncodedString(),
              ])
            }
          }
        default:
          result(FlutterMethodNotImplemented)
        }
      } else {
        if call.method == "isSupported" {
          result(false)
        } else {
          result(FlutterError(
            code: "app_attest_unsupported",
            message: "iOS 14+ is required for Apple App Attest.",
            details: nil
          ))
        }
      }
    }
  }

  // The scene owns its window; it is not available during engine setup.
  private var activeFlutterViewController: FlutterViewController? {
    UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .filter { $0.activationState == .foregroundActive }
      .flatMap { $0.windows }
      .first { $0.isKeyWindow }?.rootViewController as? FlutterViewController
  }

  private func registerMyDataDownloadChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "elix/mydata_download",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterError(code: "unavailable", message: "MyData is unavailable.", details: nil))
        return
      }
      switch call.method {
      case "isAvailable":
        result(true)
      case "cleanup":
        guard let args = call.arguments as? [String: Any],
              let sessionID = args["session_id"] as? String else {
          result(FlutterError(code: "invalid_arguments", message: "Missing session.", details: nil))
          return
        }
        if let url = self.myDataScratchFiles.removeValue(forKey: sessionID) {
          try? FileManager.default.removeItem(at: url)
        }
        result(nil)
      case "startDownload":
        guard self.myDataDownloadController == nil,
              let presenter = self.activeFlutterViewController,
              let args = call.arguments as? [String: Any],
              let documentID = args["document_id"] as? String,
              let itemPath = args["item_path"] as? String,
              MyDataNativeDownloadController.allowedDocuments[documentID] == itemPath else {
          result(FlutterError(code: "invalid_arguments", message: "Unsupported MyData document.", details: nil))
          return
        }
        do {
          let download = try MyDataNativeDownloadController(
            documentID: documentID,
            itemPath: itemPath
          ) { [weak self] outcome in
            guard let self else { return }
            self.myDataDownloadController = nil
            switch outcome {
            case .success(let completed):
              if let completed {
                self.myDataScratchFiles[completed.sessionID] = completed.fileURL
                result([
                  "session_id": completed.sessionID,
                  "document_id": documentID,
                  "file_path": completed.fileURL.path,
                  "source_origin": "https://mydata.nat.gov.tw",
                ])
              } else {
                result(nil)
              }
            case .failure:
              result(FlutterError(code: "mydata_download_failed", message: "The MyData download did not complete.", details: nil))
            }
          }
          self.myDataDownloadController = download
          presenter.present(UINavigationController(rootViewController: download), animated: true)
        } catch {
          result(FlutterError(code: "mydata_download_failed", message: "Could not prepare protected download storage.", details: nil))
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func registerPassportMRZChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "elix/passport_mrz",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "scan" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let self, let presenter = self.activeFlutterViewController else {
        result(FlutterError(code: "unavailable", message: "No active window is available.", details: nil))
        return
      }
      let scanner = self.passportMRZScanner ?? PassportMRZScanner(presenter: presenter)
      self.passportMRZScanner = scanner
      scanner.scan(result: result)
    }
  }

  private func registerZKPassportProverChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "elix/zkpassport_prover",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      guard let args = call.arguments as? [String: Any] else {
        result(FlutterError(code: "invalid_arguments", message: "Missing prover arguments", details: nil))
        return
      }
      let complete: (Result<Any, Error>) -> Void = { outcome in
        DispatchQueue.main.async {
          switch outcome {
          case .success(let value): result(value)
          case .failure(let error):
            result(FlutterError(code: "zkpassport_prover_failed", message: error.localizedDescription, details: nil))
          }
        }
      }
      switch call.method {
      case "plan":
        guard #available(iOS 15.0, *),
              let runtime = args["runtime_javascript"] as? String,
              let request = args["request"] as? [String: Any] else {
          result(FlutterError(code: "invalid_arguments", message: "Missing ZKPassport runtime input", details: nil))
          return
        }
        Task { @MainActor in
          self.zkPassportInputRuntime.createProofPlan(
            runtimeJavaScript: runtime,
            request: request,
            progress: { stage in
              channel.invokeMethod("plan_progress", arguments: stage)
            }
          ) { outcome in complete(outcome.map { $0 as Any }) }
        }
      case "initialize_srs":
        guard let size = args["circuit_size"] as? Int,
              let srsPath = args["srs_path"] as? String,
              !srsPath.isEmpty else {
          result(FlutterError(code: "invalid_arguments", message: "Missing pinned SRS", details: nil))
          return
        }
        self.zkPassportProver.initializeSrs(
          circuitSize: UInt32(size),
          srsPath: srsPath
        ) { outcome in complete(outcome.map { _ in NSNull() as Any }) }
      case "prepare":
        guard let manifest = args["manifest_json"] as? String,
              let size = args["circuit_size"] as? Int else {
          result(FlutterError(code: "invalid_arguments", message: "Missing pinned circuit artifacts", details: nil))
          return
        }
        self.zkPassportProver.prepare(
          manifestJSON: manifest,
          circuitSize: UInt32(size)
        ) { outcome in complete(outcome.map { $0 as Any }) }
      case "prove":
        guard let circuitID = args["circuit_id"] as? String,
              let inputs = args["inputs"] as? [String: Any],
              let vkey = args["verification_key"] as? FlutterStandardTypedData else {
          result(FlutterError(code: "invalid_arguments", message: "Missing proof input", details: nil))
          return
        }
        self.zkPassportProver.prove(
          circuitID: circuitID,
          inputs: inputs,
          verificationKey: vkey.data
        ) { outcome in complete(outcome.map { FlutterStandardTypedData(bytes: $0) as Any }) }
      case "verify":
        guard let circuitID = args["circuit_id"] as? String,
              let proof = args["proof"] as? FlutterStandardTypedData,
              let vkey = args["verification_key"] as? FlutterStandardTypedData else {
          result(FlutterError(code: "invalid_arguments", message: "Missing verification input", details: nil))
          return
        }
        self.zkPassportProver.verify(
          circuitID: circuitID,
          proof: proof.data,
          verificationKey: vkey.data
        ) { outcome in complete(outcome.map { $0 as Any }) }
      case "clear":
        self.zkPassportProver.clear()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func registerPassportNfcChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "elix/passport_nfc",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "isAvailable":
        result(NFCTagReaderSession.readingAvailable)
      case "scan":
        guard #available(iOS 15.0, *),
              let args = call.arguments as? [String: Any],
              let mrzKey = args["mrz_key"] as? String,
              let trustedCscaPem = args["trusted_csca_pem"] as? String,
              !mrzKey.isEmpty,
              !trustedCscaPem.isEmpty else {
          result(FlutterError(
            code: "invalid_arguments",
            message: "Missing MRZ access key or trusted CSCA list.",
            details: nil
          ))
          return
        }
        guard !self.passportNfcScanInProgress else {
          result(FlutterError(
            code: "passport_scan_in_progress",
            message: "A passport NFC scan is already in progress.",
            details: nil
          ))
          return
        }
        self.passportNfcScanInProgress = true
        Task { @MainActor in
          defer { self.passportNfcScanInProgress = false }
          let trustListUrl = FileManager.default.temporaryDirectory
            .appendingPathComponent("elix-csca-\(UUID().uuidString).pem")
          do {
            try Data(trustedCscaPem.utf8).write(
              to: trustListUrl,
              options: [.atomic, .completeFileProtection]
            )
            defer { try? FileManager.default.removeItem(at: trustListUrl) }

            let reader = PassportReader(masterListURL: trustListUrl)
            let passport = try await reader.readPassport(
              mrzKey: mrzKey,
              // The credential protocol consumes only DG1 and SOD.  Reading
              // optional DG14/DG15 adds APDU exchanges without adding any
              // verified claim, and some otherwise-valid chips do not expose
              // one of those optional groups.
              tags: [.COM, .DG1, .SOD],
              skipSecureElements: true,
              skipCA: false,
              skipPACE: false
            )
            guard let dg1 = passport.getDataGroup(.DG1),
                  let sod = passport.getDataGroup(.SOD) else {
              throw NSError(
                domain: "ElixPassportNfc",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Passport DG1 or SOD was not returned."]
              )
            }
            result([
              "document_number": passport.documentNumber,
              "date_of_birth": passport.dateOfBirth,
              "date_of_expiry": passport.documentExpiryDate,
              "nationality": passport.nationality,
              "mrz": passport.passportMRZ,
              "dg1": FlutterStandardTypedData(bytes: Data(dg1.data)),
              "sod": FlutterStandardTypedData(bytes: Data(sod.data)),
              "sod_signature_verified": passport.documentSigningCertificateVerified,
              "data_group_hashes_verified": passport.passportDataNotTampered,
              "country_signing_certificate_verified": passport.passportCorrectlySigned,
              "active_authentication_verified": passport.activeAuthenticationPassed,
            ])
          } catch {
            try? FileManager.default.removeItem(at: trustListUrl)
            let failure = self.passportNfcFailure(error)
            result(FlutterError(
              code: failure.code,
              message: failure.message,
              details: nil
            ))
          }
        }
      case "cancel":
        // Core NFC presents its own cancel control. The native reader invalidates
        // the session when the user cancels or the read completes.
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func passportNfcFailure(_ error: Error) -> (code: String, message: String) {
    let message = error.localizedDescription
    let normalized = message.lowercased()
    if normalized.contains("user canceled") || normalized.contains("invalidated by user") {
      return ("passport_scan_cancelled", "Passport scan cancelled.")
    }
    if normalized.contains("tag") && normalized.contains("lost") {
      return ("passport_tag_lost", "The passport moved away from the phone. Hold it still and try again.")
    }
    if normalized.contains("security status") || normalized.contains("mutual authenticate") {
      return ("passport_access_data_rejected", "The passport details do not match the chip. Check the number and dates.")
    }
    if let passportError = error as? NFCPassportReaderError {
      switch passportError {
      case .UserCanceled:
        return ("passport_scan_cancelled", "Passport scan cancelled.")
      case .TimeOutError:
        return ("passport_session_timed_out", "The passport NFC session timed out. Keep the passport against the phone and try again.")
      case .ConnectionError, .NoConnectedTag:
        return ("passport_tag_lost", "The passport moved away from the phone. Hold it still and try again.")
      case .InvalidMRZKey:
        return ("passport_access_data_rejected", "The passport details do not match the chip. Check the number and dates.")
      case .MoreThanOneTagFound:
        return ("passport_multiple_tags", "More than one NFC tag was detected. Remove other NFC cards and try again.")
      default:
        break
      }
    }
    // NFCPassportReader turns several Core NFC invalidations into
    // `UnexpectedError`. Do not surface that opaque library token (or raw
    // platform diagnostics) to the user.
    return ("passport_nfc_interrupted", "The passport NFC session was interrupted. Keep the passport against the phone and try again.")
  }

  private func registerHardwareIdentityKeyChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "elix/hardware_identity_key",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      // These calls deliberately have no key alias. Keep them ahead of the
      // generic argument validation so session cleanup always succeeds.
      if call.method == "beginAuthenticationSession" {
        let args = call.arguments as? [String: Any]
        let reason = (args?["localized_reason"] as? String) ?? "Authorize Elix sync"
        let context = LAContext()
        context.localizedReason = reason
        let policy: LAPolicy = context.canEvaluatePolicy(
          .deviceOwnerAuthenticationWithBiometrics,
          error: nil
        ) ? .deviceOwnerAuthenticationWithBiometrics : .deviceOwnerAuthentication
        context.evaluatePolicy(policy, localizedReason: reason) {
          success, error in
          DispatchQueue.main.async {
            guard success else {
              result(FlutterError(
                code: "authentication_failed",
                message: error?.localizedDescription ?? "Device authentication was not completed.",
                details: nil
              ))
              return
            }
            self.syncAuthenticationContext = context
            result(true)
          }
        }
        return
      }
      if call.method == "endAuthenticationSession" {
        self.syncAuthenticationContext?.invalidate()
        self.syncAuthenticationContext = nil
        result(nil)
        return
      }
      guard let args = call.arguments as? [String: Any] else {
        result(FlutterError(code: "invalid_arguments", message: "Missing arguments", details: nil))
        return
      }
      do {
        // Verification only consumes public material. Requiring a local
        // Secure Enclave alias here breaks remote sync on every P-256 op.
        if call.method == "verify" {
          guard let message = args["message"] as? FlutterStandardTypedData,
                let publicKeyHex = args["public_key_hex"] as? String,
                let signatureHex = args["signature_hex"] as? String else {
            result(FlutterError(code: "invalid_arguments", message: "Missing verification input", details: nil))
            return
          }
          result(self.verifyP256(publicKeyHex: publicKeyHex, message: message.data, signatureHex: signatureHex))
          return
        }

        guard let alias = args["alias"] as? String else {
          result(FlutterError(code: "invalid_arguments", message: "Missing key alias", details: nil))
          return
        }
        switch call.method {
        case "generate":
          let reuseAuthenticationContext =
            (args["reuse_authentication_context"] as? Bool) ?? false
          result(try self.generateHardwareIdentityKey(
            alias: alias,
            authenticationContext: reuseAuthenticationContext ? self.syncAuthenticationContext : nil
          ))
        case "load":
          result(try self.loadHardwareIdentityKey(alias: alias))
        case "sign":
          guard let message = args["message"] as? FlutterStandardTypedData else {
            result(FlutterError(code: "invalid_arguments", message: "Missing message", details: nil))
            return
          }
          let reuseAuthenticationContext =
            (args["reuse_authentication_context"] as? Bool) ?? false
          result(try self.signWithHardwareIdentityKey(
            alias: alias,
            message: message.data,
            authenticationContext: reuseAuthenticationContext ? self.syncAuthenticationContext : nil
          ))
        case "generateAgreement":
          result(try self.generateHardwareAgreementKey(alias: alias))
        case "loadAgreement":
          result(try self.loadHardwareAgreementKey(alias: alias))
        case "deriveAgreement":
          guard let peerPublicKeyHex = args["peer_public_key_hex"] as? String else {
            result(FlutterError(code: "invalid_arguments", message: "Missing peer public key", details: nil))
            return
          }
          result(FlutterStandardTypedData(bytes: try self.deriveHardwareAgreement(
            alias: alias,
            peerPublicKeyHex: peerPublicKeyHex
          )))
        case "deleteAgreement":
          try self.deleteHardwareIdentityKey(alias: alias)
          result(nil)
        case "delete":
          try self.deleteHardwareIdentityKey(alias: alias)
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
      } catch {
        result(FlutterError(code: "hardware_key_failed", message: error.localizedDescription, details: nil))
      }
    }
  }

  private func keychainQuery(alias: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "cool.elix.identity-key",
      kSecAttrAccount as String: alias,
    ]
  }

  private func loadSecureEnclaveKey(
    alias: String,
    authenticationContext: LAContext? = nil
  ) throws -> SecureEnclave.P256.Signing.PrivateKey? {
    var query = keychainQuery(alias: alias)
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = item as? Data else {
      throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
    }
    let context = authenticationContext ?? LAContext()
    context.localizedReason = "Sign with your Elix identity"
    return try SecureEnclave.P256.Signing.PrivateKey(
      dataRepresentation: data,
      authenticationContext: context
    )
  }

  private func keyResult(_ key: SecureEnclave.P256.Signing.PrivateKey) -> [String: Any] {
    [
      "algorithm": "p256-sha256",
      "public_key_hex": key.publicKey.x963Representation.map { String(format: "%02x", $0) }.joined(),
      "custody": "hardware",
      "hardware_security_level": "secure_enclave",
    ]
  }

  private func loadSecureEnclaveAgreementKey(alias: String) throws -> SecureEnclave.P256.KeyAgreement.PrivateKey? {
    var query = keychainQuery(alias: alias)
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = item as? Data else {
      throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
    }
    let context = LAContext()
    context.localizedReason = "Unlock your private board key"
    return try SecureEnclave.P256.KeyAgreement.PrivateKey(
      dataRepresentation: data,
      authenticationContext: context
    )
  }

  private func agreementKeyResult(_ key: SecureEnclave.P256.KeyAgreement.PrivateKey) -> [String: Any] {
    [
      "algorithm": "p256-ecdh",
      "public_key_hex": key.publicKey.x963Representation.map { String(format: "%02x", $0) }.joined(),
      "custody": "hardware",
      "hardware_security_level": "secure_enclave",
    ]
  }

  private func generateHardwareAgreementKey(alias: String) throws -> [String: Any] {
    if let existing = try loadSecureEnclaveAgreementKey(alias: alias) {
      return agreementKeyResult(existing)
    }
    var error: Unmanaged<CFError>?
    guard let access = SecAccessControlCreateWithFlags(
      nil,
      kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
      [.privateKeyUsage, .userPresence],
      &error
    ) else { throw error!.takeRetainedValue() as Error }
    let context = LAContext()
    context.localizedReason = "Create your private board key"
    let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(
      accessControl: access,
      authenticationContext: context
    )
    var query = keychainQuery(alias: alias)
    query[kSecValueData as String] = key.dataRepresentation
    query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    let status = SecItemAdd(query as CFDictionary, nil)
    guard status == errSecSuccess else {
      throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
    }
    return agreementKeyResult(key)
  }

  private func loadHardwareAgreementKey(alias: String) throws -> [String: Any]? {
    guard let key = try loadSecureEnclaveAgreementKey(alias: alias) else { return nil }
    return agreementKeyResult(key)
  }

  private func deriveHardwareAgreement(alias: String, peerPublicKeyHex: String) throws -> Data {
    guard let key = try loadSecureEnclaveAgreementKey(alias: alias) else {
      throw NSError(domain: "ElixHardwareKey", code: 2, userInfo: [NSLocalizedDescriptionKey: "Agreement key not found"])
    }
    guard let peerData = Data(hex: peerPublicKeyHex) else {
      throw NSError(domain: "ElixHardwareKey", code: 3, userInfo: [NSLocalizedDescriptionKey: "Invalid peer public key"])
    }
    let peer = try P256.KeyAgreement.PublicKey(x963Representation: peerData)
    let secret = try key.sharedSecretFromKeyAgreement(with: peer)
    return secret.withUnsafeBytes { Data($0) }
  }

  private func generateHardwareIdentityKey(
    alias: String,
    authenticationContext: LAContext? = nil
  ) throws -> [String: Any] {
    if let existing = try loadSecureEnclaveKey(alias: alias, authenticationContext: authenticationContext) { return keyResult(existing) }
    var error: Unmanaged<CFError>?
    guard let access = SecAccessControlCreateWithFlags(
      nil,
      kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
      [.privateKeyUsage, .userPresence],
      &error
    ) else { throw error!.takeRetainedValue() as Error }
    let context = authenticationContext ?? LAContext()
    context.localizedReason = "Create your Elix identity"
    let key = try SecureEnclave.P256.Signing.PrivateKey(
      accessControl: access,
      authenticationContext: context
    )
    var query = keychainQuery(alias: alias)
    query[kSecValueData as String] = key.dataRepresentation
    query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    let status = SecItemAdd(query as CFDictionary, nil)
    guard status == errSecSuccess else {
      throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
    }
    return keyResult(key)
  }

  private func loadHardwareIdentityKey(alias: String) throws -> [String: Any]? {
    guard let key = try loadSecureEnclaveKey(alias: alias) else { return nil }
    return keyResult(key)
  }

  private func signWithHardwareIdentityKey(
    alias: String,
    message: Data,
    authenticationContext: LAContext? = nil
  ) throws -> [String: Any] {
    guard let key = try loadSecureEnclaveKey(alias: alias, authenticationContext: authenticationContext) else {
      throw NSError(domain: "ElixHardwareKey", code: 1, userInfo: [NSLocalizedDescriptionKey: "Identity key not found"])
    }
    let signature = try key.signature(for: message)
    return [
      "algorithm": "p256-sha256",
      "signature_hex": signature.derRepresentation.map { String(format: "%02x", $0) }.joined(),
    ]
  }

  private func deleteHardwareIdentityKey(alias: String) throws {
    let status = SecItemDelete(keychainQuery(alias: alias) as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
    }
  }

  private func verifyP256(publicKeyHex: String, message: Data, signatureHex: String) -> Bool {
    guard let publicData = Data(hex: publicKeyHex),
          let signatureData = Data(hex: signatureHex),
          let publicKey = try? P256.Signing.PublicKey(x963Representation: publicData),
          let signature = try? P256.Signing.ECDSASignature(derRepresentation: signatureData) else {
      return false
    }
    return publicKey.isValidSignature(signature, for: message)
  }

  // ── Push wake token (notification system, Phase B) ─────────────────────────
  // Background wakes need only registerForRemoteNotifications() — no user
  // alert permission — because the relay pushes `apns-push-type: background`
  // with no visible content; the app composes local notifications itself.

  private func registerPushTokenChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "elix/push_token",
      binaryMessenger: messenger
    )
    pushTokenChannel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "requestToken" else {
        result(FlutterMethodNotImplemented)
        return
      }
      #if targetEnvironment(simulator)
        // The simulator has no APNS; report "unavailable" instead of hanging.
        result(nil)
      #else
        self?.pendingPushTokenResults.append(result)
        UIApplication.shared.registerForRemoteNotifications()
      #endif
    }
  }

  override func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    super.application(
      application,
      didRegisterForRemoteNotificationsWithDeviceToken: deviceToken
    )
    let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
    for result in pendingPushTokenResults { result(hex) }
    pendingPushTokenResults.removeAll()
  }

  override func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    super.application(
      application,
      didFailToRegisterForRemoteNotificationsWithError: error
    )
    for result in pendingPushTokenResults { result(nil) }
    pendingPushTokenResults.removeAll()
  }

  override func application(
    _ application: UIApplication,
    didReceiveRemoteNotification userInfo: [AnyHashable: Any],
    fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
  ) {
    // Content-free wake: nudge the Dart side to run a bounded sync pass when
    // the engine is alive (foreground/backgrounded). Cold-start background
    // execution is deliberately out of scope here — opening the app syncs.
    guard let channel = pushTokenChannel else {
      completionHandler(.noData)
      return
    }

    var completed = false
    let finish: (UIBackgroundFetchResult) -> Void = { result in
      guard !completed else { return }
      completed = true
      completionHandler(result)
    }
    // APNs gives background pushes a limited execution window. Keep a native
    // safety deadline even if a transport call on the Dart side gets stuck.
    DispatchQueue.main.asyncAfter(deadline: .now() + 25) {
      finish(.failed)
    }
    channel.invokeMethod("wakeReceived", arguments: nil) { result in
      finish(result is FlutterError ? .failed : .newData)
    }
  }

  private func registerEmbeddingChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "ansible_node/embedding",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "embed" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard
        let args = call.arguments as? [String: Any],
        let text = args["text"] as? String
      else {
        result(FlutterError(
          code: "invalid_arguments",
          message: "Missing or invalid 'text' argument",
          details: nil
        ))
        return
      }
      if #available(iOS 14.0, *) {
        if let embedding = NLEmbedding.sentenceEmbedding(for: .traditionalChinese) {
          let vector = embedding.vector(for: text) ?? []
          result(vector)
        } else {
          result(FlutterError(
            code: "model_unavailable",
            message: "NLEmbedding for traditionalChinese not available",
            details: nil
          ))
        }
      } else {
        result(FlutterError(
          code: "unsupported_os",
          message: "Sentence embedding requires iOS 14.0+",
          details: nil
        ))
      }
    }
  }

  private func registerBackupPolicyChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "ansible_node/backup_policy", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "prepareRemoteMirrorDirectory" ||
              call.method == "prepareProtectedNoBackupDirectory" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard
        let args = call.arguments as? [String: Any],
        let name = args["name"] as? String,
        !name.isEmpty,
        name.count <= 64,
        name.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil
      else {
        result(FlutterError(code: "invalid_arguments", message: "Missing no-backup directory name", details: nil))
        return
      }

      do {
        let support = try FileManager.default.url(
          for: .applicationSupportDirectory,
          in: .userDomainMask,
          appropriateFor: nil,
          create: true
        )
        var directory = support.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try directory.setResourceValues(resourceValues)
        if call.method == "prepareProtectedNoBackupDirectory" {
          try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUnlessOpen],
            ofItemAtPath: directory.path
          )
        }
        result(directory.path)
      } catch {
        result(FlutterError(code: "backup_policy_failed", message: error.localizedDescription, details: nil))
      }
    }
  }
}

private struct MyDataNativeCompletedDownload {
  let sessionID: String
  let fileURL: URL
}

private final class MyDataNativeDownloadController: UIViewController,
  WKNavigationDelegate, WKDownloadDelegate, WKUIDelegate {
  private static let maximumBytes: Int64 = 25 * 1024 * 1024
  static let allowedDocuments = [
    "mydata-income": "personal/detail/API.syWqjr4flJ",
    "mydata-labor-insurance": "personal/detail/API.UZQkKbsOpz",
    "mydata-health-insurance": "personal/detail/API.zH584wn59r",
    "mydata-nhi-premium": "personal/detail/API.1qIr0nM0BT",
    "mydata-tax-cert": "personal/detail/API.TeV2Md7SIx",
    "mydata-labor-pension": "personal/detail/API.yqkllwwTYl",
    "mydata-land": "personal/detail/API.KvvyRZSc5K",
    "mydata-household": "personal/detail/API.UDauDOLyZg",
  ]

  private let documentID: String
  private let itemPath: String
  private let scratchDirectory: URL
  private let completion: (Result<MyDataNativeCompletedDownload?, Error>) -> Void
  private var destination: URL?
  private var completed = false
  private lazy var webView: WKWebView = {
    let value = WKWebView(frame: .zero)
    value.navigationDelegate = self
    value.uiDelegate = self
    value.allowsBackForwardNavigationGestures = true
    return value
  }()

  init(
    documentID: String,
    itemPath: String,
    completion: @escaping (Result<MyDataNativeCompletedDownload?, Error>) -> Void
  ) throws {
    self.documentID = documentID
    self.itemPath = itemPath
    self.completion = completion
    let support = try FileManager.default.url(
      for: .applicationSupportDirectory,
      in: .userDomainMask,
      appropriateFor: nil,
      create: true
    )
    scratchDirectory = support.appendingPathComponent("MyDataDownloadScratch", isDirectory: true)
    super.init(nibName: nil, bundle: nil)
    try? FileManager.default.removeItem(at: scratchDirectory)
    try FileManager.default.createDirectory(at: scratchDirectory, withIntermediateDirectories: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    var mutable = scratchDirectory
    try mutable.setResourceValues(values)
    try FileManager.default.setAttributes(
      [.protectionKey: FileProtectionType.completeUnlessOpen],
      ofItemAtPath: scratchDirectory.path
    )
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func loadView() { view = webView }

  override func viewDidLoad() {
    super.viewDidLoad()
    title = "MyData"
    navigationItem.leftBarButtonItem = UIBarButtonItem(
      barButtonSystemItem: .close,
      target: self,
      action: #selector(cancel)
    )
    guard let url = URL(string: "https://mydata.nat.gov.tw/\(itemPath)") else {
      finish(.failure(URLError(.badURL)))
      return
    }
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
    request.setValue("no-cache, no-store", forHTTPHeaderField: "Cache-Control")
    webView.load(request)
  }

  deinit {
    if !completed { try? FileManager.default.removeItem(at: scratchDirectory) }
  }

  @objc private func cancel() {
    try? FileManager.default.removeItem(at: scratchDirectory)
    finish(.success(nil))
  }

  private func finish(_ outcome: Result<MyDataNativeCompletedDownload?, Error>) {
    guard !completed else { return }
    completed = true
    switch outcome {
    case .success(.some): break
    case .success(.none), .failure:
      try? FileManager.default.removeItem(at: scratchDirectory)
    }
    dismiss(animated: true) { self.completion(outcome) }
  }

  func webView(
    _ webView: WKWebView,
    decidePolicyFor navigationAction: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    guard let url = navigationAction.request.url else {
      decisionHandler(.cancel)
      return
    }
    if url.scheme?.lowercased() == "mobilemoica" {
      UIApplication.shared.open(url)
      decisionHandler(.cancel)
      return
    }
    guard url.scheme?.lowercased() == "https" else {
      decisionHandler(.cancel)
      return
    }
    decisionHandler(navigationAction.shouldPerformDownload ? .download : .allow)
  }

  func webView(
    _ webView: WKWebView,
    decidePolicyFor navigationResponse: WKNavigationResponse,
    decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
  ) {
    guard let response = navigationResponse.response as? HTTPURLResponse else {
      decisionHandler(.cancel)
      return
    }
    let disposition = response.value(forHTTPHeaderField: "Content-Disposition")?.lowercased() ?? ""
    decisionHandler(disposition.contains("attachment") ? .download : .allow)
  }

  func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
    download.delegate = self
  }

  func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
    download.delegate = self
  }

  func download(
    _ download: WKDownload,
    decideDestinationUsing response: URLResponse,
    suggestedFilename: String
  ) async -> URL? {
    guard response.url?.scheme?.lowercased() == "https",
          response.url?.host?.lowercased() == "mydata.nat.gov.tw",
          response.url?.port == nil || response.url?.port == 443,
          response.expectedContentLength <= 0 || response.expectedContentLength <= Self.maximumBytes else {
      return nil
    }
    let file = scratchDirectory.appendingPathComponent("\(UUID().uuidString).download")
    destination = file
    return file
  }

  func downloadDidFinish(_ download: WKDownload) {
    guard let destination,
          let attributes = try? FileManager.default.attributesOfItem(atPath: destination.path),
          let size = attributes[.size] as? NSNumber,
          size.int64Value > 0,
          size.int64Value <= Self.maximumBytes else {
      finish(.failure(URLError(.cannotCreateFile)))
      return
    }
    let sessionID = UUID().uuidString
    finish(.success(MyDataNativeCompletedDownload(sessionID: sessionID, fileURL: destination)))
  }

  func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
    try? FileManager.default.removeItem(at: scratchDirectory)
    finish(.failure(error))
  }

  func webView(
    _ webView: WKWebView,
    runJavaScriptAlertPanelWithMessage message: String,
    initiatedByFrame frame: WKFrameInfo,
    completionHandler: @escaping () -> Void
  ) {
    let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
    present(alert, animated: true)
  }

  func webView(
    _ webView: WKWebView,
    runJavaScriptConfirmPanelWithMessage message: String,
    initiatedByFrame frame: WKFrameInfo,
    completionHandler: @escaping (Bool) -> Void
  ) {
    let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
    alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
    present(alert, animated: true)
  }

  func webView(
    _ webView: WKWebView,
    runJavaScriptTextInputPanelWithPrompt prompt: String,
    defaultText: String?,
    initiatedByFrame frame: WKFrameInfo,
    completionHandler: @escaping (String?) -> Void
  ) {
    let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
    alert.addTextField { $0.text = defaultText }
    alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(nil) })
    alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak alert] _ in
      completionHandler(alert?.textFields?.first?.text)
    })
    present(alert, animated: true)
  }
}

private extension Data {
  init?(hex: String) {
    guard hex.count.isMultiple(of: 2) else { return nil }
    var data = Data(capacity: hex.count / 2)
    var index = hex.startIndex
    while index < hex.endIndex {
      let next = hex.index(index, offsetBy: 2)
      guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
      data.append(byte)
      index = next
    }
    self = data
  }
}
