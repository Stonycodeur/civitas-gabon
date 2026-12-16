<?php

return [
    'mode' => env('CIVITAS_MODE', 'central'),            // central | local
    'demo_mode' => (bool) env('DEMO_MODE', false),        // doit rester false en production (S-24)
    'setup_token' => env('SETUP_TOKEN'),                  // protège /setup/first-run
    'kms_sim_key' => env('KMS_SIM_KEY'),                  // SIMULATEUR : 32 octets en base64, jamais en production
    'blind_index_key' => env('BLIND_INDEX_KEY'),          // secret des index aveugles (base64, 32 octets), depuis le gestionnaire de secrets
    'signature_sim_key' => env('SIGNATURE_SIM_KEY'),      // SIMULATEUR de signature (aucune valeur juridique), jamais en production
    'otp_hmac_key' => env('OTP_HMAC_KEY'),                // HMAC des codes SMS (base64, 32 octets)
    'phone_hash_key' => env('PHONE_HASH_KEY'),            // index aveugle des numéros de téléphone (base64, 32 octets)
    'ussd_secret' => env('USSD_SHARED_SECRET'),           // secret partagé avec l'opérateur (signature des requêtes USSD)
    'portal_intake_dek' => env('PORTAL_INTAKE_DEK_WRAPPED'), // clé de réception des dépôts avant connexion, enveloppée par le KMS
    'kiosk' => (bool) env('PORTAL_KIOSK', false),         // true sur une borne : fin de session automatique, aucune donnée conservée
    'ctx_secret' => env('CTX_SECRET'),                       // secret de scellement du contexte (hex, 32 octets min.), aussi installé en base
    'migration_username' => env('DB_MIGRATION_USERNAME'),   // compte de migration distinct du compte applicatif
    'migration_password' => env('DB_MIGRATION_PASSWORD'),
    'scan_service_user_id' => env('SCAN_SERVICE_USER_ID'),  // compte de service d'analyse antivirus
    'scan_service_path' => env('SCAN_SERVICE_PATH'),
    'payment_webhook_secret' => env('PAYMENT_WEBHOOK_SECRET'),  // secret partagé avec le prestataire de paiement (signature HMAC des retours)
    'receipt_seal_key' => env('RECEIPT_SEAL_KEY'),              // clé du sceau des reçus (base64, 32 octets) : hors base de données
    'access_ttl_minutes' => 15,                           // jeton d'accès : 15 minutes maximum
    'refresh_ttl_days' => 30,
    // Motifs de consultation nominative transversale (liste fermée, journalisés)
    'access_motives' => ['verification_authenticite', 'enquete_fraude', 'demande_judiciaire', 'creation_administrateur', 'audit_mandate', 'assistance_citoyen'],
];
