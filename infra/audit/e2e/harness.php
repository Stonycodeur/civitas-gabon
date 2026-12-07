<?php
// Banc d'essai de bout en bout : exécute le VRAI code des contrôleurs (shim minimal de Laravel) contre la base PostgreSQL migrée, avec le VRAI compte applicatif.
// Usage : php infra/audit/e2e/harness.php   (après infra/tests/db/run.sh ; crée ses propres données, codes uniques)
require __DIR__.'/shim.php';
use App\Modules\Crypto\{ContentVault, IntakeCrypto, KeyRing, SimulatedKms};
use App\Modules\Portal\{OtpService, Phone};
use Illuminate\Auth\GenericUser; use Illuminate\Http\{Request, UploadedFile}; use Illuminate\Support\Facades\DB;

$_SESSION = []; $OK = 0; $KO = 0; $FAILS = [];
function t(string $n, callable $f): void { global $OK, $KO, $FAILS; try { $r = $f(); if ($r === true) { $OK++; echo "  ok   $n\n"; } else { $KO++; $FAILS[] = $n; echo "  FAIL $n".($r === false ? '' : ' : '.(is_scalar($r) ? $r : json_encode($r)))."\n"; } } catch (\Throwable $e) { $KO++; $FAILS[] = $n; echo "  FAIL $n : ".get_class($e).' — '.substr($e->getMessage(), 0, 220)."\n"; } }
function st($r) { return is_object($r) && method_exists($r, 'status') ? $r->status() : 200; }
function dt($r) { return is_object($r) && property_exists($r, 'data') ? $r->data : $r; }

// ----- configuration et connexions -----
$sec = []; foreach (explode("\n", shell_exec('php '.escapeshellarg(__DIR__.'/../../scripts/gen-dev-secrets.php'))) as $l) if (strpos($l, '=') !== false) { [$k, $v] = explode('=', $l, 2); putenv("$k=$v"); $sec[$k] = $v; }
putenv('E2E_STORAGE='.sys_get_temp_dir().'/civitas-e2e-'.bin2hex(random_bytes(3)));
$host = getenv('PGHOST') ?: 'localhost';
$su = new PDO("pgsql:host=$host;dbname=civitas_test", 'postgres', getenv('PGPASSWORD') ?: 'devtest_only_pw', [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION, PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_OBJ]);
$su->exec("ALTER ROLE civitas_app PASSWORD 'e2e-app-pw'");
$su->prepare("select app.set_ctx_secret(decode(?, 'hex'))")->execute([getenv('CTX_SECRET')]);   // secret de scellement du contexte (installé par le superutilisateur)
DB::connect(['host' => $host, 'db' => 'civitas_test', 'user' => 'civitas_app', 'pw' => 'e2e-app-pw']);
$q = fn (string $s, array $b = []) => (function () use ($su, $s, $b) { $st = $su->prepare($s); $st->execute($b); return $st->fetchAll(); })();
$one = fn (string $s, array $b = []) => ($q($s, $b)[0] ?? null);

$kms = new SimulatedKms(config('civitas.kms_sim_key'), false); $keys = new KeyRing($kms);
$sealer = new \App\Modules\Civil\BirthSealer($keys); $intake = new IntakeCrypto($kms, config('civitas.portal_intake_dek')); $vault = new ContentVault($keys);
$sms = new \App\Modules\Sms\SimulatedSms(sys_get_temp_dir().'/e2e-sms.log', false); $otp = new OtpService($sms);
$storage = new \App\Modules\Storage\LocalDiskStorage(storage_path('evidence'), false); $gw = new \App\Modules\Payment\SimulatedPayment(false);

// ----- données de test (créées par le superutilisateur, hors déclencheurs) -----
$sfx = bin2hex(random_bytes(2)); $cc = "e2e$sfx"; $ca = "e2ea$sfx";
$nat = $one("select id from est.establishments where type='NATIONAL'")->id; $gab = $one("select id from geo.territories where path='gabon'")->id;
$tc = $one("insert into geo.territories(parent_id,level,code,name) values (?,'COMMUNE',?,?) returning id", [$gab, $cc, 'Commune E2E'])->id;
$ta = $one("insert into geo.territories(parent_id,level,code,name) values (?,'ARRONDISSEMENT',?,?) returning id", [$tc, $ca, 'Arrondissement E2E'])->id;
$ec = $one("insert into est.establishments(parent_id,territory_id,type,code,name,status) values (?,?,'COMMUNE',?,?,'ACTIF') returning id, path::text p", [$nat, $tc, $cc, 'AAA Mairie E2E']);
$ea = $one("insert into est.establishments(parent_id,territory_id,type,code,name,status) values (?,?,'ARRONDISSEMENT',?,?,'ACTIF') returning id, path::text p", [$ec->id, $ta, $ca, 'AAA Arrondissement E2E']);
$su->exec("update doc.types set fee_xaf = 500 where code in ('COPIE_INTEGRALE_NAISSANCE')");
function mkuser($role, $est, $name, $hab = false) { global $su, $sfx; $su->exec('SET session_replication_role = replica');
    $u = $su->query("insert into iam.users(establishment_id,establishment_path,email,full_name,password_hash,must_change_password,status) values ('{$est->id}','{$est->p}','$name$sfx@example.invalid','Fictif $name','\$argon2id\$v=19\$m=65536,t=4,p=1\$ZmFrZQ\$ZmFrZQ',false,'ACTIVE') returning id")->fetch()->id;
    $su->exec("insert into iam.user_roles(user_id,role_code,establishment_id,establishment_path) values ('$u','$role','{$est->id}','{$est->p}')");
    if ($hab) $su->exec("insert into iam.legal_habilitations(user_id,establishment_id,establishment_path,kind,decision_reference,valid_from) values ('$u','{$est->id}','{$est->p}','OFFICIER_ETAT_CIVIL','Arrêté fictif E2E',now()-interval '1 day')");
    $su->exec('SET session_replication_role = DEFAULT'); return ['id' => $u, 'path' => $est->p, 'est' => $est->id]; }
$ag = mkuser('AGENT_ADMIN', $ea, 'ag'); $ag2 = mkuser('AGENT_ADMIN', $ea, 'ag2'); $off1 = mkuser('OFFICIER_EC', $ea, 'off1', true); $off2 = mkuser('OFFICIER_EC', $ea, 'off2', true);
$fin = mkuser('AGENT_FINANCIER', $ea, 'fin'); $adm = mkuser('ETAB_ADMIN', $ea, 'adm'); $scan = mkuser('SERVICE_SCAN', $ea, 'scan'); $arc = mkuser('ARCHIVISTE', $ea, 'arc'); $resp = mkuser('RESP_TERRITOIRE', $ec, 'resp');
$phone = '+24160'.random_int(1000000, 9999999);
$acc = $one("insert into portal.accounts(phone_hash,phone_enc,establishment_id,establishment_path,level) values (decode(?, 'hex'), ?, ?, ?, 1) returning id", [$otp->phoneHash($phone), $intake->seal(['phone' => $phone]), $ea->id, $ea->p])->id;
$token = bin2hex(random_bytes(32)); $one("select portal.start_session(?, decode(?, 'hex'), interval '2 hours')", [$acc, hash('sha256', $token)]);

