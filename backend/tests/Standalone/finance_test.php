<?php

// Test autonome : php backend/tests/Standalone/finance_test.php
foreach (['Payment/WebhookSignature', 'Payment/PaymentGateway', 'Payment/SimulatedPayment', 'Storage/EvidenceValidator', 'Storage/ObjectStorage', 'Storage/LocalDiskStorage', 'Geo/GeoLink', 'Mail/EmailGateway', 'Mail/SimulatedEmail', 'Storage/EvidenceScanner', 'Storage/SimulatedScanner'] as $f) {
    require __DIR__.'/../../app/Modules/'.$f.'.php';
}
use App\Modules\Geo\GeoLink;
use App\Modules\Mail\SimulatedEmail;
use App\Modules\Payment\SimulatedPayment;
use App\Modules\Payment\WebhookSignature as W;
use App\Modules\Storage\EvidenceValidator as V;
use App\Modules\Storage\LocalDiskStorage;
use App\Modules\Storage\SimulatedScanner;

$ok = 0;
$ko = 0;
function check(string $n, bool $c): void
{
    global $ok, $ko;
    $c ? $ok++ : $ko++;
    echo ($c ? '  ok   ' : '  FAIL ').$n."\n";
}
function throws(callable $f, ?string $needle = null): bool
{
    try {
        $f();

        return false;
    } catch (Throwable $e) {
        return $needle === null || stripos($e->getMessage(), $needle) !== false;
    }
}

$s = 'secret-de-test';
$body = '{"provider_ref":"sim-1","amount_xaf":500}';
$t = '1700000000';
$sig = W::sign($s, $t, $body);
check('retour de paiement : signature valide acceptée', W::verify($s, $t, $body, $sig, 1700000100));
check('corps modifié (montant) : refusé', ! W::verify($s, $t, str_replace('500', '5', $body), $sig, 1700000100));
check('autre secret : refusé', ! W::verify('autre', $t, $body, $sig, 1700000100));
check('horodatage modifié : refusé', ! W::verify($s, '1700000001', $body, $sig, 1700000100));
check('rejeu au-delà de 5 minutes : refusé', ! W::verify($s, $t, $body, $sig, 1700000400));
check('horodatage futur lointain : refusé', ! W::verify($s, $t, $body, $sig, 1699999000));
check('signature vide ou secret vide : refusé', ! W::verify($s, $t, $body, '', 1700000100) && ! W::verify('', $t, $body, $sig, 1700000100));
check('horodatage non numérique : refusé', ! W::verify($s, 'abc', $body, $sig, 1700000100));
$cb = SimulatedPayment::callback($s, 'sim-9', 500, true, 1700000000);
check('simulateur : retour signé vérifiable', W::verify($s, $cb['headers']['X-Timestamp'], $cb['body'], $cb['headers']['X-Signature'], 1700000050));
check('simulateur de paiement refusé en production', throws(fn () => new SimulatedPayment(true)));
$g = (new SimulatedPayment(false))->initiate('PAY-X', 500, 'MOBILE_MONEY');
check('simulateur : référence prestataire d\'au moins 8 caractères, page du prestataire', strlen($g['provider_ref']) >= 8 && str_starts_with($g['redirect_url'], '/simulateur-paiement/'));

$jpeg = "\xFF\xD8\xFF\xE0".str_repeat('a', 100);
$png = "\x89PNG\r\n\x1a\n".str_repeat('b', 50);
$pdf = "%PDF-1.7\n".str_repeat('c', 50);
$mp4 = "\0\0\0\x18ftypmp42".str_repeat('d', 50);
check('JPEG reconnu', V::sniff($jpeg) === 'image/jpeg');
check('PNG reconnu', V::sniff($png) === 'image/png');
check('PDF reconnu', V::sniff($pdf) === 'application/pdf');
check('MP4 reconnu', V::sniff($mp4) === 'video/mp4');
$r = V::validate($jpeg, 'image/jpeg', 'ARR1');
check('preuve valide : empreinte, taille, clé aléatoire sans extension', $r['sha256'] === hash('sha256', $jpeg) && $r['size'] === strlen($jpeg) && preg_match('#^preuves/arr1/[0-9a-f]{32}$#', $r['key']) === 1);
check('deux dépôts du même fichier : deux clés différentes', V::validate($jpeg, 'image/jpeg', 'arr1')['key'] !== $r['key']);
check('clé conforme à la contrainte de la base', preg_match('/^[a-z0-9\/_-]{10,200}$/', $r['key']) === 1);
check('exécutable déguisé en image refusé', throws(fn () => V::validate("MZ\x90\x00".str_repeat('x', 100), 'image/jpeg', 'arr1'), 'pas accepté'));
check('type déclaré ≠ contenu réel : refusé', throws(fn () => V::validate($png, 'image/jpeg', 'arr1'), 'ne correspond pas'));
check('fichier vide refusé', throws(fn () => V::validate('', 'image/jpeg', 'arr1'), 'vide'));
check('plus de 50 Mo refusé', throws(fn () => V::validate("\xFF\xD8\xFF".str_repeat('a', V::MAX_BYTES), 'image/jpeg', 'arr1'), '50 Mo'));
check('PDF avec JavaScript refusé', throws(fn () => V::validate("%PDF-1.4\n/JavaScript (app.alert(1))", 'application/pdf', 'arr1'), 'contenu actif'));
check('PDF avec action à l\'ouverture refusé', throws(fn () => V::validate("%PDF-1.4\n/OpenAction 1 0 R", 'application/pdf', 'arr1'), 'contenu actif'));
check('PDF sans contenu actif accepté', V::validate($pdf, 'application/pdf', 'arr1')['mime'] === 'application/pdf');
check('code d\'établissement assaini dans la clé', preg_match('#^preuves/x/#', V::validate($jpeg, 'image/jpeg', '../../')['key']) === 1);

