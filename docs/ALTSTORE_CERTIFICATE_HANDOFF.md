# AltStore Classic ↔ ATFileManager certificate handoff

## Shared channel

The custom AltStore Classic fork and ATFileManager use the same App Group:

`group.com.atmobiledt.ATFileManager`

Both applications must be signed by the same Apple Developer Team, and this App Group must be registered and included in both provisioning profiles. The custom AltStore fork stores its App Group identifier in `ALTAppGroups`; ATFileManager declares the same identifier in `ATAppGroupIdentifiers` and its signed entitlements.

## Export from AltStore

1. Sign in to the custom AltStore Classic build and allow it to create its signing identity.
2. Open Settings → Techy Things → **Export Signing Certificate**.
3. AltStore reads the signing P12 from its own Keychain, encrypts it using a cryptographically random one-time passphrase, and writes the encrypted `.p12` plus a small handoff manifest into the shared App Group's `ATFileManagerHandoff` directory.
4. The manifest contains the filename, one-time passphrase and creation time. It is protected by iOS file protection and is accessible only to apps signed with the matching App Group entitlement.
5. If the shared App Group is unavailable, use **Share .p12** and **Copy Password** as a manual fallback.

## Import in ATFileManager

When ATFileManager becomes active, it checks only the exact shared App Group identifier above. If a valid handoff manifest and P12 file exist, it opens the certificate confirmation sheet and pre-fills the one-time passphrase. The user must still tap **Xác thực & lưu**. ATFileManager validates the PKCS#12 identity/private key and stores the encrypted payload and passphrase in its own Keychain using `WhenUnlockedThisDeviceOnly`. After a successful import, the shared P12 and manifest are deleted.

The regular Files importer and iOS document-open handoff remain available as manual fallback paths.

## Security boundaries

- No app reads the other app's private sandbox or private Keychain.
- The P12 is encrypted before leaving AltStore's Keychain.
- The handoff is limited to the explicitly provisioned App Group; it does not grant broader filesystem access.
- ATFileManager requires explicit user confirmation before importing.
- Importing a certificate does not make ATFileManager a code signer. AltStore remains responsible for signing and installing apps.
- If either app is signed by a different Team ID, or the shared App Group is missing from a provisioning profile, automatic handoff is unavailable; use the manual export/share flow instead.