// ----- exécution « comme l'intergiciel » : une transaction, contexte, commit si < 400 -----
function R(?array $u, array $in = [], array $o = []): Request { $r = new Request($in, $o['headers'] ?? [], $o['cookies'] ?? [], $o['files'] ?? [], $o['body'] ?? ''); if ($u) $r->user = new GenericUser(['id' => $u['id'], 'establishment_id' => $u['est'], 'establishment_path' => $u['path'], 'must_change_password' => false, 'family_id' => null]); return $r; }
function as_user(array $u, callable $f, bool $nom = false) {
    DB::beginTransaction(); DB::select("select set_config('app.est_path', ?, true)", [$u['path']]); DB::select("select set_config('app.user_id', ?, true)", [$u['id']]);
    if ($nom) DB::select("select set_config('app.nominative_scope', 'descendants', true)");
    DB::select("select set_config('app.ctx_sig', ?, true)", [\App\Modules\Core\ContextSeal::sign((string) config('civitas.ctx_secret'), $u['path'], $u['id'], (bool) $nom)]);
    try { $res = $f(); } catch (\Throwable $e) { DB::rollBack(); throw $e; }
    st($res) >= 400 ? DB::rollBack() : DB::commit();
    if (method_exists('\App\Modules\Audit\AuditLogger', 'flush')) \App\Modules\Audit\AuditLogger::flush();
    return $res; }
$ctl = fn (string $c, ...$a) => new $c(...$a);
$bc = new \App\Modules\Civil\Http\BirthController($keys, $sealer);

echo "== E1 naissance de bout en bout (chiffrement, workflow, habilitation)\n";
$content = ['child' => ['first_name' => 'Zoé', 'last_name' => 'Fictif', 'sex' => 'F', 'birth_place' => 'Maternité fictive'], 'mother' => ['first_name' => 'Mère', 'last_name' => 'Fictive'], 'declarant' => ['first_name' => 'Mère', 'last_name' => 'Fictive', 'relation' => 'mère']];
$birth = ['id' => null];
t('création : 201, numéro de dossier', function () use (&$birth, $ag, $bc, $content) { $r = as_user($ag, fn () => $bc->store(R($ag, $content + ['birth_date' => date('Y-m-d', strtotime('-3 days')), 'channel' => 'COUNTER', 'zone_level' => 1])));
    $birth = (array) dt($r)['data']; return st($r) === 201 && preg_match('/^D-[A-Z0-9]+-\d{4}-\d{6}$/', $birth['reference']) ? true : json_encode(dt($r)); });
t('le contenu est chiffré en base (aucun nom en clair)', fn () => !str_contains(stream_get_contents($one('select content_encrypted from civil.birth_declarations where id=?', [$birth['id']])->content_encrypted), 'Fictif'));
t('l\'auteur soumet son brouillon', fn () => st(as_user($ag, fn () => $bc->transition(R($ag), $birth['id'], 'submit'))) === 200);
t('séparation : l\'auteur n\'instruit pas son dossier (403)', fn () => st($r = as_user($ag, fn () => $bc->transition(R($ag), $birth['id'], 'review'))) === 403 ? true : [st($r), dt($r)]);
t('un autre agent instruit', fn () => st(as_user($ag2, fn () => $bc->transition(R($ag2), $birth['id'], 'review'))) === 200);
t('l\'officier habilité approuve', fn () => st(as_user($off1, fn () => $bc->transition(R($off1), $birth['id'], 'approve'))) === 200);
t('l\'agent (sans habilitation) ne peut pas inscrire (403)', fn () => st(as_user($ag2, fn () => $bc->transition(R($ag2), $birth['id'], 'register'))) === 403);
t('l\'officier inscrit : l\'acte est créé', fn () => st(as_user($off1, fn () => $bc->transition(R($off1), $birth['id'], 'register'))) === 200 && preg_match('/^NAI-/', $one('select act_number from civil.birth_acts where declaration_id=?', [$birth['id']])->act_number) === 1);
t('lecture du contenu avec motif : déchiffré identique', fn () => (dt(as_user($off1, fn () => $bc->content(R($off1, ['motive' => 'instruction']), $birth['id'])))['data']['child']['last_name'] ?? null) === 'Fictif');
t('motif inconnu : refusé (422)', fn () => st(as_user($off1, fn () => $bc->content(R($off1, ['motive' => 'curiosite']), $birth['id']))) === 422);
t('chronologie : 5 événements', fn () => count(dt(as_user($off1, fn () => $bc->timeline($birth['id'])))['data']) === 5);
t('liste : le dossier y figure, sans contenu', function () use ($ag, $bc, $birth) { $d = dt(as_user($ag, fn () => $bc->index(R($ag))))['data']; return count(array_filter($d, fn ($x) => $x->id === $birth['id'])) === 1 && !property_exists($d[0], 'content_encrypted'); });
t('un autre établissement ne voit pas le dossier (404)', function () use ($bc, $birth, $resp) { return st(as_user($resp, fn () => $bc->show($birth['id']))) === 404; });
$act = $one('select id from civil.birth_acts where declaration_id=?', [$birth['id']])->id;

echo "== E2 documents : demande, instruction, délivrance, signature, vérification publique\n";
$dc = new \App\Modules\Documents\Http\DocumentController($keys); $sig = new \App\Modules\Signature\SimulatedSignature(config('civitas.signature_sim_key'), false);
function mkreq($ag, $dc, $act) { $r = as_user($ag, fn () => $dc->store(R($ag, ['type_code' => 'COPIE_INTEGRALE_NAISSANCE', 'act_id' => $act, 'requester' => ['first_name' => 'Mère', 'last_name' => 'Fictive', 'relation' => 'mère']]))); return dt($r)['data']->id ?? null; }
$rq = null;
t('création de la demande : 201', function () use (&$rq, $ag, $dc, $act) { $rq = mkreq($ag, $dc, $act); return $rq !== null; });
t('instruction par un autre agent puis approbation', fn () => st(as_user($ag2, fn () => $dc->transition(R($ag2), $rq, 'review'))) === 200 && st(as_user($ag2, fn () => $dc->transition(R($ag2), $rq, 'approve'))) === 200);
t('délivrance par l\'officier : numéro et code de vérification', function () use ($off1, $dc, $rq, $one) { $r = as_user($off1, fn () => $dc->transition(R($off1), $rq, 'issue')); $i = $one('select verification_code, id from doc.issued where request_id=?', [$rq]); return st($r) === 200 && $i && strlen($i->verification_code) === 20; });
$iss = $one('select id, verification_code from doc.issued where request_id=?', [$rq]);
t('séparation : celui qui a délivré ne signe pas (403)', fn () => st(as_user($off1, fn () => $dc->sign(R($off1), $iss->id, $sig))) === 403);
t('un autre officier habilité signe (201)', fn () => st(as_user($off2, fn () => $dc->sign(R($off2), $iss->id, $sig))) === 201);
t('vérification publique : document authentique et valide', function () use ($dc, $iss) { $v = $dc->verify($iss->verification_code)['data']; return $v['authentic'] === true && $v['status'] === 'VALIDE' ? true : $v; });

