<?php

// Test autonome : php backend/tests/Standalone/portal_test.php
require __DIR__.'/../../app/Modules/Portal/UssdMenu.php';
require __DIR__.'/../../app/Modules/Portal/Phone.php';
use App\Modules\Portal\Phone;
use App\Modules\Portal\UssdMenu as U;

$ok = 0;
$ko = 0;
function check(string $n, bool $c): void
{
    global $ok, $ko;
    $c ? $ok++ : $ko++;
    echo ($c ? '  ok   ' : '  FAIL ').$n."\n";
}
$today = new DateTimeImmutable('2026-11-19');
$C = [['id' => 'e1', 'name' => 'Mairie Arrondissement 1'], ['id' => 'e2', 'name' => 'Mairie Arrondissement 2'], ['id' => 'e3', 'name' => 'Commune de Port-Gentil']];
$r = fn (string $t, ?array $c = null) => U::respond($t, $c ?? $C, $today);

check('menu principal', ! $r('')['end'] && str_contains($r('')['message'], 'Declarer une naissance'));
check('aide : fin de session, sans paiement', $r('3')['end'] && str_contains($r('3')['message'], 'Aucun paiement'));
check('choix invalide : fin', $r('9')['end']);
check('liste des communes numérotée', str_contains($r('1')['message'], '3. Commune de Port-Gentil'));
check('commune hors liste : fin', $r('1*4')['end'] && $r('1*0')['end'] && $r('1*x')['end']);
check('date demandée', $r('1*2')['message'] === 'Date de naissance (JJMMAAAA)');
foreach (['31022026' => 'calendrier', '1511202' => 'trop courte', 'abcdefgh' => 'lettres', '20112026' => 'futur'] as $v => $why) {
    check("date invalide ($why) : fin", $r("1*1*$v")['end'] && str_contains($r("1*1*$v")['message'], 'ate'));
}
check('naissance de plus d\'un an : à déclarer en mairie', $r('1*1*01012025')['end'] && str_contains($r('1*1*01012025')['message'], 'mairie'));
check('date du jour acceptée', ! $r('1*1*19112026')['end'] && str_contains($r('1*1*19112026')['message'], 'Nom de famille'));
check('nom avec chiffres refusé', $r('1*1*15112026*DUP0NT')['end']);
check('nom trop court refusé', $r('1*1*15112026*D')['end']);
check('apostrophe et tiret acceptés', ! $r("1*1*15112026*N'DONG-OBAME")['end']);
check('prénom demandé', $r('1*1*15112026*DUPONT')['message'] === "Prenom de l'enfant");
check('nom de la mère demandé', $r('1*1*15112026*DUPONT*ZOE')['message'] === 'Nom de famille de la mere');
$c = $r('1*2*15112026*dupont*zoe*moussavou');
check('confirmation : récapitulatif lisible', ! $c['end'] && str_contains($c['message'], 'DUPONT ZOE') && str_contains($c['message'], '15/11/2026') && str_contains($c['message'], 'MOUSSAVOU'));
$s = $r('1*2*15112026*dupont*zoe*moussavou*1');
check('validation : soumission complète', $s['end'] && $s['submission'] === ['establishment_id' => 'e2', 'birth_date' => '2026-11-15', 'child_last_name' => 'DUPONT', 'child_first_name' => 'ZOE', 'mother_last_name' => 'MOUSSAVOU']);
check('annulation : rien n\'est soumis', $r('1*2*15112026*dupont*zoe*moussavou*2')['submission'] === null && str_contains($r('1*2*15112026*dupont*zoe*moussavou*2')['message'], 'Rien'));
check('confirmation invalide : rien n\'est soumis', $r('1*2*15112026*dupont*zoe*moussavou*7')['submission'] === null && $r('1*2*15112026*dupont*zoe*moussavou*7')['end']);
check('aucune soumission avant la confirmation', $r('1*2*15112026*dupont*zoe*moussavou')['submission'] === null);
check('suivi : demande du numéro', $r('2')['message'] === 'Numero de dossier ?');
check('suivi : numéro transmis', $r('2*d-arr1-2026-000001')['track'] === 'D-ARR1-2026-000001');
check('suivi : numéro invalide', $r('2*;DROP')['end'] && $r('2*;DROP')['track'] === null);
check('aucune commune disponible : service indisponible', $r('1', [])['end']);
$many = array_map(fn ($i) => ['id' => "e$i", 'name' => "Commune numero $i"], range(1, 12));
check('liste limitée à 8 communes', substr_count($r('1', $many)['message'], "\n") === 8 && $r('1*9', $many)['end']);
// Longueur des écrans : jamais plus de 182 caractères, même avec des saisies maximales
$long = str_repeat('A', 49);
$maxName = [['id' => 'e1', 'name' => str_repeat('N', 80)]];
$screens = [$r(''), $r('1', $maxName), $r('1*1', $maxName), $r('1*1*15112026', $maxName), $r("1*1*15112026*$long", $maxName), $r("1*1*15112026*$long*$long", $maxName),
    $r("1*1*15112026*$long*$long*$long", $maxName), $r("1*1*15112026*$long*$long*$long*1", $maxName), $r('3'), $r('2'), $r('9')];
check('tous les écrans ≤ 182 caractères', array_reduce($screens, fn ($ok, $x) => $ok && strlen($x['message']) <= U::MAX_SCREEN, true));
check('écrans en ASCII (GSM-7 sûr)', array_reduce($screens, fn ($ok, $x) => $ok && mb_check_encoding($x['message'], 'ASCII'), true));
check('format de réponse CON/END', U::wire($r('')) === 'CON '.$r('')['message'] && str_starts_with(U::wire($r('9')), 'END '));
check('injection de séparateur : aucune soumission', $r('1*1*15112026*A*B*C*1*1')['submission'] === null);

// Téléphones
check('numéro local avec 0 : indicatif ajouté', Phone::normalize('06 12 34 56 7') === '+24161234567');
check('indicatif 00', Phone::normalize('00241 612345678') === '+241612345678');
check('format international', Phone::normalize('+241 61 23 45 67') === '+24161234567');
check('lettres refusées', Phone::normalize('abc') === null);
check('trop court refusé', Phone::normalize('1234') === null);
check('vide refusé', Phone::normalize('') === null);
$k = random_bytes(32);
check('empreinte du numéro : 32 octets, stable', strlen(Phone::hash('+241612345678', $k)) === 32 && Phone::hash('+241612345678', $k) === Phone::hash('+241612345678', $k));
check('empreinte : numéros et secrets distincts', Phone::hash('+241612345678', $k) !== Phone::hash('+241612345679', $k) && Phone::hash('+241612345678', $k) !== Phone::hash('+241612345678', random_bytes(32)));
echo "\nRésultat : $ok réussis, $ko échoués\n";
exit($ko ? 1 : 0);
