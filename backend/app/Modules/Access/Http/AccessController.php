<?php

namespace App\Modules\Access\Http;

use App\Modules\Audit\AuditLogger;
use App\Modules\Core\MapsDatabaseErrors;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;
use Illuminate\Support\Facades\Crypt;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Hash;
use Illuminate\Support\Str;
use PragmaRX\Google2FA\Google2FA;

/**
 * Attribution des rôles, permissions et habilitations légales. La base REFUSE toute auto-attribution, exige la permission dédiée et impose l'attributeur
 * (iam.grants_guard). Agir sur un autre établissement exige l'en-tête X-Access-Motive (accès nominatif transversal, journalisé).
 */
class AccessController extends Controller
{
    use MapsDatabaseErrors;

    public function createUser(Request $r, Google2FA $g2fa)
    {
        $d = $r->validate(['establishment_id' => 'required|uuid', 'email' => 'required|email|max:200', 'full_name' => 'required|string|max:200',
            'role_code' => 'required|string|exists:iam.roles,code']);
        $secret = $g2fa->generateSecretKey();
        $temp = Str::password(20);

        return $this->guard(function () use ($r, $d, $g2fa, $secret, $temp) {
            $u = DB::selectOne("insert into iam.users(establishment_id, email, full_name, password_hash, totp_secret_encrypted) values (?, lower(?), ?, ?, decode(?, 'base64')) returning id",
                [$d['establishment_id'], $d['email'], $d['full_name'], Hash::make($temp), base64_encode(Crypt::encryptString($secret))]);
            DB::insert('insert into iam.user_roles(user_id, role_code, establishment_id) values (?, ?, ?)', [$u->id, $d['role_code'], $d['establishment_id']]);
            AuditLogger::log($r, 'access.user_created', 'user', $u->id, $r->header('X-Access-Motive'), ['role' => $d['role_code']]);

            return response()->json(['data' => ['user_id' => $u->id, 'temporary_password' => $temp, 'totp_provisioning_uri' => $g2fa->getQRCodeUrl(config('app.name'), $d['email'], $secret)]], 201);
        });
    }

    public function assignRole(Request $r, string $id)
    {
        $d = $r->validate(['role_code' => 'required|string', 'establishment_id' => 'required|uuid', 'expires_at' => 'nullable|date']);

        return $this->guard(function () use ($r, $id, $d) {
            DB::insert('insert into iam.user_roles(user_id, role_code, establishment_id, expires_at) values (?, ?, ?, ?)', [$id, $d['role_code'], $d['establishment_id'], $d['expires_at'] ?? null]);
            AuditLogger::log($r, 'access.role_assigned', 'user', $id, $r->header('X-Access-Motive'), ['role' => $d['role_code']]);

            return response()->noContent();
        });
    }

    public function grantPermission(Request $r, string $id)
    {
        $d = $r->validate(['permission_code' => 'required|string|exists:iam.permissions,code', 'establishment_id' => 'required|uuid', 'expires_at' => 'nullable|date', 'motive' => 'nullable|string|max:200']);

        return $this->guard(function () use ($r, $id, $d) {
            DB::insert('insert into iam.user_permissions(user_id, permission_code, establishment_id, expires_at, motive) values (?, ?, ?, ?, ?)', [$id, $d['permission_code'], $d['establishment_id'], $d['expires_at'] ?? null, $d['motive'] ?? null]);
            AuditLogger::log($r, 'access.permission_granted', 'user', $id, $r->header('X-Access-Motive'), ['permission' => $d['permission_code']]);

            return response()->noContent();
        });
    }

    /** Habilitation légale nominative (J2) : décision, durée de validité ; ne confère rien sans la permission juridique correspondante. */
    public function createHabilitation(Request $r, string $id)
    {
        $d = $r->validate(['establishment_id' => 'required|uuid', 'decision_reference' => 'required|string|max:300', 'valid_from' => 'required|date', 'valid_to' => 'nullable|date|after:valid_from']);

        return $this->guard(function () use ($r, $id, $d) {
            $row = DB::selectOne("insert into iam.legal_habilitations(user_id, establishment_id, kind, decision_reference, valid_from, valid_to) values (?, ?, 'OFFICIER_ETAT_CIVIL', ?, ?, ?) returning id",
                [$id, $d['establishment_id'], $d['decision_reference'], $d['valid_from'], $d['valid_to'] ?? null]);
            AuditLogger::log($r, 'access.habilitation_created', 'user', $id, $r->header('X-Access-Motive'), ['habilitation' => $row->id, 'decision' => $d['decision_reference']]);

            return response()->json(['data' => $row], 201);
        });
    }

    public function revokeHabilitation(Request $r, string $id, string $habilitationId)
    {
        return $this->guard(function () use ($r, $id, $habilitationId) {
            $row = DB::selectOne('update iam.legal_habilitations set revoked_at = now() where id = ? and user_id = ? and revoked_at is null returning id', [$habilitationId, $id]);
            if (! $row) {
                return $this->notFound();
            }
            AuditLogger::log($r, 'access.habilitation_revoked', 'user', $id, $r->header('X-Access-Motive'), ['habilitation' => $habilitationId]);

            return response()->noContent();
        });
    }
}
