<?php

// ⚠ Écrit à l'Étape 2, NON EXÉCUTÉ dans l'environnement de génération (pas de Composer). Les règles métier sont déjà prouvées
// en base par infra/tests/db/step2.sh (171 tests exécutés) ; ce test vérifie le câblage HTTP, le chiffrement et la traduction des erreurs.
use App\Modules\Crypto\Kms;
use Illuminate\Support\Facades\Crypt;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Hash;
use PragmaRX\Google2FA\Google2FA;

function sa()
{
    return DB::connection('testadmin');
}
function fixtures(): array
{
    $sa = sa();
    $sa->unprepared("insert into geo.territories(level,code,name) values ('COUNTRY','gabon','Pays fictif');
      insert into geo.territories(parent_id,level,code,name) select id,'ARRONDISSEMENT','arr1','Arr 1' from geo.territories where code='gabon';
      insert into geo.territories(parent_id,level,code,name) select id,'ARRONDISSEMENT','arr2','Arr 2' from geo.territories where code='gabon';
      insert into est.establishments(type,code,name,status) values ('NATIONAL','gabon','National (fictif)','ACTIF');
      insert into est.establishments(parent_id,territory_id,type,code,name,status) select e.id,t.id,'ARRONDISSEMENT','arr1','Arr 1','ACTIF' from est.establishments e, geo.territories t where e.code='gabon' and t.code='arr1';
      insert into est.establishments(parent_id,territory_id,type,code,name,status) select e.id,t.id,'ARRONDISSEMENT','arr2','Arr 2','ACTIF' from est.establishments e, geo.territories t where e.code='gabon' and t.code='arr2';");

    return [];
}
function makeUser(string $email, string $role, string $est, bool $habilitation = false): array
{
    $secret = (new Google2FA)->generateSecretKey();
    $id = sa()->selectOne("insert into iam.users(establishment_id,email,full_name,password_hash,must_change_password,totp_secret_encrypted,totp_confirmed_at)
        select id,?,?,?,false,decode(?, 'base64'),now() from est.establishments where code=? returning id",
        [$email, 'Fictif '.$email, Hash::make('Mot-de-passe-FICTIF-12!'), base64_encode(Crypt::encryptString($secret)), $est])->id;
    sa()->insert('insert into iam.user_roles(user_id,role_code,establishment_id) select ?, ?, id from est.establishments where code=?', [$id, $role, $est]);
    if ($habilitation) {
        sa()->insert("insert into iam.legal_habilitations(user_id,establishment_id,kind,decision_reference,valid_from) select ?, id, 'OFFICIER_ETAT_CIVIL','Arrêté fictif',now()-interval '1 day' from est.establishments where code=?", [$id, $est]);
    }

    return [$id, $secret];
}
function tokenFor(string $email, string $secret): string
{
    return test()->postJson('/api/v1/auth/login', ['email' => $email, 'password' => 'Mot-de-passe-FICTIF-12!', 'totp' => (new Google2FA)->getCurrentOtp($secret)])->assertOk()->json('access_token');
}
const CONTENT = ['child' => ['first_name' => 'Enfant', 'last_name' => 'Fictif', 'sex' => 'F', 'birth_place' => 'Maternité fictive'],
    'mother' => ['first_name' => 'Mère', 'last_name' => 'Fictive'], 'declarant' => ['first_name' => 'Mère', 'last_name' => 'Fictive', 'relation' => 'mère']];

beforeEach(function () {
    config(['civitas.kms_sim_key' => base64_encode(random_bytes(32)), 'civitas.blind_index_key' => base64_encode(random_bytes(32))]);
    $this->app->forgetInstance(Kms::class);
});

it('mène une naissance de la déclaration à l\'acte, avec chiffrement et séparation des tâches', function () {
    fixtures();
    [, $sAg] = makeUser('agent@example.invalid', 'AGENT_ADMIN', 'arr1');
    [, $sOf] = makeUser('officier@example.invalid', 'OFFICIER_EC', 'arr1', true);
    [, $sNo] = makeUser('officier.sans@example.invalid', 'OFFICIER_EC', 'arr1', false);
    [, $sOth] = makeUser('autre@example.invalid', 'AGENT_ADMIN', 'arr2');
    $ag = tokenFor('agent@example.invalid', $sAg);
    $of = tokenFor('officier@example.invalid', $sOf);
    $no = tokenFor('officier.sans@example.invalid', $sNo);
    $oth = tokenFor('autre@example.invalid', $sOth);

    $c = $this->withToken($ag)->postJson('/api/v1/civil/births', CONTENT + ['birth_date' => now()->subDays(3)->toDateString(), 'channel' => 'COUNTER', 'zone_level' => 1, 'submit' => true])
        ->assertCreated()->assertJsonPath('data.status', 'SUBMITTED')->assertJsonPath('data.late', false);
    $id = $c->json('data.id');
    expect($c->json('data.reference'))->toMatch('/^D-ARR1-\d{4}-000001$/');

    // chiffrement : le nom n'apparaît nulle part en clair dans la base
    $raw = stream_get_contents(sa()->selectOne('select content_encrypted from civil.birth_declarations where id = ?', [$id])->content_encrypted);
    expect($raw)->not->toContain('Fictif');

    // cloisonnement
    $this->withToken($oth)->getJson("/api/v1/civil/births/$id")->assertNotFound();
    $this->withToken($oth)->getJson('/api/v1/civil/births')->assertOk()->assertJsonCount(0, 'data');

    // lecture du contenu : motif obligatoire et de la liste fermée
    $this->withToken($ag)->postJson("/api/v1/civil/births/$id/content", [])->assertUnprocessable();
    $this->withToken($ag)->postJson("/api/v1/civil/births/$id/content", ['motive' => 'curiosite'])->assertUnprocessable();
    $this->withToken($ag)->postJson("/api/v1/civil/births/$id/content", ['motive' => 'saisie_dossier'])->assertOk()->assertJsonPath('data.child.last_name', 'Fictif');

    // séparation des tâches et habilitation (appliquées par la base)
    $this->withToken($ag)->postJson("/api/v1/civil/births/$id/review")->assertForbidden();              // l'auteur n'instruit pas son dossier
    $this->withToken($of)->postJson("/api/v1/civil/births/$id/review")->assertOk();
    $this->withToken($no)->postJson("/api/v1/civil/births/$id/approve")->assertForbidden();             // officier sans habilitation
    $this->withToken($of)->postJson("/api/v1/civil/births/$id/register")->assertUnprocessable();        // pas encore approuvé
    $this->withToken($of)->postJson("/api/v1/civil/births/$id/approve")->assertOk();
    $this->withToken($of)->postJson("/api/v1/civil/births/$id/register")->assertOk()->assertJsonPath('data.status', 'REGISTERED');
    $this->withToken($of)->postJson("/api/v1/civil/births/$id/cancel", ['reason' => 'test'])->assertStatus(409);   // dossier clos
    $this->withToken($of)->getJson("/api/v1/civil/births/$id/timeline")->assertOk()->assertJsonCount(4, 'data');

    // rectification = nouvelle version
    $act = sa()->selectOne('select id, act_number from civil.birth_acts where declaration_id = ?', [$id]);
    expect($act->act_number)->toMatch('/^NAI-ARR1-\d{4}-000001$/');
    $rc = $this->withToken($ag)->postJson('/api/v1/civil/rectifications', ['act_id' => $act->id, 'reason' => 'Faute de frappe', 'birth_date' => now()->subDays(3)->toDateString()] + CONTENT)->assertCreated();
    $this->withToken($ag)->postJson('/api/v1/civil/rectifications/'.$rc->json('data.id').'/decision', ['decision' => 'approve', 'decision_reference' => 'X'])->assertForbidden();
    $this->withToken($of)->postJson('/api/v1/civil/rectifications/'.$rc->json('data.id').'/decision', ['decision' => 'approve', 'decision_reference' => 'Jugement fictif n°1'])->assertOk();
    expect(sa()->selectOne('select count(*) c from civil.birth_acts where declaration_id = ?', [$id])->c)->toBe(2);
    expect(DB::selectOne('select audit.verify_chain() as v')->v)->toBeNull();
});
