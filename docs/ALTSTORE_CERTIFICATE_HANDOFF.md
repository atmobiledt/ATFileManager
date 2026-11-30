# AltStore certificate handoff (custom-fork integration)

This bridge deliberately uses an explicit iOS document handoff. ATFileManager cannot read AltStore's private Keychain, and matching app names or installing both apps does not grant shared-container access.

## ATFileManager receiver (implemented in this branch)

- Registers the PKCS#12 UTI `com.rsa.pkcs-12` in `Info.plist`.
- iOS routes a user-opened `.p12` / `.pfx` file to `ContentView.onOpenURL`.
- The certificate screen receives that URL and immediately presents the password-entry sheet.
- The user must tap **Xác thực & lưu**. The app validates the identity using `SecPKCS12Import` and stores the encrypted P12 payload plus passphrase in its own Keychain item (`WhenUnlockedThisDeviceOnly`).
- The existing Files picker remains as the manual fallback.

No import occurs merely because a URL was delivered; no private key is exported or imported without the user's explicit handoff and confirmation.

## Custom AltStore fork: export behavior

Add a clearly labeled **Export signing certificate for ATFileManager** action in an authenticated settings/account screen. Do not run it automatically in the background or during authentication.

The action should:

1. Read `Keychain.shared.signingCertificate` and decode it as `ALTCertificate(p12Data: data, password: nil)`.
2. Verify that the active team is authenticated and the certificate has a private key.
3. Present a confirmation that explains that the private signing key will leave AltStore's sandbox.
4. Generate a fresh, one-time passphrase with `SecRandomCopyBytes` (do not reuse or reveal `machineIdentifier`).
5. Create an encrypted P12 using the existing AltSign API `certificate.encryptedP12Data(withPassword: passphrase)`.
6. Write the encrypted P12 to a uniquely named temporary `.p12` file and present `UIActivityViewController` so the user can open/share it with ATFileManager.
7. Display the one-time passphrase with a **Copy password** action. Never attach the passphrase as a sidecar file, log it, or upload it.
8. Delete the temporary file when the activity controller completes or is dismissed. Clear the displayed passphrase when the export sheet closes.

Illustrative helper for the custom AltStore fork (the UI action must call this only after explicit confirmation):

```swift
import AltSign
import Security
import UIKit

enum ATFileManagerCertificateExportError: Error {
    case missingCertificate
    case randomGenerationFailed(OSStatus)
    case encryptionFailed
}

struct ATFileManagerCertificateExport {
    let fileURL: URL
    let oneTimePassphrase: String

    static func prepare() throws -> Self {
        guard
            let data = Keychain.shared.signingCertificate,
            let certificate = ALTCertificate(p12Data: data, password: nil),
            certificate.privateKey != nil
        else {
            throw ATFileManagerCertificateExportError.missingCertificate
        }

        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else {
            throw ATFileManagerCertificateExportError.randomGenerationFailed(status)
        }

        let passphrase = Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")

        guard let encryptedP12 = certificate.encryptedP12Data(withPassword: passphrase) else {
            throw ATFileManagerCertificateExportError.encryptionFailed
        }

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ATFileManager-Signing-Identity-\(UUID().uuidString).p12")
        try encryptedP12.write(to: url, options: [.atomic, .completeFileProtection])
        return Self(fileURL: url, oneTimePassphrase: passphrase)
    }
}
```

The fork still needs to add the action and presentation lifecycle around this helper, then build and test the custom AltStore app. The upstream `altstoreio/AltStore` repository is not modified by this project branch.

## Security boundary

- Export is opt-in and requires confirmation every time.
- No attempt is made to read AltStore's Keychain from ATFileManager.
- No machine identifier, Apple ID password, or Apple session token is transferred.
- P12 private-key export is limited to the user's selected share destination.
- If the custom AltStore fork is unavailable or export fails, use the existing manual Files import flow.