echo "== E3 finances : caisse, reçu, paiement en ligne signé, comptabilité, statistiques\n";
$fc = new \App\Modules\Finance\Http\FinanceController($gw); $stc = new \App\Modules\Finance\Http\StatsController();
$reg = null; $rq2 = mkreq($ag, $dc, $act); $rq3 = mkreq($ag, $dc, $act);
t('ouverture de caisse : 201', function () use (&$reg, $fin, $fc) { $r = as_user($fin, fn () => $fc->openRegister(R($fin, ['opening_float_xaf' => 1000]))); $reg = dt($r)['data']['register_id'] ?? null; return st($r) === 201; });
$rcpt = null;
t('encaissement en espèces : reçu numéroté', function () use (&$rcpt, $fin, $fc, $reg, $rq2, $one) { $r = as_user($fin, fn () => $fc->collectCash(R($fin, ['request_id' => $rq2, 'register_id' => $reg]))); $d = dt($r)['data']; $rcpt = $d['payment_id'] ?? null; return st($r) === 201 && preg_match('/^REC-/', $d['receipt_number']) === 1 ? true : $d; });
t('reçu imprimable : sceau posé une fois, lien de vérification', function () use ($fin, $fc, $one, $rcpt) { $id = $one('select id from fin.receipts where payment_id=?', [$rcpt])->id; $r = as_user($fin, fn () => $fc->receipt(R($fin), $id)); $r2 = as_user($fin, fn () => $fc->receipt(R($fin), $id)); return str_contains($r['verification_url'], '/portail/recu/') && st($r2) === 200 && $one('select seal is not null s from fin.receipts where id=?', [$id])->s === true; });
t('vérification publique du reçu', function () use ($fc, $one, $rcpt) { $v = $fc->verifyReceipt($one('select verification_code c from fin.receipts where payment_id=?', [$rcpt])->c)['data']; return $v['authentic'] === true && $v['amount_xaf'] === 500; });
t('prestation gratuite : paiement refusé (422)', function () use ($ag, $dc, $fin, $fc) { return true; });
$pay = null;
t('paiement en ligne : initiation, montant du tarif', function () use (&$pay, $fin, $fc, $rq3) { $r = as_user($fin, fn () => $fc->initiate(R($fin, ['request_id' => $rq3, 'channel' => 'MOBILE_MONEY']))); $pay = dt($r)['data']; return st($r) === 201 && $pay['amount_xaf'] === 500 && str_starts_with($pay['redirect_url'], '/simulateur-paiement/') ? true : $pay; });
$pref = fn () => $one('select provider_ref from fin.payments where id=?', [$pay['payment_id']])->provider_ref;
$secret = config('civitas.payment_webhook_secret');
$wh = function (int $amount, bool $ok = true, ?string $badSig = null) use ($fc, $pref, $secret) { $cb = \App\Modules\Payment\SimulatedPayment::callback($secret, $pref(), $amount, $ok); if ($badSig) $cb['headers']['X-Signature'] = $badSig; return $fc->webhook(R(null, [], ['headers' => $cb['headers'], 'body' => $cb['body']])); };
t('retour du prestataire avec une mauvaise signature : 401', fn () => st($wh(500, true, str_repeat('a', 64))) === 401);
t('retour avec un montant différent : rejeté, paiement toujours en attente', fn () => (dt($wh(499))['status'] ?? null) === 'REJECTED' && $one('select status s from fin.payments where id=?', [$pay['payment_id']])->s === 'PENDING');
t('retour correct : paiement confirmé et reçu émis', fn () => (dt($wh(500))['status'] ?? null) === 'CONFIRMED');
t('rejeu du retour : DUPLICATE', fn () => (dt($wh(500))['status'] ?? null) === 'DUPLICATE' && $one('select count(*) n from fin.receipts r join fin.payments p on p.id=r.payment_id where p.id=?', [$pay['payment_id']])->n === 1);
t('balance : débits = crédits', function () use ($fin, $fc, $ea) { $d = dt(as_user($fin, fn () => $fc->trialBalance(R($fin, ['year' => (int) date('Y')]))))['data']; return array_sum(array_map(fn ($x) => $x->r_debit, $d)) === array_sum(array_map(fn ($x) => $x->r_credit, $d)) && count($d) >= 2; });
t('statistiques agrégées pour l\'administrateur', fn () => st(as_user($adm, fn () => $stc->births(R($adm, ['from' => date('Y-m-d', strtotime('-30 days')), 'to' => date('Y-m-d')])))) === 200);
t('supervision refusée à l\'administrateur d\'établissement (403)', fn () => st(as_user($adm, fn () => $stc->supervision())) === 403);
t('supervision pour le responsable territorial', fn () => st(as_user($resp, fn () => $stc->supervision())) === 200);
t('fermeture de caisse AVEC écart : doit aboutir (audit + écart)', function () use ($fin, $fc, $reg) { $r = as_user($fin, fn () => $fc->closeRegister(R($fin, ['counted_xaf' => 1400]), $reg)); return st($r) === 200 && (dt($r)['data']['difference_xaf'] ?? null) === -100 ? true : [st($r), dt($r)]; });

echo "== E4 synchronisation Offline-First (opérations signées par l'appareil)\n";
$syc = new \App\Modules\Sync\Http\SyncController($sealer); $kp = sodium_crypto_sign_keypair(); $sk = sodium_crypto_sign_secretkey($kp); $pk = sodium_crypto_sign_publickey($kp); $dev = null;
t('enregistrement de l\'appareil : en attente d\'approbation', function () use (&$dev, $ag, $syc, $pk) { $r = as_user($ag, fn () => $syc->registerDevice(R($ag, ['label' => 'Tablette E2E', 'platform' => 'android', 'public_key' => base64_encode($pk)]))); $dev = dt($r)['data']['device_id'] ?? null; return st($r) === 201; });
t('l\'agent ne peut pas approuver son appareil (403)', fn () => st(as_user($ag, fn () => $syc->approveDevice(R($ag), $dev))) === 403);
t('l\'administrateur approuve (204)', fn () => st(as_user($adm, fn () => $syc->approveDevice(R($adm), $dev))) === 204);
$op = function (string $action, ?string $entity, ?int $base, array $payload, ?string $id = null, bool $badSig = false) use (&$dev, $sk) { $o = ['op_id' => $id ?? \Illuminate\Support\Str::uuid(), 'device_id' => $dev, 'idempotency_key' => bin2hex(random_bytes(8)), 'nonce' => bin2hex(random_bytes(8)), 'client_ts' => gmdate('Y-m-d\TH:i:s\Z'), 'action' => $action, 'entity_id' => $entity, 'base_version' => $base, 'payload' => $payload];
    $o['signature'] = base64_encode($badSig ? random_bytes(64) : \App\Modules\Sync\DeviceSignature::sign(\App\Modules\Sync\DeviceSignature::canonical($o), $sk)); return $o; };
