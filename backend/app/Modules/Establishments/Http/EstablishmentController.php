<?php

namespace App\Modules\Establishments\Http;

use App\Modules\Audit\AuditLogger;
use Illuminate\Database\QueryException;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;
use Illuminate\Support\Facades\Crypt;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Hash;
use Illuminate\Support\Str;
use PragmaRX\Google2FA\Google2FA;

class EstablishmentController extends Controller
{
    private const COLS = 'id, parent_id, territory_id, type, code, name, status, hosting_mode, timezone, path::text as path, version';

    // Transitions autorisées du cycle de vie (jamais de suppression : l'historique est conservé).
    private const TRANSITIONS = ['activate' => [['BROUILLON', 'SUSPENDU'], 'ACTIF'], 'suspend' => [['ACTIF'], 'SUSPENDU'], 'close' => [['ACTIF', 'SUSPENDU'], 'CLOTURE']];

    private function notFound()
    {
        return response()->json(['code' => 'INTROUVABLE', 'message' => 'Élément introuvable.'], 404);
    }

    public function index()
    {
        return ['data' => DB::select('select '.self::COLS.' from est.establishments order by path')];
    }

    public function show(string $id)
    {
        $e = DB::selectOne('select '.self::COLS.' from est.establishments where id = ?', [$id]);

        return $e ? ['data' => $e] : $this->notFound();      // 404 aussi hors périmètre : on ne révèle pas l'existence
    }

    public function store(Request $r)
    {
        $d = $r->validate(['parent_id' => 'required|uuid', 'territory_id' => 'required|uuid',
            'type' => 'required|in:PROVINCE,DEPARTEMENT,COMMUNE,ARRONDISSEMENT,CENTRE_ETAT_CIVIL,POINT_RELAIS',
            'code' => ['required', 'regex:/^[a-z][a-z0-9_]{0,62}$/'], 'name' => 'required|string|max:200',
            'hosting_mode' => 'sometimes|in:A_CENTRAL,B_LOCAL,C_HYBRIDE', 'timezone' => 'sometimes|timezone']);
        try {
            $e = DB::selectOne('insert into est.establishments(parent_id, territory_id, type, code, name, hosting_mode, timezone)
                values (?,?,?,?,?,?,?) returning '.self::COLS, [$d['parent_id'], $d['territory_id'], $d['type'], $d['code'], $d['name'],
                $d['hosting_mode'] ?? 'A_CENTRAL', $d['timezone'] ?? 'Africa/Libreville']);
        } catch (QueryException $x) {
            if (in_array($x->errorInfo[0] ?? '', ['42501', '23503'], true)) {
                return $this->notFound();
            }
            if (($x->errorInfo[0] ?? '') === '23505') {
                return response()->json(['code' => 'DEJA_EXISTANT', 'message' => 'Un établissement avec ce code existe déjà ici.'], 409);
            }
            throw $x;
        }
        AuditLogger::log($r, 'est.created', 'establishment', $e->id, null, ['type' => $d['type'], 'code' => $d['code']]);

        return response()->json(['data' => $e], 201);
    }

    public function activate(Request $r, string $id)
    {
        return $this->transition($r, $id, 'activate');
    }

    public function suspend(Request $r, string $id)
    {
        return $this->transition($r, $id, 'suspend');
    }

    public function close(Request $r, string $id)
    {
        return $this->transition($r, $id, 'close');
    }

    private function transition(Request $r, string $id, string $action)
    {
        [$from, $to] = self::TRANSITIONS[$action];
        $e = DB::selectOne('select status from est.establishments where id = ? for update', [$id]);
        if (! $e) {
            return $this->notFound();
        }
        if (! in_array($e->status, $from, true)) {
            return response()->json(['code' => 'ETAT_INVALIDE', 'message' => 'Cette opération n\'est pas possible dans l\'état actuel.'], 422);
        }
        DB::update('update est.establishments set status = ? where id = ?', [$to, $id]);
        AuditLogger::log($r, 'est.'.$action, 'establishment', $id, null, ['from' => $e->status, 'to' => $to]);

        return ['data' => DB::selectOne('select '.self::COLS.' from est.establishments where id = ?', [$id])];
    }

    /** Création de l'administrateur d'établissement : exige l'en-tête X-Access-Motive: creation_administrateur (accès à un établissement fils). */
    public function createAdmin(Request $r, string $id, Google2FA $g2fa)
    {
        $d = $r->validate(['email' => 'required|email|max:200', 'full_name' => 'required|string|max:200']);
        $secret = $g2fa->generateSecretKey();
        $temp = Str::password(20);
        try {
            $u = DB::selectOne("insert into iam.users(establishment_id, email, full_name, password_hash, totp_secret_encrypted, created_by)
                values (?, lower(?), ?, ?, decode(?, 'base64'), ?) returning id", [$id, $d['email'], $d['full_name'], Hash::make($temp),
                base64_encode(Crypt::encryptString($secret)), $r->user()->id]);
            DB::insert('insert into iam.user_roles(user_id, role_code, establishment_id, granted_by) values (?, ?, ?, ?)', [$u->id, 'ETAB_ADMIN', $id, $r->user()->id]);
        } catch (QueryException $x) {
            $s = $x->errorInfo[0] ?? '';
            if ($s === '42501' || $s === '23503' || str_contains($x->getMessage(), 'row-level security')) {
                return $this->notFound();
            }
            if ($s === '23505') {
                return response()->json(['code' => 'DEJA_EXISTANT', 'message' => 'Un compte existe déjà avec cet e-mail.'], 409);
            }
            throw $x;
        }
        AuditLogger::log($r, 'est.admin_created', 'user', $u->id, $r->header('X-Access-Motive'), ['establishment_id' => $id]);

        // Invitation : identifiants temporaires montrés UNE fois (l'envoi par e-mail/SMS arrive à l'Étape 8) ; changement obligatoire à la 1re connexion.
        return response()->json(['user_id' => $u->id, 'temporary_password' => $temp,
            'totp_provisioning_uri' => $g2fa->getQRCodeUrl(config('app.name'), $d['email'], $secret)], 201);
    }
}
