<?php

namespace App\Modules\Iam\Http;

use App\Modules\Audit\AuditLogger;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;
use Illuminate\Support\Facades\Crypt;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Hash;
use Illuminate\Support\Str;
use Illuminate\Validation\Rules\Password;
use PragmaRX\Google2FA\Google2FA;

class AuthController extends Controller
{
    private const GENERIC = ['code' => 'IDENTIFIANTS_INVALIDES', 'message' => 'Identifiant, mot de passe ou code incorrect, ou compte momentanément bloqué.'];

    private function newTokens(): array
    {
        return [bin2hex(random_bytes(32)), bin2hex(random_bytes(32))];
    }

    private function tokenResponse(string $access, string $refresh, bool $mustChange = false)
    {
        return response()->json(['token_type' => 'Bearer', 'access_token' => $access, 'refresh_token' => $refresh,
            'expires_in' => config('civitas.access_ttl_minutes') * 60, 'must_change_password' => $mustChange]);
    }

    public function login(Request $r, Google2FA $g2fa)
    {
        $d = $r->validate(['email' => 'required|email|max:200', 'password' => 'required|string|max:200',
            'totp' => 'required|digits:6', 'device_id' => 'nullable|uuid']);
        $row = DB::selectOne('select * from iam.find_login(?)', [$d['email']]);

        if (! $row) {   // même coût CPU et même réponse : pas d'énumération des comptes
            Hash::check($d['password'], Hash::make(Str::random(32)));
            AuditLogger::log($r, 'auth.login_failed', 'user', null, null, ['reason' => 'unknown'], null, '');

            return response()->json(self::GENERIC, 401);
        }
        $locked = $row->r_locked_until && now()->lt($row->r_locked_until);
        if ($locked || $row->r_status !== 'ACTIVE') {
            AuditLogger::log($r, 'auth.login_failed', 'user', $row->r_user_id, null, ['reason' => $locked ? 'locked' : 'inactive'], $row->r_user_id, (string) $row->r_establishment_path);

            return response()->json(self::GENERIC, 401);
        }

        $secretRaw = $row->r_totp_secret_encrypted;
        $secret = $secretRaw === null ? null : Crypt::decryptString(is_resource($secretRaw) ? stream_get_contents($secretRaw) : $secretRaw);
        // Double authentification OBLIGATOIRE : sans secret TOTP, aucune session (S-01).
        $ok = Hash::check($d['password'], $row->r_password_hash) && $secret !== null && $g2fa->verifyKey($secret, $d['totp'], 1);
        DB::selectOne('select iam.record_login_attempt(?, ?)', [$row->r_user_id, $ok]);
        if (! $ok) {
            AuditLogger::log($r, 'auth.login_failed', 'user', $row->r_user_id, null, ['reason' => 'credentials'], $row->r_user_id, (string) $row->r_establishment_path);

            return response()->json(self::GENERIC, 401);
        }
        if ($row->r_totp_confirmed_at === null) {
            DB::selectOne('select iam.confirm_totp(?)', [$row->r_user_id]);
        }

        [$access, $refresh] = $this->newTokens();
        DB::selectOne("select iam.start_session(?, ?, decode(?, 'hex'), decode(?, 'hex'), make_interval(mins => ?), make_interval(days => ?)) ", [
            $row->r_user_id, $d['device_id'] ?? null, hash('sha256', $access), hash('sha256', $refresh),
            config('civitas.access_ttl_minutes'), config('civitas.refresh_ttl_days')]);
        AuditLogger::log($r, 'auth.login', 'user', $row->r_user_id, null, ['method' => 'password+totp'], $row->r_user_id, (string) $row->r_establishment_path);

        return $this->tokenResponse($access, $refresh, (bool) $row->r_must_change_password);
    }

    /** Rotation : un jeton de renouvellement ne sert qu'une fois ; sa réutilisation révoque toute la famille. */
    public function refresh(Request $r)
    {
        $d = $r->validate(['refresh_token' => 'required|string|size:64']);
        [$access, $refresh] = $this->newTokens();
        $res = DB::selectOne("select * from iam.rotate_refresh_token(decode(?, 'hex'), decode(?, 'hex'), decode(?, 'hex'), make_interval(mins => ?), make_interval(days => ?))", [
            hash('sha256', $d['refresh_token']), hash('sha256', $refresh), hash('sha256', $access),
            config('civitas.access_ttl_minutes'), config('civitas.refresh_ttl_days')]);
        if ($res->r_status !== 'OK') {
            return response()->json(['code' => 'SESSION_INVALIDE', 'message' => 'Votre session a expirée. Veuillez vous reconnecter.'], 401);
        }

        return $this->tokenResponse($access, $refresh);
    }

    public function logout(Request $r)
    {
        DB::selectOne('select iam.end_session(?)', [$r->user()->family_id]);
        AuditLogger::log($r, 'auth.logout', 'user', $r->user()->id);

        return response()->noContent();
    }

    public function me(Request $r)
    {
        $u = DB::selectOne('select id, email, full_name, establishment_id, status from iam.users where id = ?', [$r->user()->id]);
        $perms = array_map(fn ($x) => $x->p, DB::select('select p from iam.effective_permissions(?) as p', [$r->user()->id]));

        return ['user' => $u, 'permissions' => $perms];
    }

    public function changePassword(Request $r)
    {
        $d = $r->validate(['current_password' => 'required|string', 'new_password' => ['required', 'different:current_password',
            Password::min(12)->mixedCase()->numbers()->symbols()]]);   // pas de test « uncompromised » : il appelle un service externe (souveraineté)
        $hash = DB::selectOne('select password_hash from iam.users where id = ?', [$r->user()->id])->password_hash;
        if (! Hash::check($d['current_password'], $hash)) {
            return response()->json(['code' => 'MOT_DE_PASSE_INCORRECT', 'message' => 'Le mot de passe actuel est incorrect.'], 422);
        }
        DB::update('update iam.users set password_hash = ?, must_change_password = false, password_changed_at = now() where id = ?',
            [Hash::make($d['new_password']), $r->user()->id]);
        AuditLogger::log($r, 'auth.password_changed', 'user', $r->user()->id);

        return response()->noContent();
    }
}
