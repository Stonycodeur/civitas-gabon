<?php
namespace App\Modules\Civil\Http;

use App\Modules\Audit\AuditLogger;
use App\Modules\Crypto\EnvelopeCrypto;
use App\Modules\Crypto\KeyRing;
use Illuminate\Database\QueryException;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Str;

/**
 * Contrôleur volontairement MINCE : droits, machine à états, séparation des tâches, délais légaux et numérotation sont imposés par la base
 * (déclencheurs de 005_civil.sql). Le contenu nominatif est chiffré ici (AES-256-GCM par enveloppe) avant d'atteindre la base.
 */
class BirthController extends Controller
{
    private const META = 'id, reference, establishment_id, status, channel, zone_level, birth_date, declared_on, deadline_due, late, created_by, reviewed_by, approved_by, approved_at, registered_by, registered_at, version, created_at, updated_at';
    // action => [état cible, motif obligatoire]
    public const ACTIONS = ['submit' => ['SUBMITTED', false], 'review' => ['UNDER_REVIEW', false], 'request_info' => ['INCOMPLETE', true],
        'approve' => ['APPROVED', false], 'reject' => ['REJECTED', true], 'register' => ['REGISTERED', false], 'cancel' => ['CANCELLED', true]];

    public function __construct(private KeyRing $keys) {}

    private function contentRules(): array
    {
        return ['child.first_name' => 'required|string|max:100', 'child.last_name' => 'required|string|max:100', 'child.sex' => 'required|in:M,F',
            'child.birth_place' => 'required|string|max:200', 'mother.first_name' => 'required|string|max:100', 'mother.last_name' => 'required|string|max:100',
            'mother.id_number' => 'nullable|string|max:50', 'father' => 'nullable|array', 'father.first_name' => 'required_with:father|string|max:100',
            'father.last_name' => 'required_with:father|string|max:100', 'declarant.first_name' => 'required|string|max:100', 'declarant.last_name' => 'required|string|max:100',
            'declarant.relation' => 'required|string|max:50', 'declarant.phone' => 'nullable|string|max:30', 'witnesses' => 'nullable|array|max:4',
            'witnesses.*.first_name' => 'required|string|max:100', 'witnesses.*.last_name' => 'required|string|max:100'];
    }
    private function payload(array $d): array { return array_intersect_key($d, array_flip(['child', 'mother', 'father', 'declarant', 'witnesses'])); }

    /** @return array{0:string,1:string,2:string} [blob en base64, empreinte hex, index aveugle hex] */
    private function seal(string $est, array $content, string $birthDate): array
    {
        [$ver, $dek] = $this->keys->active($est);
        $json = EnvelopeCrypto::canonicalJson($content);
        $secret = base64_decode((string) config('civitas.blind_index_key'), true) ?: '';
        $dup = EnvelopeCrypto::blindIndex($content['child']['last_name'].'|'.$content['child']['first_name'].'|'.$birthDate.'|'.$content['mother']['last_name'], $est, $secret);
        return [base64_encode(EnvelopeCrypto::encrypt($json, 'est:'.$est, $dek, $ver)), hash('sha256', $json), bin2hex($dup)];
    }
    private function sealText(string $est, string $text): string
    {
        [$ver, $dek] = $this->keys->active($est);
        return base64_encode(EnvelopeCrypto::encrypt($text, 'est:'.$est, $dek, $ver));
    }
    private function open(string $est, $blob): array
    {
        $raw = is_resource($blob) ? stream_get_contents($blob) : $blob;
        return json_decode(EnvelopeCrypto::decrypt($raw, 'est:'.$est, fn (int $v) => $this->keys->forVersion($est, $v)), true, 512, JSON_THROW_ON_ERROR);
    }