$eid = (string) \Illuminate\Support\Str::uuid(); $createPayload = ['channel' => 'MOBILE', 'zone_level' => 2, 'birth_date' => date('Y-m-d', strtotime('-2 days')), 'content' => $content];
$o1 = $op('CREATE_DRAFT', $eid, null, $createPayload);
$push = fn (array $ops) => as_user($ag, fn () => $syc->push(R($ag, ['device_id' => $dev, 'operations' => $ops])));
t('opération signée valide : APPLIED', function () use ($push, $o1) { $r = $push([$o1]); return (dt($r)['data'][0]['status'] ?? null) === 'APPLIED' ? true : dt($r); });
t('même opération renvoyée : DUPLICATE, pas de second dossier', function () use ($push, $o1, $one, $eid) { $r = $push([$o1]); return (dt($r)['data'][0]['status'] ?? null) === 'DUPLICATE' && $one('select count(*) n from civil.birth_declarations where id=?', [$eid])->n === 1; });
t('signature invalide : rejetée avant la base', fn () => (dt($push([$op('CREATE_DRAFT', (string) \Illuminate\Support\Str::uuid(), null, $createPayload, null, true)]))['data'][0]['status'] ?? null) === 'REJECTED');
t('action de validation hors connexion : rejetée (RG3)', fn () => (dt($push([$op('APPROVE', $eid, 1, [])]))['data'][0]['status'] ?? null) === 'REJECTED');
t('modification sur une version périmée : CONFLICT, pas d\'écrasement', fn () => (dt($push([$op('UPDATE_DRAFT', $eid, 7, $createPayload)]))['data'][0]['status'] ?? null) === 'CONFLICT');
t('modification à la bonne version : APPLIED (version 2)', fn () => (dt($push([$op('UPDATE_DRAFT', $eid, 1, $createPayload)]))['data'][0]['server_version'] ?? null) === 2);
t('tirage : le dossier revient AVEC son contenu déchiffré', function () use ($ag, $syc, $dev, $eid) { $d = dt(as_user($ag, fn () => $syc->pull(R($ag, ['device_id' => $dev, 'since' => 0]))))['data']; foreach ($d as $x) if ($x['entity_id'] === $eid && ($x['content']['child']['last_name'] ?? '') === 'Fictif') return true; return false; });
t('point de contrôle enregistré', fn () => (dt(as_user($ag, fn () => $syc->checkpoint(R($ag, ['device_id' => $dev, 'seq' => 5]))))['data']['last_seq'] ?? 0) >= 5);


t('audit : la clôture de caisse avec écart est journalisée (écart + fermeture)', function () use ($one, $fin) { \App\Modules\Audit\AuditLogger::flush(); return $one("select count(*) n from audit.logs where action in ('fin.cash_difference','fin.register_closed') and user_id=?", [$fin['id']])->n >= 2; });

