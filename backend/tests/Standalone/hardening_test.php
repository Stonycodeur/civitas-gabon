<?php

// Test autonome : php backend/tests/Standalone/hardening_test.php
require __DIR__.'/../../app/Modules/Core/Http/SecurityHeaders.php';
require __DIR__.'/../../app/Modules/Core/RateLimitKeys.php';
use App\Modules\Core\Http\SecurityHeaders as H;
use App\Modules\Core\RateLimitKeys as K;

$ok = 0;
$ko = 0;
function check(string $n, bool $c): void
{
    global $ok, $ko;
    $c ? $ok++ : $ko++;
    echo ($c ? '  ok   ' : '  FAIL ').$n."\n";
}
foreach (['api' => H::api(), 'portail' => H::portal()] as $nom => $h) {
    $csp = $h['Content-Security-Policy'];
    check("$nom : CSP sans unsafe-inline, unsafe-eval ni joker", ! str_contains($csp, 'unsafe') && ! str_contains($csp, '*') && ! preg_match('#https?:#', $csp));
    check("$nom : aucun cadre possible (frame-ancestors none + X-Frame-Options DENY)", str_contains($csp, "frame-ancestors 'none'") && $h['X-Frame-Options'] === 'DENY');
    check("$nom : base-uri verrouillé", str_contains($csp, "base-uri 'none'"));
    check("$nom : HSTS d'au moins un an", preg_match('/max-age=(\d+)/', $h['Strict-Transport-Security'], $m) && (int) $m[1] >= 31536000);
    check("$nom : jamais de cache (données nominatives)", str_contains($h['Cache-Control'], 'no-store') && $h['Pragma'] === 'no-cache');
    check("$nom : nosniff, pas de référent, ressources même origine", $h['X-Content-Type-Options'] === 'nosniff' && $h['Referrer-Policy'] === 'no-referrer' && $h['Cross-Origin-Resource-Policy'] === 'same-origin');
    check("$nom : microphone et paiement interdits", str_contains($h['Permissions-Policy'], 'microphone=()') && str_contains($h['Permissions-Policy'], 'payment=()'));
}
check('API : aucune ressource chargeable (default-src none)', str_contains(H::api()['Content-Security-Policy'], "default-src 'none'"));
check('API : géolocalisation et caméra interdites', str_contains(H::api()['Permissions-Policy'], 'geolocation=()') && str_contains(H::api()['Permissions-Policy'], 'camera=()'));
check('portail : géolocalisation et caméra autorisées pour lui seul (formulaire de signalement)', str_contains(H::portal()['Permissions-Policy'], 'geolocation=(self)') && str_contains(H::portal()['Permissions-Policy'], 'camera=(self)'));
check('portail : scripts et styles de même origine uniquement', str_contains(H::portal()['Content-Security-Policy'], "script-src 'self'") && str_contains(H::portal()['Content-Security-Policy'], "style-src 'self'") && str_contains(H::portal()['Content-Security-Policy'], "form-action 'self'"));
check('limitation : l\'adresse électronique n\'apparaît jamais en clair dans la clé', ! str_contains(K::login('1.2.3.4', 'Jean.Dupont@Example.invalid'), 'dupont') && ! str_contains(K::login('1.2.3.4', 'Jean.Dupont@Example.invalid'), '@'));
check('limitation : casse et espaces ignorés (impossible de contourner en variant l\'écriture)', K::login('1.2.3.4', ' JEAN.dupont@example.invalid ') === K::login('1.2.3.4', 'jean.dupont@example.invalid'));
check('limitation : une autre adresse IP = une autre clé', K::login('1.2.3.4', 'a@b.c') !== K::login('1.2.3.5', 'a@b.c'));
check('limitation : un autre compte = une autre clé', K::login('1.2.3.4', 'a@b.c') !== K::login('1.2.3.4', 'x@b.c'));
check('limitation API : par compte ET par IP, anonymes distingués', K::api('u1', '1.1.1.1') !== K::api('u2', '1.1.1.1') && K::api(null, '1.1.1.1') === 'api|anon|1.1.1.1' && K::apiIp('1.1.1.1') !== K::api('u1', '1.1.1.1'));
echo "\nRésultat : $ok réussis, $ko échoués\n";
exit($ko ? 1 : 0);
