<?php

namespace App\Modules\Portal\Http;

use App\Modules\Crypto\IntakeCrypto;
use App\Modules\Portal\OtpService;
use App\Modules\Portal\Phone;
use App\Modules\Portal\UssdMenu;
use Illuminate\Database\QueryException;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;

/**
 * Passerelle USSD (opérateur => serveur). ⚠ Format CON/END et signature de la requête à CONFIRMER avec chaque opérateur ; non testé avec un vrai opérateur.
 * Une pré-déclaration est un dépôt, jamais un acte (RG10). Aucune donnée sensible n'est conservée dans la session USSD (menu sans état).
 */
class UssdController extends Controller
{
    private const WORDS = ['RECU' => 'Recu', 'EN_COURS' => 'En cours de traitement', 'COMPLEMENT_DEMANDE' => 'Complement demande', 'VALIDE' => 'Valide',
        'ACTE_ENREGISTRE' => 'Acte enregistre', 'REFUSE' => 'Refuse', 'ANNULE' => 'Annule', 'EXPIRE' => 'Expire'];

    private function reply(string $text, int $status = 200)
    {
        return response($text, $status)->header('Content-Type', 'text/plain; charset=UTF-8');
    }

    public function session(Request $r, IntakeCrypto $intake, OtpService $otp)
    {
        $secret = (string) config('civitas.ussd_secret');
        if ($secret === '' || ! hash_equals(hash_hmac('sha256', $r->getContent(), $secret), (string) $r->header('X-Operator-Signature'))) {
            return $this->reply('END Service indisponible.', 403);
        }
        $d = $r->validate(['session_id' => 'required|string|max:100', 'msisdn' => 'required|string|max:20', 'text' => 'present|nullable|string|max:300']);
        $phone = Phone::normalize($d['msisdn']);
        if (! $phone) {
            return $this->reply('END Numero invalide.');
        }

        $communes = array_values(array_map(fn ($e) => ['id' => (string) $e->r_id, 'name' => (string) $e->r_name], DB::select('select * from portal.public_establishments()')));
        $res = UssdMenu::respond((string) ($d['text'] ?? ''), $communes);

        if ($res['track'] !== null) {
            $t = DB::selectOne('select * from portal.track(?)', [$res['track']]);
            $res['message'] = $t->r_found ? 'Dossier '.$res['track'].': '.(self::WORDS[$t->r_status] ?? $t->r_status).' ('.$t->r_updated_on.')' : 'Dossier introuvable. Verifiez le numero.';
        }
        if ($res['submission'] !== null) {
            if (! Cache::add('ussd:'.hash('sha256', $d['session_id']), 1, 900)) {
                return $this->reply('END Declaration deja recue.');
            }   // l'opérateur peut rejouer la requête finale
            $s = $res['submission'];
            try {
                $row = DB::selectOne("select * from portal.submit_predeclaration(decode(?, 'hex'), ?, 'USSD', ?::date, decode(?, 'base64'), decode(?, 'base64'))", [
                    $otp->phoneHash($phone), $s['establishment_id'], $s['birth_date'],
                    base64_encode($intake->seal(['child' => ['last_name' => $s['child_last_name'], 'first_name' => $s['child_first_name']], 'mother' => ['last_name' => $s['mother_last_name']]])),
                    base64_encode($intake->seal(['phone' => $phone]))]);
                $res['message'] = 'Declaration recue. Dossier: '.$row->r_reference.'. Un SMS de confirmation vous sera envoye.';
            } catch (QueryException $e) {
                Cache::forget('ussd:'.hash('sha256', $d['session_id']));
                $state = $e->errorInfo[0] ?? '';
                if (! in_array($state, ['CV001', 'CV006'], true)) {
                    throw $e;
                }
                $res['message'] = $state === 'CV006' ? "Trop de declarations aujourd'hui. Presentez-vous a la mairie." : 'Declaration impossible ici. Presentez-vous a la mairie.';
            }
        }

        return $this->reply(UssdMenu::wire($res));
    }
}