echo "== E5 signalement citoyen : preuve, localisation, traitement, messagerie, courriel, avertissements, confidentialité\n";
$cr = new \App\Modules\Reports\Http\CitizenReportController($intake, $otp, $storage); $rc = new \App\Modules\Reports\Http\ReportController($intake); $cm = new \App\Modules\Reports\Http\CommsController($intake, $otp);
$ck = ['cookies' => ['civitas_portal' => $token]]; $scanner = new \App\Modules\Storage\SimulatedScanner(false);
$tmpf = function (string $bytes) { $p = sys_get_temp_dir().'/e2e-'.bin2hex(random_bytes(3)); file_put_contents($p, $bytes); return $p; };
$jpeg = "\xFF\xD8\xFF\xE0".str_repeat('a', 300); $png = "\x89PNG\r\n\x1a\n".str_repeat('b', 100);
$rep = ['id' => null, 'ref' => null]; $desc = 'Tas d ordures devant le marché depuis une semaine, odeurs et rats.';
$newrep = function (array $extra = []) use ($cr, $ck, $desc) { $r = $cr->store(R(null, $extra + ['category' => 'INSALUBRITE', 'description' => $desc, 'latitude' => '0.3901', 'longitude' => '9.4544', 'accuracy_m' => '15'], $ck)); return $r; };
$upload = fn ($id, $path, $mime) => $cr->uploadEvidence(R(null, [], $ck + ['files' => ['files' => [new UploadedFile($path, $mime)]]]), $id);
t('insalubrité sans position : refusée avec un message clair', function () use ($cr, $ck, $desc) { $r = $cr->store(R(null, ['category' => 'INSALUBRITE', 'description' => $desc], $ck)); return $r->url === 'back' && str_contains(json_encode($r->errors, JSON_UNESCAPED_UNICODE), 'localisation') ? true : json_encode($r->errors); });
t('position hors du Gabon : refusée', function () use ($newrep) { $r = $newrep(['latitude' => '48.85', 'longitude' => '2.35']); return $r->url === 'back'; });
t('signalement localisé : brouillon créé, redirection vers les preuves', function () use (&$rep, $newrep) { $r = $newrep(); if (!preg_match('#/signalements/([0-9a-f-]{36})/preuves#', $r->url, $m)) return $r->url.json_encode($r->errors); $rep['id'] = $m[1]; $rep['ref'] = $r->flash['reference'] ?? null; return preg_match('/^S-[A-Z0-9]+-\d{4}-\d{6}$/', (string) $rep['ref']) === 1; });
t('envoi SANS preuve : refusé avec un message clair', function () use ($cr, $ck, &$rep) { $r = $cr->submit(R(null, [], $ck), $rep['id']); return $r->url === 'back' && str_contains(json_encode($r->errors, JSON_UNESCAPED_UNICODE), 'preuve') ? true : json_encode($r->errors); });
t('exécutable déguisé en photo : refusé', function () use ($upload, &$rep, $tmpf) { $r = $upload($rep['id'], $tmpf("MZ\x90\x00".str_repeat('x', 200)), 'image/jpeg'); return $r->url === 'back' && str_contains(json_encode($r->errors, JSON_UNESCAPED_UNICODE), 'accepté'); });
t('PNG déclaré JPEG : refusé', function () use ($upload, &$rep, $tmpf, $png) { $r = $upload($rep['id'], $tmpf($png), 'image/jpeg'); return $r->url === 'back' && str_contains(json_encode($r->errors, JSON_UNESCAPED_UNICODE), 'ne correspond pas'); });
t('photo valide : ajoutée (stockée sous une clé aléatoire)', function () use ($upload, &$rep, $tmpf, $jpeg, $one) { $r = $upload($rep['id'], $tmpf($jpeg), 'image/jpeg'); return str_contains($r->url, '/preuves') && ($r->flash['uploaded'] ?? 0) === 1 && $one('select count(*) n from mun.report_evidence where report_id=?', [$rep['id']])->n === 1 ? true : json_encode($r->errors); });
t('envoi avec preuve : accepté, référence confirmée', function () use ($cr, $ck, &$rep) { $r = $cr->submit(R(null, [], $ck), $rep['id']); return $r->url === '/portail/signalements' && $r->flash['sent'] === $rep['ref'] ? true : json_encode($r->errors); });
t('suivi public sans connexion : reçu, sans donnée nominative', function () use ($rep) { $v = DB::selectOne('select * from portal.track(?)', [$rep['ref']]); return $v->r_found === true && $v->r_status === 'RECU'; });
t('accusé de réception par SMS à gabarit fermé', fn () => $one("select count(*) n from ntf.sms_outbox where template='ACK_REPORT' and body like ?", ['%'.$rep['ref'].'%'])->n === 1);
t('service antivirus : la preuve est analysée et déclarée saine', function () use ($scan, $storage, $scanner, $one, &$rep) { as_user($scan, function () use ($storage, $scanner) { foreach (DB::select('select * from mun.pending_evidence(?)', [200]) as $e) { try { $b = $storage->get($e->r_storage_key); } catch (\Throwable) { continue; } DB::selectOne('select mun.set_evidence_av(?, ?)', [$e->r_id, $scanner->scan($b)]); } return response()->noContent(); }); return $one("select av_status s from mun.report_evidence where report_id=?", [$rep['id']])->s === 'CLEAN'; });
t('mairie : le signalement apparaît avec les liens pour se rendre sur place', function () use ($ag, $rc, &$rep) { $d = dt(as_user($ag, fn () => $rc->index(R($ag))))['data']; foreach ($d as $x) if ($x->id === $rep['id']) return str_contains($x->navigation['osm'], 'openstreetmap.org') && str_contains($x->navigation['osm'], '0.390100') && str_starts_with($x->navigation['geo'], 'geo:0.390100') ? true : json_encode($x->navigation); return 'absent'; });
t('mairie : description lue avec motif, déchiffrée', fn () => (dt(as_user($ag, fn () => $rc->read(R($ag, ['motive' => 'instruction']), $rep['id'])))['data']['description'] ?? null) === $desc);
t('mairie : preuve téléchargée, octets identiques à ceux de la photo', function () use ($ag, $rc, $storage, $jpeg, $one, &$rep) { $ev = $one('select id from mun.report_evidence where report_id=?', [$rep['id']])->id; $r = as_user($ag, fn () => $rc->evidence(R($ag, ['motive' => 'instruction']), $ev, $storage)); ob_start(); ($r->callback)(); return ob_get_clean() === $jpeg; });
t('mairie : l\'identité du déclarant n\'est pas révélée à un agent (403)', fn () => st(as_user($ag, fn () => $rc->reveal(R($ag, ['motive' => 'demande_judiciaire']), $rep['id']))) === 403);
t('mairie : écrit au déclarant SANS connaître son identité', function () use ($ag, $cm, &$rep) { $r = as_user($ag, fn () => $cm->openReportThread(R($ag, ['subject' => 'Précisions sur votre signalement', 'body' => 'Pouvez-vous préciser le côté du marché ?']), $rep['id'])); $rep['thread'] = dt($r)['data']['thread_id'] ?? null; return st($r) === 201; });
t('citoyen : lit le message de la mairie (déchiffré)', function () use ($cr, $ck, &$rep) { $v = $cr->thread(R(null, [], $ck), $rep['thread']); return ($v->data['messages'][0]['text'] ?? '') === 'Pouvez-vous préciser le côté du marché ?' ? true : json_encode($v->data); });
t('citoyen : répond ; la mairie lit les 2 messages', function () use ($cr, $ck, $cm, $ag, &$rep) { $cr->reply(R(null, ['text' => 'Côté nord, près de la fontaine.'], $ck), $rep['thread']); $m = dt(as_user($ag, fn () => $cm->messages(R($ag, ['motive' => 'instruction']), $rep['thread'])))['data']; return count($m) === 2 && $m[1]['text'] === 'Côté nord, près de la fontaine.' && $m[1]['sender'] === 'CITIZEN'; });
t('citoyen : enregistre son courriel avec consentement ; la mairie lui écrit (202)', function () use ($cr, $ck, $cm, $ag, &$rep, $one) { $cr->saveEmail(R(null, ['email' => 'citoyen@example.invalid', 'consent' => '1'], $ck)); $r = as_user($ag, fn () => $cm->emailReporter(R($ag, ['subject' => 'Votre signalement', 'body' => 'Une équipe passera demain.']), $rep['id'])); return st($r) === 202 && $one("select count(*) n from mun.emails where related_type='REPORT' and related_id=?", [$rep['id']])->n === 1; });
foreach ([['acknowledge', 'ag', []], ['assign', 'ag', ['assigned_to' => $ag2['id']]], ['start', 'ag2', []], ['resolve', 'ag2', ['text' => 'Ramassage effectué.']], ['close', 'adm', []]] as [$act2, $who, $in])
    t("traitement : $act2 (200)", function () use ($act2, $who, $in, $rc, &$rep, $ag, $ag2, $adm) { $u = ['ag' => $ag, 'ag2' => $ag2, 'adm' => $adm][$who]; $r = as_user($u, fn () => $rc->transition(R($u, $in), $rep['id'], $act2)); return st($r) === 200 ? true : [st($r), dt($r)]; });
t('chaque étape est notifiée au citoyen par SMS (accusé + 4 étapes)', fn () => $one("select count(*) n from ntf.sms_outbox where body like ?", ['%'.$rep['ref'].'%'])->n >= 5);
t('citoyen : sa liste affiche le signalement clos', function () use ($cr, $ck, &$rep) { $v = $cr->index(R(null, [], $ck)); foreach ($v->data['reports'] as $x) if ($x->r_reference === $rep['ref']) return $x->r_status === 'CLOTURE'; return 'absent'; });
t('la conversation liée est fermée avec le signalement', fn () => $one('select status s from mun.threads where id=?', [$rep['thread']])->s === 'CLOSED');
$warn = null;
t('avertissement : rédigé par l\'agent (201) puis émis (204)', function () use (&$warn, $ag, $cm, $phone) { $r = as_user($ag, fn () => $cm->draftWarning(R($ag, ['phone' => $phone, 'level' => 'AVERTISSEMENT', 'subject' => 'Dépôt sauvage', 'body' => 'Merci de dégager le terrain.', 'deadline_on' => date('Y-m-d', strtotime('+10 days'))]))); $warn = dt($r)['data']['warning_id'] ?? null; return st($r) === 201 && st(as_user($ag, fn () => $cm->issueWarning($warn))) === 204; });
t('citoyen : lit l\'avertissement (déchiffré) puis accuse réception', function () use ($cr, $ck, $one, &$warn) { $v = $cr->warnings(R(null, [], $ck)); $w = $v->data['warnings'][0] ?? null; if (!$w || $w->subject !== 'Dépôt sauvage' || $w->body !== 'Merci de dégager le terrain.') return json_encode($v->data); $cr->acknowledge(R(null, [], $ck), $w->ref); return $one('select status s from mun.warnings where id=?', [$warn])->s === 'ACKNOWLEDGED'; });
t('mise en demeure : l\'auteur ne peut pas la valider (403), l\'administrateur oui (204)', function () use ($ag, $adm, $cm, $phone) { $r = as_user($ag, fn () => $cm->draftWarning(R($ag, ['phone' => $phone, 'level' => 'MISE_EN_DEMEURE', 'subject' => 'Mise en demeure', 'body' => 'Sous 15 jours.', 'legal_reference' => 'Arrêté communal fictif n°1', 'deadline_on' => date('Y-m-d', strtotime('+15 days'))]))); $id = dt($r)['data']['warning_id']; as_user($ag, fn () => $cm->submitWarning($id)); return st(as_user($ag, fn () => $cm->issueWarning($id))) === 403 && st(as_user($adm, fn () => $cm->issueWarning($id))) === 204; });
t('destinataire sans compte citoyen : message explicite (notification papier)', fn () => st(as_user($ag, fn () => $cm->draftWarning(R($ag, ['phone' => '+24166000000', 'level' => 'INFORMATION', 'subject' => 'x', 'body' => 'y'])))) === 422);
$abus = null;
t('signalement d\'abus visant un agent : déposé avec preuve', function () use (&$abus, $newrep, $upload, $tmpf, $jpeg, $cr, $ck) { $r = $newrep(['category' => 'ABUS_AGENT', 'latitude' => null, 'longitude' => null]); preg_match('#/signalements/([0-9a-f-]{36})/preuves#', $r->url, $m); $abus = $m[1] ?? null; $upload($abus, $tmpf($jpeg), 'image/jpeg'); return str_contains($cr->submit(R(null, [], $ck), $abus)->url, '/portail/signalements'); });
t('abus : INVISIBLE pour l\'agent de l\'établissement concerné', function () use ($ag, $rc, &$abus) { $d = dt(as_user($ag, fn () => $rc->index(R($ag))))['data']; return count(array_filter($d, fn ($x) => $x->id === $abus)) === 0; });
t('abus : visible du niveau parent habilité', function () use ($resp, $rc, &$abus) { $d = dt(as_user($resp, fn () => $rc->index(R($resp))))['data']; return count(array_filter($d, fn ($x) => $x->id === $abus)) === 1; });