    /** Traduit les erreurs de la base (codes CV00x, messages en français déjà adaptés au citoyen) en réponses HTTP. */
    private function guard(callable $f)
    {
        try { return $f(); } catch (QueryException $e) {
            $state = $e->errorInfo[0] ?? ''; $msg = preg_match('/ERROR:\s+(.+?)(\n|$)/', $e->errorInfo[2] ?? '', $m) ? $m[1] : 'Opération impossible.';
            $map = ['CV001' => [422, 'ETAT_INVALIDE'], 'CV002' => [403, 'ACCES_REFUSE'], 'CV003' => [403, 'SEPARATION_DES_TACHES'],
                'CV004' => [422, 'INFORMATION_REQUISE'], 'CV005' => [409, 'DOSSIER_CLOS'], '23514' => [422, 'DONNEES_INVALIDES']];
            if (isset($map[$state])) return response()->json(['code' => $map[$state][1], 'message' => $msg], $map[$state][0]);
            if ($state === '42501' && ! str_contains($msg, 'permission denied')) return response()->json(['code' => 'INTROUVABLE', 'message' => 'Élément introuvable.'], 404);
            throw $e;   // erreur inattendue (y compris « permission denied » = bug) : jamais masquée
        }
    }
    private function notFound() { return response()->json(['code' => 'INTROUVABLE', 'message' => 'Élément introuvable.'], 404); }

    public function index(Request $r)
    {
        $r->validate(['status' => 'sometimes|in:DRAFT,SUBMITTED,UNDER_REVIEW,INCOMPLETE,APPROVED,REJECTED,REGISTERED,CANCELLED', 'late' => 'sometimes|boolean', 'per_page' => 'sometimes|integer|between:1,100']);
        $q = 'select '.self::META.' from civil.birth_declarations where true'; $b = [];
        if ($r->filled('status')) { $q .= ' and status = ?'; $b[] = $r->query('status'); }
        if ($r->has('late')) { $q .= ' and late = ?'; $b[] = $r->boolean('late'); }
        return ['data' => DB::select($q.' order by created_at desc limit '.(int) $r->query('per_page', 50), $b)];
    }

    public function show(string $id)
    {
        $d = DB::selectOne('select '.self::META.' from civil.birth_declarations where id = ?', [$id]);
        return $d ? ['data' => $d] : $this->notFound();
    }

    public function store(Request $r)
    {
        $d = $r->validate($this->contentRules() + ['birth_date' => 'required|date_format:Y-m-d|before_or_equal:today', 'declared_on' => 'nullable|date_format:Y-m-d|before_or_equal:today',
            'channel' => 'required|in:WEB,MOBILE,USSD,SMS,KIOSK,RELAY_AGENT,COUNTER', 'zone_level' => 'required|integer|between:1,4', 'submit' => 'sometimes|boolean']);
        $est = $r->user()->establishment_id; $id = (string) Str::uuid();
        [$blob, $sha, $dup] = $this->seal($est, $this->payload($d), $d['birth_date']);
        return $this->guard(function () use ($r, $d, $est, $id, $blob, $sha, $dup) {
            $row = DB::selectOne("insert into civil.birth_declarations(id, establishment_id, status, channel, zone_level, birth_date, declared_on, content_encrypted, content_sha256, dup_hash)
                values (?, ?, ?, ?, ?, ?, coalesce(?::date, current_date), decode(?, 'base64'), decode(?, 'hex'), decode(?, 'hex')) returning id, reference, status, late, deadline_due",
                [$id, $est, ($d['submit'] ?? false) ? 'SUBMITTED' : 'DRAFT', $d['channel'], $d['zone_level'], $d['birth_date'], $d['declared_on'] ?? null, $blob, $sha, $dup]);
            AuditLogger::log($r, 'civil.birth_created', 'birth_declaration', $row->id);
            // Une pré-déclaration n'est JAMAIS un acte (RG3/RG10) : le numéro de dossier + l'état en témoignent.
            return response()->json(['data' => $row], 201);
        });
    }

