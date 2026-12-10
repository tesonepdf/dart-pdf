# dart_pdf_editor_secure_storage

Optional platform-secure implementations of the signing-identity and PDF
form-secret stores defined by `dart_pdf_editor`.

```yaml
dependencies:
  dart_pdf_editor: ^13.0.0
  dart_pdf_editor_secure_storage: ^0.1.0
```

```dart
import 'package:dart_pdf_editor_secure_storage/dart_pdf_editor_secure_storage.dart';

final identityStore = SecureIdentityStore();
final formSecretStore = SecureFormSecretStore();
```

The package uses `flutter_secure_storage` on platforms with a Keychain or
Keystore. Keep form secrets in memory on the web; browser storage is not a
secure-storage substitute.

The existing key prefixes and index layout are preserved, so identities and
form secrets saved by earlier app versions remain available after migration.

On migration, keep `PdfIdentityStore`, `PdfFormSecretStore`, and the in-memory
stores imported from `dart_pdf_editor`; import `SecureIdentityStore` and
`SecureFormSecretStore` from this optional package.
