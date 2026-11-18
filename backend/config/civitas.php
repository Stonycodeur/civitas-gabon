<?php
return [
    'mode' => env('CIVITAS_MODE', 'central'),            // central | local
    'demo_mode' => (bool) env('DEMO_MODE', false),        // doit rester false en production (S-24)
    'setup_token' => env('SETUP_TOKEN'),                  // protège /setup/first-run
    'kms_sim_key' => env('KMS_SIM_KEY'),                  // SIMULATEUR : 32 octets en base64, jamais en production
    'blind_index_key' => env('BLIND_INDEX_KEY'),          // secret des index aveugles (base64, 32 octets), depuis le gestionnaire de secrets
    'signature_sim_key' => env('SIGNATURE_SIM_KEY'),      // SIMULATEUR de signature (aucune valeur juridique), jamais en production
    'access_ttl_minutes' => 15,                           // jeton d'accès : 15 minutes maximum
    'refresh_ttl_days' => 30,
    // Motifs de consultation nominative transversale (liste fermée, journalisés)
    'access_motives' => ['verification_authenticite', 'enquete_fraude', 'demande_judiciaire', 'creation_administrateur', 'audit_mandate', 'assistance_citoyen'],
];
