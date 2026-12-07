# Application des agents (Flutter)
**⚠ Ce code n'a JAMAIS été compilé ni analysé** : l'environnement de génération n'avait ni Flutter ni Dart. À valider en CI (`flutter analyze`, `flutter test`).

- Base locale : `sqlite3` + `sqlcipher_flutter_libs` (SQLCipher). La base **refuse de s'ouvrir** si SQLCipher est absent. Clé 256 bits dans le Keystore/Keychain.
  Écart au cahier : Drift n'est pas utilisé (génération de code impossible ici) — voir docs/DECISIONS.md D-036.
- Identité d'appareil : Ed25519 (`cryptography`), graine dans le Keystore/Keychain. Format des opérations signées partagé avec le serveur : `docs/sync-test-vectors.json`.
- Construire un APK de test : `flutter pub get && flutter build apk --debug --dart-define=CIVITAS_API=https://<serveur>` (non exécuté ici).
- iOS : `flutter build ios` sur macOS avec Xcode ; activer Keychain Sharing ; non testé.
- Premier usage : se connecter (Internet requis), l'appareil s'enregistre puis **attend l'approbation d'un administrateur**.