$dir = sys_get_temp_dir().'/civitas-store-'.bin2hex(random_bytes(4));
$st = new LocalDiskStorage($dir, false);
$st->put('preuves/arr1/abcdef0123456789', 'contenu');
check('stockage : aller-retour', $st->get('preuves/arr1/abcdef0123456789') === 'contenu');
check('stockage : jamais d\'écrasement', throws(fn () => $st->put('preuves/arr1/abcdef0123456789', 'autre'), 'existe déjà'));
foreach (['../etc/passwd', 'preuves/../../x/abcdef', '/etc/passwdxxxxx', 'preuves//arr1/abcdefgh', 'court', 'PREUVES/ARR1/ABCDEFGHIJ'] as $bad) {
    check("stockage : clé « $bad » refusée", throws(fn () => $st->get($bad), 'invalide'));
}
check('stockage : objet inconnu', throws(fn () => $st->get('preuves/arr1/zzzzzzzzzzzz'), 'introuvable'));
$st->delete('preuves/arr1/abcdef0123456789');
check('stockage : suppression', throws(fn () => $st->get('preuves/arr1/abcdef0123456789'), 'introuvable'));
check('stockage sur disque refusé en production', throws(fn () => new LocalDiskStorage($dir, true)));
check('fichiers stockés en 0600', (function () use ($st, $dir) {
    $st->put('preuves/arr1/perm0123456789', 'x');

    return (fileperms($dir.'/preuves/arr1/perm0123456789') & 0777) === 0600;
})());

check('localisation : Libreville dans l\'emprise', GeoLink::valid(0.39, 9.45));
check('localisation : Paris hors emprise', ! GeoLink::valid(48.85, 2.35));
check('localisation : 0,0 hors emprise', ! GeoLink::valid(0.0, 0.0));
check('lien OpenStreetMap', GeoLink::osm(0.3901, 9.4544) === 'https://www.openstreetmap.org/?mlat=0.390100&mlon=9.454400#map=18/0.390100/9.454400');
check('itinéraire et URI « geo: »', str_contains(GeoLink::directions(0.3901, 9.4544), '0.390100%2C9.454400') && GeoLink::geoUri(0.3901, 9.4544) === 'geo:0.390100,9.454400');

$log = sys_get_temp_dir().'/em-'.bin2hex(random_bytes(3)).'.log';
$em = new SimulatedEmail($log, false);
$em->send('jean.dupont@example.invalid', 'Sujet secret', 'Corps secret');
$l = (string) file_get_contents($log);
check('courriel simulé : adresse masquée, contenu jamais journalisé', str_contains($l, 'j***@example.invalid') && ! str_contains($l, 'dupont') && ! str_contains($l, 'secret'));
check('courriel simulé refusé en production', throws(fn () => new SimulatedEmail($log, true)));
$sc = new SimulatedScanner(false);
check('analyseur simulé : fichier sain', $sc->scan("\xFF\xD8\xFFabc") === 'CLEAN');
check('analyseur simulé : fichier de test EICAR détecté', $sc->scan('X5O!P%@AP[4\PZX54(P^)7CC)7}$EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*') === 'INFECTED');
check('analyseur simulé refusé en production', throws(fn () => new SimulatedScanner(true)));
echo "\nRésultat : $ok réussis, $ko échoués\n";
exit($ko ? 1 : 0);