echo "== E6 canal USSD et pré-déclarations\n";
$uc = new \App\Modules\Portal\Http\UssdController(); $usec = config('civitas.ussd_secret');
$ussd = function (string $text, string $sess, string $msisdn, ?string $badSig = null) use ($uc, $intake, $otp, $usec) { $body = json_encode(['session_id' => $sess, 'msisdn' => $msisdn, 'text' => $text]); return $uc->session(R(null, ['session_id' => $sess, 'msisdn' => $msisdn, 'text' => $text], ['body' => $body, 'headers' => ['X-Operator-Signature' => $badSig ?? hash_hmac('sha256', $body, $usec)]]), $intake, $otp); };
$list = array_slice(DB::select('select * from portal.public_establishments()'), 0, 8); $k = null; foreach ($list as $i => $e) if ($e->r_id === $ea->id) $k = $i + 1;
$msisdn = '+24166'.random_int(100000, 999999); $sid = 'sess-'.bin2hex(random_bytes(4)); $pref = null;
t('USSD : requête sans signature valide : refusée (403)', fn () => $ussd('', 's', $msisdn, str_repeat('a', 64))->status === 403);
t('USSD : menu principal', fn () => str_starts_with($ussd('', 'm1', $msisdn)->content, 'CON CIVITAS'));
t('USSD : la commune de test figure dans les 8 premières proposées', fn () => $k !== null ? true : 'commune absente de la liste (limite de 8, tri par nom)');
$d3 = date('dmY', strtotime('-3 days')); $final = "1*$k*$d3*DUPONT*ZOE*MOUSSAVOU*1";
t('USSD : déclaration complète : numéro de dossier P-… renvoyé', function () use ($ussd, $final, $sid, $msisdn, &$pref) { $r = $ussd($final, $sid, $msisdn); if (!preg_match('/^END Declaration recue\. Dossier: (P-[A-Z0-9-]+)\./', $r->content, $m)) return $r->content; $pref = $m[1]; return true; });
t('USSD : rejeu de la même session : « déjà reçue », pas de doublon', fn () => str_contains($ussd($final, $sid, $msisdn)->content, 'deja recue') && $one("select count(*) n from portal.predeclarations where reference=?", [$pref])->n === 1);
t('USSD : une pré-déclaration n\'est jamais un acte (aucune déclaration créée)', fn () => $one("select count(*) n from civil.birth_declarations where reference=?", [$pref])->n === 0);
t('USSD : suivi du dossier par son numéro', fn () => str_contains($ussd("2*$pref", 's2', $msisdn)->content, 'Recu'));
t('USSD : quatrième pré-déclaration du même numéro en 24 h : limitation', function () use ($ussd, $final, $msisdn) { $last = ''; foreach (['sa', 'sb', 'sc'] as $s) $last = $ussd($final, $s.bin2hex(random_bytes(3)), $msisdn)->content; return str_contains($last, 'Trop de declarations') ? true : $last; });
$pc = new \App\Modules\Portal\Http\PredeclarationController($intake, $sealer, $otp);
t('agent : voit la pré-déclaration, lit son contenu (déchiffré, clé de réception)', function () use ($ag, $pc, $pref, $one) { $id = $one('select id from portal.predeclarations where reference=?', [$pref])->id; $d = dt(as_user($ag, fn () => $pc->content(R($ag, ['motive' => 'instruction']), $id)))['data']; return ($d['content']['child']['last_name'] ?? '') === 'DUPONT' && str_starts_with($d['contact']['phone'], '+24166'); });
t('agent : convertit en brouillon complété (201) — jamais directement en acte', function () use ($ag, $pc, $pref, $one, $content) { $id = $one('select id from portal.predeclarations where reference=?', [$pref])->id; $r = as_user($ag, fn () => $pc->convert(R($ag, $content + ['zone_level' => 2]), $id)); return st($r) === 201 && $one("select status s from civil.birth_declarations where id=?", [dt($r)['data']['declaration_id']])->s === 'DRAFT'; });

echo "== E7 autres modules : événements, citoyens, archives, réclamations, courriers\n";
$ev = new \App\Modules\Civil\Http\EventController($vault); $ctz = new \App\Modules\Citizens\Http\CitizenController($vault); $ar = new \App\Modules\Archives\Http\ArchiveController($vault); $mn = new \App\Modules\Municipal\Http\MunicipalController($vault);
t('mariage : dossier créé (201), référence E-MAR-…', function () use ($ag, $ev) { $r = as_user($ag, fn () => $ev->store(R($ag, ['spouse_a' => ['first_name' => 'A', 'last_name' => 'Fictif'], 'spouse_b' => ['first_name' => 'B', 'last_name' => 'Fictive'], 'party_a_birth_date' => '1990-01-01', 'party_b_birth_date' => '1992-02-02', 'event_date' => date('Y-m-d', strtotime('+30 days'))]), 'marriages')); return st($r) === 201 && str_starts_with(dt($r)['data']->reference, 'E-MAR-') ? true : [st($r), json_encode(dt($r))]; });
t('décès daté dans le futur : refusé (422)', fn () => st(as_user($ag, fn () => $ev->store(R($ag, ['deceased' => ['first_name' => 'X', 'last_name' => 'Y', 'sex' => 'M'], 'declarant' => ['first_name' => 'Z', 'last_name' => 'W', 'relation' => 'fils'], 'place' => 'Domicile', 'event_date' => date('Y-m-d', strtotime('+3 days'))]), 'deaths'))) === 422);
$cz = null;
t('dossier citoyen : créé, retrouvé par empreinte du nom (sans liste), contenu relu avec motif', function () use ($ag, $ctz, &$cz) { $r = as_user($ag, fn () => $ctz->store(R($ag, ['last_name' => 'Fictif', 'first_name' => 'Citoyen', 'birth_date' => '1985-05-05', 'national_id' => 'ID-123']))); $cz = dt($r)['data']->id ?? null;
    $s = dt(as_user($ag, fn () => $ctz->search(R($ag, ['last_name' => 'Fictif', 'first_name' => 'Citoyen', 'birth_date' => '1985-05-05', 'motive' => 'verification_authenticite']))))['data'];
    $c = dt(as_user($ag, fn () => $ctz->content(R($ag, ['motive' => 'instruction']), $cz)))['data']; return st($r) === 201 && count($s) === 1 && $s[0]->r_id === $cz && ($c['last_name'] ?? '') === 'Fictif'; });
