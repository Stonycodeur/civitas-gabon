<?php

namespace App\Modules\Documents\Http;

use App\Modules\Audit\AuditLogger;
use App\Modules\Core\MapsDatabaseErrors;
use App\Modules\Crypto\EnvelopeCrypto;
use App\Modules\Crypto\KeyRing;
use App\Modules\Signature\SignatureProvider;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;
use Illuminate\Support\Facades\DB;

/**
 * Contrôleur mince : droits, séparation des tâches, gratuité, non-remplacement de l'acte et signature sont imposés par la base (006_documents.sql).
 * NON FAIT à ce stade : rendu PDF/A, image du QR code, stockage objet chiffré, analyse ClamAV, liens signés (nécessitent les bibliothèques).
 */
class DocumentController extends Controller
{
    use MapsDatabaseErrors;

    private const META = 'id, reference, type_code, act_id, status, created_by, reviewed_by, approved_by, approved_at, issued_by, version, created_at, updated_at';

    private const ACTIONS = ['review' => ['IN_REVIEW', false], 'approve' => ['APPROVED', false], 'reject' => ['REJECTED', true], 'issue' => ['ISSUED', false]];

    public function __construct(private KeyRing $keys) {}

    public function types()
    {
        return ['data' => DB::select('select code, name, requires_act, doc.fee_due(code) as fee_xaf from doc.types where active order by code')];
    }

    public function index()
    {
        return ['data' => DB::select('select '.self::META.' from doc.requests order by created_at desc limit 100')];
    }

    public function store(Request $r)
    {
        $d = $r->validate(['type_code' => 'required|string|max:60', 'act_id' => 'nullable|uuid', 'requester.first_name' => 'required|string|max:100',
            'requester.last_name' => 'required|string|max:100', 'requester.relation' => 'nullable|string|max:50']);
        $est = $r->user()->establishment_id;

        return $this->guard(function () use ($r, $d, $est) {
            [$ver, $dek] = $this->keys->active($est);
            $blob = base64_encode(EnvelopeCrypto::encrypt(EnvelopeCrypto::canonicalJson($d['requester']), 'est:'.$est, $dek, $ver));
            $row = DB::selectOne("insert into doc.requests(establishment_id, type_code, act_id, details_enc) values (?, ?, ?, decode(?, 'base64')) returning id, reference, status",
                [$est, $d['type_code'], $d['act_id'] ?? null, $blob]);
            AuditLogger::log($r, 'doc.request_created', 'doc_request', $row->id, null, ['type' => $d['type_code']]);

            return response()->json(['data' => $row], 201);
        });
    }

    public function transition(Request $r, string $id, string $action)
    {
        [$to, $needsReason] = self::ACTIONS[$action];
        $d = $r->validate(['reason' => ($needsReason ? 'required' : 'nullable').'|string|max:1000']);
        $req = DB::selectOne('select reference, type_code, act_id, establishment_id from doc.requests where id = ?', [$id]);
        if (! $req) {
            return $this->notFound();
        }

        return $this->guard(function () use ($r, $id, $to, $action, $d, $req) {
            $sets = ['status = ?'];
            $b = [$to];
            if (! empty($d['reason'])) {
                [$ver, $dek] = $this->keys->active($req->establishment_id);
                $sets[] = "reason_enc = decode(?, 'base64')";
                $b[] = base64_encode(EnvelopeCrypto::encrypt($d['reason'], 'est:'.$req->establishment_id, $dek, $ver));
            }
            if ($action === 'issue') {   // empreinte du contenu canonique du document (le rendu PDF/A viendra ensuite)
                $act = $req->act_id ? DB::selectOne('select encode(content_sha256, \'hex\') as h, version from civil.birth_acts where id = ?', [$req->act_id]) : null;
                $hash = hash('sha256', EnvelopeCrypto::canonicalJson(['type' => $req->type_code, 'reference' => $req->reference, 'act_sha256' => $act->h ?? null, 'act_version' => $act->version ?? null]));
                $sets[] = "issued_sha256 = decode(?, 'hex')";
                $b[] = $hash;
            }
            $b[] = $id;
            // sql-dynamique-ok: colonnes figées dans le code ($sets) ; les valeurs sont liées (?), jamais concaténées
            $row = DB::selectOne('update doc.requests set '.implode(', ', $sets).' where id = ? returning id, reference, status', $b);
            if (! $row) {
                return $this->notFound();
            }
            AuditLogger::log($r, 'doc.request_'.$action, 'doc_request', $id, null, ['to' => $to]);

            return ['data' => $row];
        });
    }

    public function sign(Request $r, string $issuedId, SignatureProvider $provider)
    {
        $i = DB::selectOne("select encode(content_sha256, 'hex') as h from doc.issued where id = ?", [$issuedId]);
        if (! $i) {
            return $this->notFound();
        }

        return $this->guard(function () use ($r, $issuedId, $i, $provider) {
            $ref = $provider->sign($i->h, $r->user()->id);
            $row = DB::selectOne('select doc.sign(?, ?, ?) as id', [$issuedId, $provider->name(), $ref]);   // droit légal + séparation des tâches : la base décide

            return response()->json(['data' => ['signature_id' => $row->id, 'provider' => $provider->name()]], 201);
        });
    }

    /** PUBLIC (sans connexion) : authenticité d'un document par son code. Aucune donnée personnelle ; limitation de débit. */
    public function verify(string $code)
    {
        $v = DB::selectOne('select * from doc.verify(?)', [$code]);

        return ['data' => ['authentic' => $v->authentic, 'status' => $v->status, 'type' => $v->type_name, 'issued_on' => $v->issued_on, 'establishment' => $v->establishment_name]];
    }
}
