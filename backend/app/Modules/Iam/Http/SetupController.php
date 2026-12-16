<?php

namespace App\Modules\Iam\Http;

use App\Modules\Audit\AuditLogger;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;
use Illuminate\Support\Facades\Crypt;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Hash;
use Illuminate\Validation\Rules\Password;
use PragmaRX\Google2FA\Google2FA;

class SetupController extends Controller
{
    public function status()
    {
        return ['initialized' => DB::selectOne('select exists(select 1 from est.installation) as i')->i];
    }

    /** Première configuration : une seule fois, protégée par SETUP_TOKEN (sinon n'importe qui pourrait s'emparer d'une installation vierge). */
    public function firstRun(Request $r, Google2FA $g2fa)
    {
        $expected = (string) config('civitas.setup_token');
        if ($expected === '' || ! hash_equals($expected, (string) $r->header('X-Setup-Token'))) {
            return response()->json(['code' => 'ACCES_REFUSE', 'message' => 'Vous n\'avez pas le droit d\'effectuer cette action.'], 403);
        }
        $d = $r->validate([
            'establishment_code' => ['required', 'regex:/^[a-z][a-z0-9_]{0,62}$/'], 'establishment_name' => 'required|string|max:200',
            'email' => 'required|email|max:200', 'full_name' => 'required|string|max:200',
            'password' => ['required', Password::min(12)->mixedCase()->numbers()->symbols()],
        ]);
        if ($this->status()['initialized']) {
            return response()->json(['code' => 'DEJA_INITIALISE', 'message' => 'Cette installation est déjà configurée.'], 409);
        }
        $secret = $g2fa->generateSecretKey();
        DB::beginTransaction();
        try {
            $userId = DB::selectOne('select est.first_run(?,?,?,?,?) as id', [
                $d['establishment_code'], $d['establishment_name'], $d['email'], $d['full_name'], Hash::make($d['password'])])->id;
            DB::select("select set_config('app.est_path', ?, true)", [$d['establishment_code']]);
            DB::select("select set_config('app.user_id', ?, true)", [$userId]);   // mise à jour de son propre compte : la base l'exige identifié
            DB::update("update iam.users set totp_secret_encrypted = decode(?, 'base64') where id = ?", [base64_encode(Crypt::encryptString($secret)), $userId]);
            DB::commit();
        } catch (\Throwable $e) {
            DB::rollBack();
            throw $e;
        }
        AuditLogger::log($r, 'setup.totp_provisioned', 'user', $userId, null, [], $userId, $d['establishment_code']);

        // Le secret n'est montré qu'UNE fois (à scanner dans l'application d'authentification).
        return response()->json(['user_id' => $userId, 'totp_provisioning_uri' => $g2fa->getQRCodeUrl(config('app.name'), $d['email'], $secret)], 201);
    }
}