    public function update(Request $r, string $id)
    {
        $d = $r->validate($this->contentRules() + ['birth_date' => 'required|date_format:Y-m-d|before_or_equal:today']);
        $cur = DB::selectOne('select establishment_id from civil.birth_declarations where id = ?', [$id]);
        if (! $cur) return $this->notFound();
        [$blob, $sha, $dup] = $this->seal($cur->establishment_id, $this->payload($d), $d['birth_date']);
        return $this->guard(function () use ($r, $id, $d, $blob, $sha, $dup) {
            $row = DB::selectOne("update civil.birth_declarations set content_encrypted = decode(?, 'base64'), content_sha256 = decode(?, 'hex'), dup_hash = decode(?, 'hex'), birth_date = ?
                where id = ? returning id, version, late, deadline_due", [$blob, $sha, $dup, $d['birth_date'], $id]);
            if (! $row) return $this->notFound();
            AuditLogger::log($r, 'civil.birth_updated', 'birth_declaration', $id);
            return ['data' => $row];
        });
    }

    public function transition(Request $r, string $id, string $action)
    {
        [$to, $needsReason] = self::ACTIONS[$action];
        $d = $r->validate(['reason' => ($needsReason ? 'required' : 'nullable').'|string|max:1000']);
        $cur = DB::selectOne('select establishment_id from civil.birth_declarations where id = ?', [$id]);
        if (! $cur) return $this->notFound();
        return $this->guard(function () use ($r, $id, $to, $action, $d, $cur) {
            $sql = 'update civil.birth_declarations set status = ?'.(! empty($d['reason']) ? ", status_reason_enc = decode(?, 'base64')" : '').' where id = ? returning id, reference, status, version';
            $b = [$to]; if (! empty($d['reason'])) $b[] = $this->sealText($cur->establishment_id, $d['reason']); $b[] = $id;
            $row = DB::selectOne($sql, $b);
            if (! $row) return $this->notFound();
            AuditLogger::log($r, 'civil.birth_'.$action, 'birth_declaration', $id, null, ['to' => $to]);
            return ['data' => $row];
        });
    }

    public function timeline(string $id)
    {
        if (! DB::selectOne('select 1 as x from civil.birth_declarations where id = ?', [$id])) return $this->notFound();
        return ['data' => DB::select('select from_status, to_status, actor, occurred_at from civil.birth_events where declaration_id = ? order by occurred_at, id', [$id])];
    }

    /** Lecture du contenu nominatif : motif obligatoire (liste fermée) et journalisation par la base (RG7). */
    public function content(Request $r, string $id)
    {
        $d = $r->validate(['motive' => 'required|string|max:50']);
        $cur = DB::selectOne('select establishment_id from civil.birth_declarations where id = ?', [$id]);
        if (! $cur) return $this->notFound();
        return $this->guard(fn () => ['data' => $this->open($cur->establishment_id, DB::selectOne('select civil.read_birth_content(?, ?) as c', [$id, $d['motive']])->c)]);
    }

    public function actContent(Request $r, string $id)
    {
        $d = $r->validate(['motive' => 'required|string|max:50']);
        $cur = DB::selectOne('select establishment_id from civil.birth_acts where id = ?', [$id]);
        if (! $cur) return $this->notFound();
        return $this->guard(fn () => ['data' => $this->open($cur->establishment_id, DB::selectOne('select civil.read_act_content(?, ?) as c', [$id, $d['motive']])->c)]);
    }

    public function requestRectification(Request $r)
    {
        $d = $r->validate($this->contentRules() + ['act_id' => 'required|uuid', 'reason' => 'required|string|max:1000', 'birth_date' => 'required|date_format:Y-m-d']);
        $act = DB::selectOne('select establishment_id from civil.birth_acts where id = ?', [$d['act_id']]);
        if (! $act) return $this->notFound();
        [$blob, $sha] = $this->seal($act->establishment_id, $this->payload($d), $d['birth_date']);
        return $this->guard(function () use ($r, $d, $act, $blob, $sha) {
            $row = DB::selectOne("insert into civil.rectifications(act_id, establishment_id, reason_enc, new_content_encrypted, new_content_sha256)
                values (?, ?, decode(?, 'base64'), decode(?, 'base64'), decode(?, 'hex')) returning id, status", [$d['act_id'], $act->establishment_id, $this->sealText($act->establishment_id, $d['reason']), $blob, $sha]);
            AuditLogger::log($r, 'civil.rectification_requested', 'rectification', $row->id);
            return response()->json(['data' => $row], 201);
        });
    }

    public function decideRectification(Request $r, string $id)
    {
        $d = $r->validate(['decision' => 'required|in:approve,reject', 'decision_reference' => 'required|string|max:200']);
        return $this->guard(function () use ($r, $id, $d) {
            $row = DB::selectOne('update civil.rectifications set status = ?, decision_reference = ? where id = ? returning id, status, new_act_id',
                [$d['decision'] === 'approve' ? 'APPROVED' : 'REJECTED', $d['decision_reference'], $id]);
            if (! $row) return $this->notFound();
            AuditLogger::log($r, 'civil.rectification_'.$d['decision'], 'rectification', $id, null, ['reference' => $d['decision_reference']]);
            return ['data' => $row];
        });
    }
}
