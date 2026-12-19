<?php

// Test autonome : php backend/tests/Standalone/context_seal_test.php  (l'accord avec la vérification de la base est prouvé par le banc d'essai de bout en bout)
require __DIR__.'/../../app/Modules/Core/ContextSeal.php';
use App\Modules\Core\ContextSeal as C;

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
    } catch (InvalidArgumentException) {
        return true;
    }
}
$K = str_repeat('ab', 32);
$P = 'gabon.estuaire.libreville.arr1';
$U = '11111111-1111-1111-1111-111111111111';
$s = C::sign($K, $P, $U, false);
check('signature : 64 caractères hexadécimaux', preg_match('/^[0-9a-f]{64}$/', $s) === 1);
check('conforme à HMAC-SHA256 sur « chemin|utilisateur|portée » (clé = octets du secret)', $s === hash_hmac('sha256', "$P|$U|", hex2bin($K)));
check('déterministe', $s === C::sign($K, $P, $U, false));
check('le chemin fait partie du sceau', $s !== C::sign($K, 'gabon', $U, false));
check('l\'utilisateur fait partie du sceau', $s !== C::sign($K, $P, '22222222-2222-2222-2222-222222222222', false));
check('la portée nominative fait partie du sceau', $s !== C::sign($K, $P, $U, true) && C::sign($K, $P, $U, true) === hash_hmac('sha256', "$P|$U|descendants", hex2bin($K)));
check('un autre secret donne une autre signature', $s !== C::sign(str_repeat('cd', 32), $P, $U, false));
check('contexte public (sans utilisateur) : « chemin|| »', C::sign($K, $P, null, false) === hash_hmac('sha256', "$P||", hex2bin($K)) && C::sign($K, '', null, false) === hash_hmac('sha256', '||', hex2bin($K)));
check('secret trop court refusé', throws(fn () => C::sign('abcd', $P, $U, false)));
check('secret non hexadécimal refusé', throws(fn () => C::sign(str_repeat('zz', 32), $P, $U, false)));
check('secret de longueur impaire refusé', throws(fn () => C::sign(str_repeat('a', 65), $P, $U, false)));
check('secret absent (configuration manquante) refusé, jamais une signature vide', throws(fn () => C::sign('', $P, $U, false)));
check('séparateur « | » interdit dans le chemin (pas d\'ambiguïté de concaténation)', throws(fn () => C::sign($K, 'a|b', $U, false)));
check('séparateur « | » interdit dans l\'utilisateur', throws(fn () => C::sign($K, $P, 'x|y', false)));
check('majuscules acceptées pour le secret (même signature)', C::sign(strtoupper($K), $P, $U, false) === $s);
echo "\nRésultat : $ok réussis, $ko échoués\n";
exit($ko ? 1 : 0);
