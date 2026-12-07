<?php
// Génère des secrets de DÉVELOPPEMENT à copier dans .env (jamais committé) : php infra/scripts/gen-dev-secrets.php
// ⚠ Valeurs jetables, pour le simulateur de KMS uniquement. En production : gestionnaire de secrets + KMS/HSM réel.
require __DIR__.'/../../backend/app/Modules/Crypto/Kms.php';
require __DIR__.'/../../backend/app/Modules/Crypto/SimulatedKms.php';
require __DIR__.'/../../backend/app/Modules/Crypto/EnvelopeCrypto.php';
use App\Modules\Crypto\{EnvelopeCrypto, SimulatedKms};

$kek = random_bytes(32); $kms = new SimulatedKms(base64_encode($kek), false);
$vars = ['KMS_SIM_KEY' => base64_encode($kek), 'BLIND_INDEX_KEY' => base64_encode(random_bytes(32)), 'SIGNATURE_SIM_KEY' => bin2hex(random_bytes(16)),
    'OTP_HMAC_KEY' => base64_encode(random_bytes(32)), 'PHONE_HASH_KEY' => base64_encode(random_bytes(32)), 'USSD_SHARED_SECRET' => bin2hex(random_bytes(24)),
    'SETUP_TOKEN' => bin2hex(random_bytes(24)), 'CTX_SECRET' => bin2hex(random_bytes(32)), 'PAYMENT_WEBHOOK_SECRET' => bin2hex(random_bytes(24)), 'RECEIPT_SEAL_KEY' => base64_encode(random_bytes(32)), 'PORTAL_INTAKE_DEK_WRAPPED' => base64_encode($kms->wrap(EnvelopeCrypto::newDek()))];
if (in_array('--check', $argv, true)) { foreach ($vars as $k => $v) if ($v === '') { fwrite(STDERR, "vide: $k\n"); exit(1); } exit(0); }
foreach ($vars as $k => $v) echo "$k=$v\n";