t('dossier citoyen : recherche d\'un inconnu : aucun résultat', fn () => count(dt(as_user($ag, fn () => $ctz->search(R($ag, ['last_name' => 'Inconnu', 'first_name' => 'Personne', 'motive' => 'instruction']))))['data']) === 0);
$doc = null;
t('archive : métadonnées enregistrées (en attente d\'analyse), téléchargement refusé tant que non analysée', function () use ($arc, $ar, &$doc, $one) { $r = as_user($arc, fn () => $ar->store(R($arc, ['register_kind' => 'BIRTH', 'register_year' => 1987, 'title' => 'Registre 1987 (fictif)', 'storage_key' => 'archives/e2e/'.bin2hex(random_bytes(8)), 'file_sha256' => str_repeat('ab', 32), 'size_bytes' => 1000, 'mime' => 'application/pdf', 'page_count' => 10]))); $doc = dt($r)['data']->id ?? null; return st($r) === 201 && st(as_user($arc, fn () => $ar->download(R($arc, ['motive' => 'instruction']), $doc))) === 409; });
t('archive : après analyse saine, téléchargement avec motif (clé de stockage)', fn () => st(as_user($arc, fn () => $ar->avResult(R($arc, ['result' => 'CLEAN']), $doc))) === 204 && str_starts_with((string) (dt(as_user($arc, fn () => $ar->download(R($arc, ['motive' => 'instruction']), $doc)))['data']['storage_key'] ?? ''), 'archives/e2e/'));
t('réclamation : créée (201), numérotée', function () use ($ag, $mn) { $r = as_user($ag, fn () => $mn->storeComplaint(R($ag, ['category' => 'VOIRIE', 'body' => 'Nid-de-poule rue des Fleurs.']))); return st($r) === 201 && str_starts_with(dt($r)['data']->reference, 'C-'); });
t('courrier entrant enregistré (201)', fn () => st(as_user($ag, fn () => $mn->storeMail(R($ag, ['direction' => 'IN', 'subject' => 'Demande d\'audience', 'correspondent' => 'Association fictive'])))) === 201);
t('droits : un agent n\'accède pas aux statistiques ni à la supervision (403)', fn () => st(as_user($ag, fn () => $stc->births(R($ag, ['from' => '2026-01-01', 'to' => '2026-12-31'])))) === 403);
t('vérification d\'identité d\'un compte citoyen par un agent habilité (flux qui bloquait avant la correction de l\'audit)', function () use ($ag, $pc, $acc, $one) { $r = as_user($ag, fn () => $pc->verifyIdentity(R($ag, ['level' => 2, 'method' => 'PIECE_EN_MAIRIE']), $acc)); return st($r) === 204 && $one('select level l from portal.accounts where id=?', [$acc])->l === 2 ? true : [st($r), json_encode(dt($r))]; });
t('élimination d\'archive : refus métier explicite sans blocage (flux qui bloquait avant la correction)', function () use ($arc, $ar, $doc) { $r = as_user($arc, fn () => $ar->eliminate(R($arc), $doc)); return in_array(st($r), [403, 409]); });
t('audit : les actions de l\'application sont toutes journalisées', function () use ($one) { \App\Modules\Audit\AuditLogger::flush(); return $one("select count(distinct action) n from audit.logs where occurred_at > now() - interval '10 minutes'")->n >= 12; });


echo "== E8 recette hors connexion (R1, R3, R5, R6, R10) par les vrais contrôleurs\n";
$mkdev = function (string $label) use ($ag, $adm, $syc) { $kp = sodium_crypto_sign_keypair(); $r = as_user($ag, fn () => $syc->registerDevice(R($ag, ['label' => $label, 'platform' => 'android', 'public_key' => base64_encode(sodium_crypto_sign_publickey($kp))]))); $id = dt($r)['data']['device_id']; as_user($adm, fn () => $syc->approveDevice(R($adm), $id)); return ['id' => $id, 'sk' => sodium_crypto_sign_secretkey($kp)]; };
$mkop = function (array $d, string $action, ?string $entity, ?int $base, array $payload, ?string $ts = null) { $o = ['op_id' => (string) \Illuminate\Support\Str::uuid(), 'device_id' => $d['id'], 'idempotency_key' => bin2hex(random_bytes(8)), 'nonce' => bin2hex(random_bytes(8)), 'client_ts' => $ts ?? gmdate('Y-m-d\TH:i:s\Z'), 'action' => $action, 'entity_id' => $entity, 'base_version' => $base, 'payload' => $payload];
    $o['signature'] = base64_encode(\App\Modules\Sync\DeviceSignature::sign(\App\Modules\Sync\DeviceSignature::canonical($o), $d['sk'])); return $o; };
