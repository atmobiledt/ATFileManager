# ATFileManager Patch Manifest — schema v1

Patch Engine accepts a JSON manifest selected explicitly by the user. It writes only into the app's own Documents directory or the App Group container returned by iOS for `group.com.atmobiledt.ATFileManager`.

## Manifest shape

```json
{
  "schemaVersion": 1,
  "name": "Example configuration patch",
  "operations": [
    {
      "action": "write",
      "path": "Workspace/example.json",
      "contentBase64": "eyJlbmFibGVkIjp0cnVlfQ=="
    }
  ]
}
```

- `schemaVersion`: must be `1`.
- `name`: non-empty human-readable patch name.
- `operations`: 1–500 operations.
- `path`: relative path under the selected root. Absolute paths, empty components, `.`, `..`, backslashes and symbolic links are rejected.
- `contentBase64`: Base64-encoded bytes for write/replace/merge operations.

## Supported actions

| Action | Behavior |
|---|---|
| `write` | Create a new file or replace the existing file. |
| `replace` | Replace file bytes. |
| `delete` | Delete an existing file. |
| `mergeJSON` | Recursively merge a JSON object into an existing JSON object. |
| `mergePlist` | Recursively merge a plist dictionary into an existing plist dictionary. |

JSON/plist merge only accepts dictionary roots. Existing keys not mentioned in the patch remain unchanged; matching nested dictionaries are merged recursively; other values are replaced.

## Transaction and rollback

Before each operation, Patch Engine snapshots the original bytes or records that the file did not exist. It then applies each operation and stores a SHA-256 digest of the resulting target. If an operation fails, it attempts to restore the snapshots in reverse order.

A successful run writes a backup journal under `Documents/PatchBackups`. Rollback verifies that every target still matches the post-patch digest (or remains absent if the patch deleted it). If a target has changed since patch application, rollback stops rather than overwriting user edits. The user must select the same target root used for the patch.

## Limits and safety

- Manifest size: 20 MiB maximum.
- Per-file original/replacement payload: 20 MiB maximum.
- Merge payload: 5 MiB maximum.
- Maximum operations: 500.
- Files only; directories and symbolic links are not patch targets.
- No wildcard paths, app bundle identifiers, automatic app-container discovery, or access to another app's private sandbox.
- No elevated privileges, exploit, sandbox escape, or anti-detection behavior.
- App Group operations work only when the signed app and its provisioning profile contain the required entitlement.

This schema is an ATFileManager-specific, deliberately narrower first implementation. It is not compatible with 3105's encrypted `.3105` package format or its full multi-app patch project schema.
