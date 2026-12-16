<?php

// ⚠ Écrit à l'Étape 1 mais NON EXÉCUTÉ dans l'environnement de génération (pas de Composer). À exécuter en CI / en local
// après : infra/scripts/bootstrap-backend.sh, infra/scripts/db-init.sh, php artisan migrate --database=migrator
use Illuminate\Support\Facades\DB;
use PragmaRX\Google2FA\Google2FA;

const PW = 'Mot-de-passe-FICTIF-12!';

function firstRun(): array
{
    $r = test()->withHeader('X-Setup-Token', config('civitas.setup_token'))->postJson('/api/v1/setup/first-run', [
        'establishment_code' => 'gabon', 'establishment_name' => 'Autorité nationale (fictif)', 'email' => 'admin@example.invalid',
        'full_name' => 'Admin Fictif', 'password' => PW]);
    $r->assertCreated();
    parse_str(parse_url($r->json('totp_provisioning_uri'), PHP_URL_QUERY), $q);

    return [$r->json('user_id'), $q['secret']];
}
function login(string $secret, string $email = 'admin@example.invalid', string $pw = PW)
{
    return test()->postJson('/api/v1/auth/login', ['email' => $email, 'password' => $pw, 'totp' => (new Google2FA)->getCurrentOtp($secret)]);
}

it('refuse la première configuration sans jeton de setup, puis la réalise une seule fois', function () {
    $this->postJson('/api/v1/setup/first-run', [])->assertForbidden();
    [, $secret] = firstRun();
    expect($secret)->not->toBeEmpty();
    $this->getJson('/api/v1/setup/status')->assertJson(['initialized' => true]);
    $this->withHeader('X-Setup-Token', config('civitas.setup_token'))->postJson('/api/v1/setup/first-run', [
        'establishment_code' => 'autre', 'establishment_name' => 'X', 'email' => 'b@example.invalid', 'full_name' => 'B', 'password' => PW])->assertStatus(409);
});

it('exige mot de passe ET code TOTP, avec message identique en cas d\'échec', function () {
    [, $secret] = firstRun();
    $bad = $this->postJson('/api/v1/auth/login', ['email' => 'admin@example.invalid', 'password' => PW, 'totp' => '000000'])->assertUnauthorized();
    $unknown = $this->postJson('/api/v1/auth/login', ['email' => 'nobody@example.invalid', 'password' => PW, 'totp' => '000000'])->assertUnauthorized();
    expect($bad->json())->toEqual($unknown->json());
    login($secret)->assertOk()->assertJsonStructure(['access_token', 'refresh_token', 'expires_in']);
});

it('impose le changement de mot de passe puis donne accès', function () {
    [, $secret] = firstRun();
    $t = login($secret)->json();
    $this->withToken($t['access_token'])->getJson('/api/v1/auth/me')->assertForbidden()->assertJson(['code' => 'CHANGEMENT_MOT_DE_PASSE_REQUIS']);
    $this->withToken($t['access_token'])->postJson('/api/v1/auth/password', ['current_password' => PW, 'new_password' => 'Autre-mot-de-passe-12!'])->assertNoContent();
    $this->withToken($t['access_token'])->getJson('/api/v1/auth/me')->assertOk();
});

it('détecte la réutilisation d\'un jeton de renouvellement et révoque la session', function () {
    [, $secret] = firstRun();
    $t = login($secret)->json();
    $n = $this->postJson('/api/v1/auth/refresh', ['refresh_token' => $t['refresh_token']])->assertOk()->json();
    $this->postJson('/api/v1/auth/refresh', ['refresh_token' => $t['refresh_token']])->assertUnauthorized();   // réutilisation
    $this->postJson('/api/v1/auth/refresh', ['refresh_token' => $n['refresh_token']])->assertUnauthorized();    // famille révoquée
    $this->withToken($n['access_token'])->getJson('/api/v1/establishments')->assertUnauthorized();
});

