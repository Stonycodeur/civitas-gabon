<?php

// Test autonome : php backend/tests/Standalone/signature_test.php [--write-vectors]
require __DIR__.'/../../app/Modules/Sync/DeviceSignature.php';
use App\Modules\Sync\DeviceSignature as S;

$ok = 0;
$ko = 0;
function check(string $n, bool $c): void
{
    global $ok, $ko;
    $c ? $ok++ : $ko++;
    echo ($c ? '  ok   ' : '  FAIL ').$n."\n";
}

$kp = sodium_crypto_sign_keypair();
$sk = sodium_crypto_sign_secretkey($kp);
$pk = sodium_crypto_sign_publickey($kp);
$op = ['op_id' => '11111111-1111-4111-8111-111111111111', 'device_id' => '22222222-2222-4222-8222-222222222222', 'idempotency_key' => 'idem-0001', 'nonce' => 'nonce-0001',
    'client_ts' => '2026-11-18T10:00:00Z', 'action' => 'UPDATE_DRAFT', 'entity_id' => '33333333-3333-4333-8333-333333333333', 'base_version' => 2,
    'payload' => ['birth_date' => '2026-11-10', 'content' => ['child' => ['last_name' => 'Éléphant', 'first_name' => 'Zoé'], 'mother' => ['last_name' => 'Fictive']]]];
$c = S::canonical($op);
$sig = S::sign($c, $sk);
check('signature valide acceptée', S::verify($pk, $c, $sig));
check('canonique indépendant de l\'ordre des clés', S::canonical(array_reverse($op, true)) === $c);
check('canonique : ordre des clés du payload sans effet', S::canonical(['payload' => ['content' => $op['payload']['content'], 'birth_date' => '2026-11-10']] + $op) === $c);
foreach (['op_id' => '99999999-9999-4999-8999-999999999999', 'idempotency_key' => 'idem-0002', 'nonce' => 'nonce-0002', 'client_ts' => '2026-11-18T10:00:01Z',
    'action' => 'SUBMIT', 'entity_id' => '44444444-4444-4444-8444-444444444444', 'base_version' => 3, 'device_id' => '55555555-5555-4555-8555-555555555555'] as $k => $v) {
    check("champ « $k » modifié : signature refusée", ! S::verify($pk, S::canonical([$k => $v] + $op), $sig));
}
$t = $op;
$t['payload']['content']['child']['first_name'] = 'Zoe';
check('contenu du payload modifié : signature refusée', ! S::verify($pk, S::canonical($t), $sig));
check('mauvaise clé publique : refusée', ! S::verify(sodium_crypto_sign_publickey(sodium_crypto_sign_keypair()), $c, $sig));
$bad = $sig;
$bad[0] = $bad[0] ^ "\x01";
check('signature altérée : refusée', ! S::verify($pk, $c, $bad));
check('signature tronquée : refusée', ! S::verify($pk, $c, substr($sig, 0, 10)));
check('clé publique invalide : refusée', ! S::verify('court', $c, $sig));
check('base_version absente : « - »', str_contains(S::canonical(['base_version' => null] + $op), "\n-\n"));
check('payload vide : empreinte de « {} » (et non « [] »)', S::payloadSha256([]) === hash('sha256', '{}'));
check('payload vide : canonique identique à un objet vide', S::canonical(['payload' => []] + $op) === S::canonical(['payload' => new stdClass] + $op));
check('signature déterministe (Ed25519)', S::sign($c, $sk) === $sig);

// Vecteurs partagés avec le client Flutter : graine fixe => mêmes octets des deux côtés.
$seedKp = sodium_crypto_sign_seed_keypair(implode('', array_map('chr', range(0, 31))));
$vec = ['seed_hex' => bin2hex(implode('', array_map('chr', range(0, 31)))), 'public_key_b64' => base64_encode(sodium_crypto_sign_publickey($seedKp)), 'op' => $op,
    'canonical' => S::canonical($op), 'signature_b64' => base64_encode(S::sign(S::canonical($op), sodium_crypto_sign_secretkey($seedKp)))];
$file = __DIR__.'/../../../docs/sync-test-vectors.json';
if (in_array('--write-vectors', $argv ?? [], true)) {
    file_put_contents($file, json_encode($vec, JSON_PRETTY_PRINT | JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES)."\n");
}
$stored = json_decode(file_get_contents($file), true);
check('vecteurs de test à jour (docs/sync-test-vectors.json)', $stored === json_decode(json_encode($vec), true));
check('vecteur : signature vérifiable', S::verify(base64_decode($stored['public_key_b64']), $stored['canonical'], base64_decode($stored['signature_b64'])));
echo "\nRésultat : $ok réussis, $ko échoués\n";
exit($ko ? 1 : 0);
