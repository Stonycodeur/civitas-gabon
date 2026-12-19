<?php

// Test autonome : php backend/tests/Standalone/intake_test.php
require __DIR__.'/../../app/Modules/Crypto/Kms.php';
require __DIR__.'/../../app/Modules/Crypto/SimulatedKms.php';
require __DIR__.'/../../app/Modules/Crypto/EnvelopeCrypto.php';
require __DIR__.'/../../app/Modules/Crypto/IntakeCrypto.php';
use App\Modules\Crypto\EnvelopeCrypto;
use App\Modules\Crypto\IntakeCrypto;
use App\Modules\Crypto\SimulatedKms;

$ok = 0;
$ko = 0;
function check(string $n, bool $c): void
{
    global $ok, $ko;
    $c ? $ok++ : $ko++;
    echo ($c ? '  ok   ' : '  FAIL ').$n."\n";
}
function throws(callable $f): bool
{
    try {
        $f();

        return false;
    } catch (Throwable) {
        return true;
    }
}

$out = shell_exec('php '.escapeshellarg(__DIR__.'/../../../infra/scripts/gen-dev-secrets.php'));
preg_match_all('/^([A-Z_]+)=(.+)$/m', (string) $out, $m);
$v = array_combine($m[1], $m[2]);
check('générateur : 11 secrets produits', count($v) === 11);
check('générateur : clés de 32 octets', strlen(base64_decode($v['KMS_SIM_KEY'])) === 32 && strlen(base64_decode($v['BLIND_INDEX_KEY'])) === 32 && strlen(base64_decode($v['OTP_HMAC_KEY'])) === 32);
check('générateur : deux exécutions, deux jeux différents', $out !== shell_exec('php '.escapeshellarg(__DIR__.'/../../../infra/scripts/gen-dev-secrets.php')));
$kms = new SimulatedKms($v['KMS_SIM_KEY'], false);
$in = new IntakeCrypto($kms, $v['PORTAL_INTAKE_DEK_WRAPPED']);
$c = ['child_last_name' => 'DUPONT', 'birth_date' => '2026-11-15'];
$blob = $in->seal($c);
check('aller-retour', $in->open($blob) == $c);
check('texte clair absent du blob', ! str_contains($blob, 'DUPONT'));
check('chiffrements distincts (IV unique)', $in->seal($c) !== $blob);
check('altération détectée', throws(function () use ($in, $blob) {
    $b = $blob;
    $b[strlen($b) - 1] = $b[strlen($b) - 1] ^ "\x01";
    $in->open($b);
}));
check('clé de réception ≠ clé d\'établissement (AAD)', throws(fn () => EnvelopeCrypto::decrypt($blob, 'est:X', fn () => $kms->unwrap(base64_decode($v['PORTAL_INTAKE_DEK_WRAPPED'])))));
check('autre clé maîtresse : refusé', throws(fn () => (new IntakeCrypto(new SimulatedKms(base64_encode(random_bytes(32)), false), $v['PORTAL_INTAKE_DEK_WRAPPED']))->open($blob)));
check('clé de réception absente : refusée', throws(fn () => new IntakeCrypto($kms, '')));
echo "\nRésultat : $ok réussis, $ko échoués\n";
exit($ko ? 1 : 0);