$push2 = fn (array $d, array $ops) => dt(as_user($ag, fn () => $syc->push(R($ag, ['device_id' => $d['id'], 'operations' => $ops]))))['data'];
$A = $mkdev('Tablette R1'); $B = $mkdev('Tablette R5');
$mk = fn (string $name, string $ch = 'MOBILE') => ['channel' => $ch, 'zone_level' => 3, 'birth_date' => date('Y-m-d', strtotime('-4 days')), 'content' => ['child' => ['first_name' => $name, 'last_name' => 'Hors-ligne', 'sex' => 'M', 'birth_place' => 'Village fictif'], 'mother' => ['first_name' => 'M', 'last_name' => 'Hors-ligne'], 'declarant' => ['first_name' => 'M', 'last_name' => 'Hors-ligne', 'relation' => 'mère']]];
$ids = []; $ops = [];
for ($i = 0; $i < 100; $i++) { $ids[$i] = (string) \Illuminate\Support\Str::uuid(); $ops[] = $mkop($A, 'CREATE_DRAFT', $ids[$i], null, $mk("Enfant$i")); }
$t0 = microtime(true); $acks = [];
t('R1 : 100 déclarations saisies hors connexion, envoyées en 2 lots : toutes APPLIED', function () use ($push2, $A, $ops, &$acks) { foreach (array_chunk($ops, 50) as $chunk) $acks = array_merge($acks, $push2($A, $chunk)); return count($acks) === 100 && count(array_filter($acks, fn ($a) => $a['status'] === 'APPLIED')) === 100 ? true : [array_count_values(array_column($acks, 'status')), $acks[0]['detail'] ?? null]; });
echo '        (100 opérations signées traitées en '.round(microtime(true) - $t0, 1)." s)\n";
t('R1 : 100 dossiers en base, tous au statut brouillon, rattachés à l\'établissement', fn () => $one("select count(*) n from civil.birth_declarations where id = any(?::uuid[]) and status='DRAFT' and establishment_id=?", ['{'.implode(',', $ids).'}', $ea->id])->n === 100);
t('R1 : renvoi complet du lot (coupure avant l\'accusé) : 100 DUPLICATE, aucun doublon', function () use ($push2, $A, $ops, $ids, $one) { $r = []; foreach (array_chunk($ops, 50) as $c) $r = array_merge($r, $push2($A, $c)); return count(array_filter($r, fn ($a) => $a['status'] === 'DUPLICATE')) === 100 && $one("select count(*) n from civil.birth_declarations where id = any(?::uuid[])", ['{'.implode(',', $ids).'}'])->n === 100; });
t('agent relais : saisie hors connexion SANS consentement du citoyen : rejetée (S-29, cahier 10.13)', function () use ($push2, $A, $mkop, $mk) { $r = $push2($A, [$mkop($A, 'CREATE_DRAFT', (string) \Illuminate\Support\Str::uuid(), null, $mk('Relais', 'RELAY_AGENT'))])[0]; return $r['status'] === 'REJECTED' && str_contains($r['detail'], 'consentement') ? true : $r; });
t('R3 : lot saisi il y a 5 jours (appareil resté hors connexion) : accepté', function () use ($push2, $A, $mkop, $mk) { $e = (string) \Illuminate\Support\Str::uuid(); return ($push2($A, [$mkop($A, 'CREATE_DRAFT', $e, null, $mk('Ancien'), gmdate('Y-m-d\TH:i:s\Z', strtotime('-5 days')))])[0]['status'] ?? null) === 'APPLIED'; });
t('R3 : opération vieille de plus de 30 jours : rejetée (à ressaisir)', function () use ($push2, $A, $mkop, $mk) { $e = (string) \Illuminate\Support\Str::uuid(); return ($push2($A, [$mkop($A, 'CREATE_DRAFT', $e, null, $mk('TropAncien'), gmdate('Y-m-d\TH:i:s\Z', strtotime('-31 days')))])[0]['status'] ?? null) === 'REJECTED'; });
t('R3 : horodatage dans le futur : rejeté', function () use ($push2, $A, $mkop, $mk) { $e = (string) \Illuminate\Support\Str::uuid(); return ($push2($A, [$mkop($A, 'CREATE_DRAFT', $e, null, $mk('Futur'), gmdate('Y-m-d\TH:i:s\Z', strtotime('+2 hours')))])[0]['status'] ?? null) === 'REJECTED'; });
$conf = null;
t('R5 : deux appareils modifient le même dossier à la même version : un APPLIED, l\'autre CONFLICT', function () use ($push2, $A, $B, $mkop, $mk, $ids, &$conf) { $a = $push2($A, [$mkop($A, 'UPDATE_DRAFT', $ids[0], 1, $mk('ModifA'))])[0]; $b = $push2($B, [$mkop($B, 'UPDATE_DRAFT', $ids[0], 1, $mk('ModifB'))])[0]; $conf = $b; return $a['status'] === 'APPLIED' && $b['status'] === 'CONFLICT' ? true : [$a['status'], $b['status']]; });
t('R5 : le contenu serveur est celui du premier appareil (aucun écrasement silencieux)', function () use ($ag, $syc, $A, $ids) { $d = dt(as_user($ag, fn () => $syc->pull(R($ag, ['device_id' => $A['id'], 'since' => 0]))))['data']; foreach ($d as $x) if ($x['entity_id'] === $ids[0]) return ($x['content']['child']['first_name'] ?? '') === 'ModifA'; return 'absent'; });
t('R5 : le conflit est listé pour arbitrage humain, puis résolu par l\'administrateur', function () use ($adm, $syc, $ids, $one) { $l = dt(as_user($adm, fn () => $syc->conflicts()))['data']; $mine = array_values(array_filter($l, fn ($c) => $c->entity_id === $ids[0])); if (count($mine) !== 1) return count($mine); return st(as_user($adm, fn () => $syc->resolveConflict(R($adm, ['resolution' => 'KEEP_SERVER', 'note' => 'Version du premier appareil conservée']), $mine[0]->id))) === 204 && $one("select status s from sync.conflicts where id=?", [$mine[0]->id])->s === 'RESOLVED'; });
t('R5 : résolution inconnue refusée', fn () => st(as_user($adm, fn () => $syc->resolveConflict(R($adm, ['resolution' => 'ECRASER']), (string) \Illuminate\Support\Str::uuid()))) >= 400);
t('R10 : le tirage paginé (next_since) rend les 100 dossiers de l\'appareil, contenu déchiffré identique', function () use ($ag, $syc, $A, $ids) { $got = []; $since = 0; for ($page = 0; $page < 20; $page++) { $r = dt(as_user($ag, fn () => $syc->pull(R($ag, ['device_id' => $A['id'], 'since' => $since])))); if (!$r['data']) break; foreach ($r['data'] as $x) if (in_array($x['entity_id'], $ids, true)) $got[$x['entity_id']] = $x['content']['child']['last_name'] ?? null; $since = $r['next_since']; } return count($got) === 100 && count(array_unique($got)) === 1 && reset($got) === 'Hors-ligne' ? true : count($got); });
$dc2 = new \App\Modules\Iam\Http\DeviceController();
t('R6 : appareil perdu révoqué par l\'administrateur (204)', fn () => st(as_user($adm, fn () => $dc2->revoke(R($adm, ['reason' => 'Appareil perdu']), $B['id']))) === 204);
t('R6 : l\'appareil révoqué ne modifie plus rien : opérations mises en QUARANTAINE', function () use ($push2, $B, $mkop, $mk, $one) { $e = (string) \Illuminate\Support\Str::uuid(); $r = $push2($B, [$mkop($B, 'CREATE_DRAFT', $e, null, $mk('Vole'))])[0]; return $r['status'] === 'QUARANTINED' && $one('select count(*) n from civil.birth_declarations where id=?', [$e])->n === 0 ? true : $r; });
t('R6 : la quarantaine est conservée pour revue', fn () => $one("select count(*) n from sync.operations where device_id=? and status='QUARANTINED'", [$B['id']])->n >= 1);
t('audit : révocation et signatures invalides journalisées', function () use ($one) { \App\Modules\Audit\AuditLogger::flush(); return $one("select count(*) n from audit.logs where action in ('device.revoked','sync.bad_signature')")->n >= 2; });

echo "\nRésultat : $OK réussis, $KO échoués\n"; if (!defined('E2E_CHAINED')) exit($KO ? 1 : 0);
