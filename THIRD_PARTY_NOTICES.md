# Third-party notices

## 3105 — selected file-transfer logic

- Upstream project: [YangJiiii/3105](https://github.com/YangJiiii/3105)
- Upstream file: `ThreeOneOSFive/helpers/FileManagerService.swift`
- Upstream revision inspected: blob `efefa211c6864543f021ce707f494b4375a52b94`
- License: GNU General Public License, version 3.0 (GPL-3.0-only as supplied by the upstream LICENSE file).
- Adapted portions in `ATFileManager/ContentView.swift`: filename validation, symbolic-link rejection, collision-safe copy/move staging, and keep-both destination naming.
- Changes made for ATFileManager: reduced the transfer surface to app-owned Documents and the explicitly entitled App Group; removed the upstream ZIP/archive and container-discovery paths from this adaptation; added Vietnamese UI and ATFileManager-specific error handling.

The upstream copyright and license notices are preserved here. The full GPL-3.0 license text is in [LICENSE](../LICENSE).

## Patch workflow documentation

The patch manifest and rollback workflow were independently implemented for ATFileManager. Their safety model was informed by the 3105 patch guide, particularly canonical relative paths, pre-change backups, and safe rollback behavior. No 3105 kernel exploit, sandbox escape, anti-detection, or privileged container-access code is included.


## 3105 Patch Project architecture

The Patch Project model and workspace organization in `ATFileManager/PatchProjects3105.swift` are adapted from the public project/workspace concepts in [YangJiiii/3105](https://github.com/YangJiiii/3105), including Patch Project records, stable Bundle ID/App Group mapping and the `Application` / `AppGroup` workspace structure. The `.3105` binary package codec in `ATFileManager/AT3105CompatiblePackageCodec.swift` is adapted to the upstream 3105 format: magic header, binary Property List envelope, AES-GCM authenticated payload encryption, SHA-256 payload digests and PBKDF2-HMAC-SHA256 password key wrapping. The workspace is aligned to `Patches/<project name>/<Bundle ID>/...`.