it('verrouille progressivement après 5 échecs', function () {
    [, $secret] = firstRun();
    for ($i = 0; $i < 5; $i++) {
        $this->postJson('/api/v1/auth/login', ['email' => 'admin@example.invalid', 'password' => 'faux', 'totp' => '000000']);
    }
    login($secret)->assertUnauthorized();   // même avec les bons identifiants : compte verrouillé
});

it('crée des établissements, cloisonne les administrateurs, et refuse le motif absent', function () {
    [, $secret] = firstRun();
    $t = login($secret)->json();
    $this->withToken($t['access_token'])->postJson('/api/v1/auth/password', ['current_password' => PW, 'new_password' => 'Autre-mot-de-passe-12!'])->assertNoContent();
    $h = ['Authorization' => 'Bearer '.$t['access_token']];
    $this->withHeaders($h)->postJson('/api/v1/territories/import', ['nodes' => [
        ['level' => 'COUNTRY', 'code' => 'gabon', 'name' => 'Pays fictif'],
        ['level' => 'COMMUNE', 'code' => 'commune_a', 'name' => 'Commune A', 'parent_path' => 'gabon'],
        ['level' => 'COMMUNE', 'code' => 'commune_b', 'name' => 'Commune B', 'parent_path' => 'gabon']]])->assertCreated();
    $nat = $this->withHeaders($h)->getJson('/api/v1/establishments')->json('data.0.id');
    $terr = collect($this->withHeaders($h)->getJson('/api/v1/territories/tree')->json('data'))->keyBy('code');
    $mk = fn ($code, $t) => $this->withHeaders($h)->postJson('/api/v1/establishments', ['parent_id' => $nat, 'territory_id' => $terr[$t]['id'],
        'type' => 'COMMUNE', 'code' => $code, 'name' => "Mairie $code (fictif)"])->assertCreated()->json('data.id');
    $a = $mk('commune_a', 'commune_a');
    $b = $mk('commune_b', 'commune_b');
    foreach ([$a, $b] as $id) {
        $this->withHeaders($h)->postJson("/api/v1/establishments/$id/activate")->assertOk();
    }

    // création de l'administrateur : le motif est obligatoire pour agir sur un établissement fils
    $this->withHeaders($h)->postJson("/api/v1/establishments/$a/admins", ['email' => 'adm.a@example.invalid', 'full_name' => 'Admin A'])->assertNotFound();
    $inv = $this->withHeaders($h + ['X-Access-Motive' => 'creation_administrateur'])
        ->postJson("/api/v1/establishments/$a/admins", ['email' => 'adm.a@example.invalid', 'full_name' => 'Admin A'])->assertCreated()->json();
    parse_str(parse_url($inv['totp_provisioning_uri'], PHP_URL_QUERY), $q);
    $ta = login($q['secret'], 'adm.a@example.invalid', $inv['temporary_password'])->assertOk()->json();
    $this->withToken($ta['access_token'])->postJson('/api/v1/auth/password', ['current_password' => $inv['temporary_password'], 'new_password' => 'Autre-mot-de-passe-12!'])->assertNoContent();

    // cloisonnement : l'admin de A ne voit ni ne gère B ; il ne peut pas créer d'établissement (pas la permission)
    $this->withToken($ta['access_token'])->getJson("/api/v1/establishments/$b")->assertNotFound();
    $this->withToken($ta['access_token'])->getJson("/api/v1/establishments/$nat")->assertNotFound();
    $this->withToken($ta['access_token'])->postJson('/api/v1/establishments', ['parent_id' => $a, 'territory_id' => $terr['commune_a']['id'], 'type' => 'POINT_RELAIS', 'code' => 'x', 'name' => 'X'])->assertForbidden();

    // suspension (R12) : l'administrateur de A perd l'accès, les données restent
    $this->withHeaders($h)->postJson("/api/v1/establishments/$a/suspend")->assertOk();
    $this->withToken($ta['access_token'])->getJson('/api/v1/auth/me')->assertUnauthorized();
    expect(DB::connection('testadmin')->table('iam.users')->where('email', 'adm.a@example.invalid')->count())->toBe(1);

    // l'audit est intact
    expect(DB::selectOne('select audit.verify_chain() as v')->v)->toBeNull();
});
