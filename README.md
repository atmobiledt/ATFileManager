# AT File Manager

Native SwiftUI iOS file manager. The source archive is `ATFileManager-source.zip`.

## CI build
GitHub Actions runs on macOS 26 / Xcode and builds an unsigned iOS app using the current iOS SDK. The project deployment target remains iOS 16.0.

Open **Actions → iOS Build (unsigned IPA)** and run the workflow, or push to `main`. Download the `ATFileManager-iOS-unsigned` artifact for the unsigned IPA and source ZIP.

The IPA is unsigned; Sideloadly or AltStore must sign it with your Apple ID/provisioning before installation. No signing credentials are stored in this repository.

The app manages files explicitly imported into its own Documents sandbox and does not access other apps' private containers or bypass device protections.
