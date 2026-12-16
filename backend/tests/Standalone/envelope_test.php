<?php

// Test autonome (sans Laravel ni base) : php backend/tests/Standalone/envelope_test.php
require __DIR__.'/../../app/Modules/Crypto/Kms.php';
require __DIR__.'/../../app/Modules/Crypto/SimulatedKms.php';
require __DIR__.'/../../app/Modules/Crypto/EnvelopeCrypto.php';
use App\Modules\Crypto\EnvelopeCrypto as E;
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

$kms = new SimulatedKms(base64_encode(random_bytes(32)), false);
$dek = E::newDek();
$aad = 'est:A';
$blob = E::encrypt('{"child":"Fictif"}', $aad, $dek, 3);
$prov = fn (int $v) => $dek;
check('aller-retour', E::decrypt($blob, $aad, $prov) === '{"child":"Fictif"}');
check('version de clé lue dans le blob', unpack('N', substr($blob, 1, 4))[1] === 3);
check('IV différent à chaque chiffrement', E::encrypt('x', $aad, $dek, 1) !== E::encrypt('x', $aad, $dek, 1));
check('le texte clair n\'apparaît pas', ! str_contains($blob, 'Fictif'));
check('contexte (AAD) différent : refusé', throws(fn () => E::decrypt($blob, 'est:B', $prov)));
$t = $blob;
$t[strlen($t) - 1] = $t[strlen($t) - 1] ^ "\x01";
check('texte chiffré altéré : refusé', throws(fn () => E::decrypt($t, $aad, $prov)));
$t = $blob;
$t[20] = $t[20] ^ "\x01";
check('étiquette GCM altérée : refusée', throws(fn () => E::decrypt($t, $aad, $prov)));
check('mauvaise clé : refusé', throws(fn () => E::decrypt($blob, $aad, fn () => E::newDek())));
check('blob tronqué : refusé', throws(fn () => E::decrypt(substr($blob, 0, 20), $aad, $prov)));
$w = $kms->wrap($dek);
check('clé de données enveloppée puis récupérée', $kms->unwrap($w) === $dek);
check('clé enveloppée altérée : refusée', throws(function () use ($kms, $w) {
    $w[30] = $w[30] ^ "\x01";
    $kms->unwrap($w);
}));
check('KMS simulé refusé en production', throws(fn () => new SimulatedKms(base64_encode(random_bytes(32)), true)));
check('clé maîtresse de mauvaise taille refusée', throws(fn () => new SimulatedKms(base64_encode('court'), false)));
$s = random_bytes(32);
check('index aveugle déterministe', E::blindIndex('Dupont  Jean', 'A', $s) === E::blindIndex(' dupont jean ', 'A', $s));
check('index aveugle : contextes séparés', E::blindIndex('x', 'A', $s) !== E::blindIndex('x', 'B', $s));
check('index aveugle : secrets séparés', E::blindIndex('x', 'A', $s) !== E::blindIndex('x', 'A', random_bytes(32)));
check('index aveugle : 32 octets, sans la valeur', strlen(E::blindIndex('x', 'A', $s)) === 32);
check('JSON canonique indépendant de l\'ordre', E::canonicalJson(['b' => 1, 'a' => ['y' => 2, 'x' => 1]]) === E::canonicalJson(['a' => ['x' => 1, 'y' => 2], 'b' => 1]));
echo "\nRésultat : $ok réussis, $ko échoués\n";
exit($ko ? 1 : 0);
