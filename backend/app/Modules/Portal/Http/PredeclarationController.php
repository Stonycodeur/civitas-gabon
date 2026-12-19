<?php

namespace App\Modules\Portal\Http;

use App\Modules\Audit\AuditLogger;
use App\Modules\Civil\BirthSealer;
use App\Modules\Core\MapsDatabaseErrors;
use App\Modules\Crypto\IntakeCrypto;
use App\Modules\Portal\OtpService;
use App\Modules\Portal\Phone;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;
use Illuminate\Support\Facades\DB;

/** Côté AGENT : traitement des pré-déclarations, vérification d'identité des comptes citoyens, notification d'état. Droits imposés par la base. */
class PredeclarationController extends Controller
{
    use MapsDatabaseErrors;

    public function __construct(private IntakeCrypto $intake, private BirthSealer $sealer, private OtpService $otp) {}

    public function index()
    {
        return ['data' => DB::select('select id, reference, channel, status, birth_date, created_at, converted_declaration_id from portal.predeclarations order by created_at desc limit 100')];
    }

    public function content(Request $r, string $id)
    {
        $d = $r->validate(['motive' => 'required|string|max:50']);

        return $this->guard(function () use ($id, $d) {
            $row = DB::selectOne('select * from portal.read_predeclaration(?, ?)', [$id, $d['motive']]);

            return ['data' => ['content' => $this->intake->open($row->r_content), 'contact' => $this->intake->open($row->r_contact)]];
        });
    }

    /** L'agent complète le dossier (identité complète, parents, déclarant) : il est RÉ-CHIFFRÉ avec la clé de l'établissement et devient un brouillon. */
    public function convert(Request $r, string $id)
    {
        $d = $r->validate(BirthSealer::contentRules() + ['zone_level' => 'required|integer|between:1,4']);
        $pd = DB::selectOne('select establishment_id, birth_date from portal.predeclarations where id = ?', [$id]);
        if (! $pd) {
            return $this->notFound();
        }
        [$blob, $sha, $dup] = $this->sealer->seal($pd->establishment_id, $this->sealer->payload($d), (string) $pd->birth_date);

        return $this->guard(function () use ($r, $id, $d, $blob, $sha, $dup) {
            $row = DB::selectOne("select portal.convert_predeclaration(?, ?, decode(?, 'base64'), decode(?, 'hex'), decode(?, 'hex')) as id", [$id, $d['zone_level'], $blob, $sha, $dup]);
            AuditLogger::log($r, 'portal.predeclaration_converted', 'predeclaration', $id, null, ['declaration_id' => $row->id]);

            return response()->json(['data' => ['declaration_id' => $row->id]], 201);
        });
    }

    public function reject(Request $r, string $id)
    {
        $d = $r->validate(['reason' => 'required|string|max:1000']);
        if (! DB::selectOne('select 1 as x from portal.predeclarations where id = ?', [$id])) {
            return $this->notFound();
        }

        return $this->guard(function () use ($r, $id, $d) {
            DB::selectOne("select portal.reject_predeclaration(?, decode(?, 'base64'))", [$id, base64_encode($this->intake->seal(['reason' => $d['reason']]))]);
            AuditLogger::log($r, 'portal.predeclaration_rejected', 'predeclaration', $id);

            return response()->noContent();
        });
    }

    public function lookupAccount(Request $r)
    {
        $d = $r->validate(['phone' => 'required|string|max:25']);
        $phone = Phone::normalize($d['phone']);
        if (! $phone) {
            return response()->json(['code' => 'NUMERO_INVALIDE', 'message' => 'Le numéro de téléphone est invalide.'], 422);
        }
        $a = DB::selectOne("select id, level from portal.accounts where phone_hash = decode(?, 'hex')", [$this->otp->phoneHash($phone)]);

        return $a ? ['data' => $a] : $this->notFound();
    }

    public function verifyIdentity(Request $r, string $id)
    {
        $d = $r->validate(['level' => 'required|integer|in:2,3', 'method' => 'nullable|string|max:40']);

        return $this->guard(function () use ($r, $id, $d) {
            DB::selectOne('select portal.verify_identity(?, ?, ?)', [$id, $d['level'], $d['method'] ?? null]);
            AuditLogger::log($r, 'portal.identity_verified_api', 'citizen_account', $id, null, ['level' => $d['level']]);

            return response()->noContent();
        });
    }

    /** Notification SMS d'un changement d'état au déclarant (RG12) : gabarit fermé, numéro et statut uniquement. */
    public function notify(Request $r)
    {
        $d = $r->validate(['reference' => 'required|string|max:40', 'phone' => 'required|string|max:25']);
        $phone = Phone::normalize($d['phone']);
        if (! $phone) {
            return response()->json(['code' => 'NUMERO_INVALIDE', 'message' => 'Le numéro de téléphone est invalide.'], 422);
        }

        return $this->guard(function () use ($d, $phone) {
            DB::selectOne("select ntf.queue_status_sms(?, decode(?, 'base64'), decode(?, 'hex'))", [strtoupper($d['reference']), base64_encode($this->intake->seal(['phone' => $phone])), $this->otp->phoneHash($phone)]);

            return response()->json(['data' => ['queued' => true]], 202);
        });
    }
}
