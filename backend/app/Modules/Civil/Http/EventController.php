<?php

namespace App\Modules\Civil\Http;

use App\Modules\Audit\AuditLogger;
use App\Modules\Core\MapsDatabaseErrors;
use App\Modules\Crypto\ContentVault;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Str;

/** Mariages, décès, reconnaissances : mêmes règles que la naissance, appliquées par la base (droits, habilitation légale, séparation des tâches, règles juridiques versionnées). */
class EventController extends Controller
{
    use MapsDatabaseErrors;

    public const KINDS = ['marriages' => 'MARRIAGE', 'deaths' => 'DEATH', 'recognitions' => 'RECOGNITION'];

    private const META = 'id, kind, reference, establishment_id, status, event_date, deadline_due, late, created_by, reviewed_by, approved_by, registered_by, registered_at, version, created_at, updated_at';

    private const ACTIONS = ['submit' => ['SUBMITTED', false], 'review' => ['UNDER_REVIEW', false], 'request_info' => ['INCOMPLETE', true], 'approve' => ['APPROVED', false],
        'reject' => ['REJECTED', true], 'register' => ['REGISTERED', false], 'cancel' => ['CANCELLED', true]];

    public function __construct(private ContentVault $vault) {}

    private function rules(string $kind): array
    {
        $p = ['first_name' => 'required|string|max:100', 'last_name' => 'required|string|max:100'];
        $person = fn (string $k) => [$k.'.first_name' => $p['first_name'], $k.'.last_name' => $p['last_name'], $k.'.id_number' => 'nullable|string|max:50'];

        return match ($kind) {
            'MARRIAGE' => $person('spouse_a') + $person('spouse_b') + ['witnesses' => 'nullable|array|max:4', 'witnesses.*.first_name' => $p['first_name'], 'witnesses.*.last_name' => $p['last_name'],
                'party_a_birth_date' => 'required|date_format:Y-m-d', 'party_b_birth_date' => 'required|date_format:Y-m-d'],
            'DEATH' => $person('deceased') + ['deceased.sex' => 'required|in:M,F', 'declarant.first_name' => $p['first_name'], 'declarant.last_name' => $p['last_name'], 'declarant.relation' => 'required|string|max:50', 'place' => 'required|string|max:200'],
            default => $person('child') + $person('parent') + ['judgment_reference' => 'nullable|string|max:200'],
        };
    }

    private function kind(string $segment): ?string
    {
        return self::KINDS[$segment] ?? null;
    }

    public function index(Request $r, string $segment)
    {
        $k = $this->kind($segment);
        if (! $k) {
            return $this->notFound();
        }

        return ['data' => DB::select('select '.self::META.' from civil.events where kind = ? order by created_at desc limit 100', [$k])];
    }

    public function store(Request $r, string $segment)
    {
        $k = $this->kind($segment);
        if (! $k) {
            return $this->notFound();
        }
        $d = $r->validate($this->rules($k) + ['event_date' => 'required|date_format:Y-m-d', 'submit' => 'sometimes|boolean']);
        $est = $r->user()->establishment_id;
        $content = array_diff_key($d, ['event_date' => 1, 'submit' => 1, 'party_a_birth_date' => 1, 'party_b_birth_date' => 1]);

        return $this->guard(function () use ($r, $d, $k, $est, $content) {
            $row = DB::selectOne("insert into civil.events(id, kind, establishment_id, status, event_date, party_a_birth_date, party_b_birth_date, content_encrypted, content_sha256)
                values (?, ?, ?, ?, ?, ?, ?, decode(?, 'base64'), decode(?, 'hex')) returning id, reference, status, late, deadline_due",
                [(string) Str::uuid(), $k, $est, ($d['submit'] ?? false) ? 'SUBMITTED' : 'DRAFT', $d['event_date'], $d['party_a_birth_date'] ?? null, $d['party_b_birth_date'] ?? null,
                    $this->vault->seal($est, $content), ContentVault::sha256($content)]);
            AuditLogger::log($r, 'civil.event_created', 'event', $row->id, null, ['kind' => $k]);

            return response()->json(['data' => $row], 201);
        });
    }

    public function transition(Request $r, string $segment, string $id, string $action)
    {
        [$to, $needsReason] = self::ACTIONS[$action];
        $d = $r->validate(['reason' => ($needsReason ? 'required' : 'nullable').'|string|max:1000']);
        $cur = DB::selectOne('select establishment_id from civil.events where id = ?', [$id]);
        if (! $cur) {
            return $this->notFound();
        }

        return $this->guard(function () use ($r, $id, $to, $action, $d, $cur) {
            $sql = 'update civil.events set status = ?'.(! empty($d['reason']) ? ", status_reason_enc = decode(?, 'base64')" : '').' where id = ? returning id, reference, status, version';
            $b = [$to];
            if (! empty($d['reason'])) {
                $b[] = $this->vault->seal($cur->establishment_id, $d['reason']);
            } $b[] = $id;
            // sql-dynamique-ok: fragment figé conditionnel ; la raison est liée (?), jamais concaténée
            $row = DB::selectOne($sql, $b);
            AuditLogger::log($r, 'civil.event_'.$action, 'event', $id, null, ['to' => $to]);

            return ['data' => $row];
        });
    }

    public function timeline(string $segment, string $id)
    {
        return ['data' => DB::select('select from_status, to_status, actor, occurred_at from civil.event_history where event_id = ? order by occurred_at, id', [$id])];
    }

    public function content(Request $r, string $segment, string $id)
    {
        $d = $r->validate(['motive' => 'required|string|max:50']);
        $cur = DB::selectOne('select establishment_id from civil.events where id = ?', [$id]);
        if (! $cur) {
            return $this->notFound();
        }

        return $this->guard(fn () => ['data' => $this->vault->open($cur->establishment_id, DB::selectOne('select civil.read_event_content(?, ?) as c', [$id, $d['motive']])->c)]);
    }

    public function requestRectification(Request $r)
    {
        $d = $r->validate(['act_id' => 'required|uuid', 'reason' => 'required|string|max:1000', 'content' => 'required|array']);
        $act = DB::selectOne('select establishment_id from civil.event_acts where id = ?', [$d['act_id']]);
        if (! $act) {
            return $this->notFound();
        }

        return $this->guard(function () use ($r, $d, $act) {
            $row = DB::selectOne("insert into civil.event_rectifications(act_id, establishment_id, reason_enc, new_content_encrypted, new_content_sha256) values (?, ?, decode(?, 'base64'), decode(?, 'base64'), decode(?, 'hex')) returning id, status",
                [$d['act_id'], $act->establishment_id, $this->vault->seal($act->establishment_id, $d['reason']), $this->vault->seal($act->establishment_id, $d['content']), ContentVault::sha256($d['content'])]);
            AuditLogger::log($r, 'civil.event_rectification_requested', 'event_rectification', $row->id);

            return response()->json(['data' => $row], 201);
        });
    }

    public function decideRectification(Request $r, string $id)
    {
        $d = $r->validate(['decision' => 'required|in:approve,reject', 'decision_reference' => 'required|string|max:200']);

        return $this->guard(function () use ($r, $id, $d) {
            $row = DB::selectOne('update civil.event_rectifications set status = ?, decision_reference = ? where id = ? returning id, status, new_act_id', [$d['decision'] === 'approve' ? 'APPROVED' : 'REJECTED', $d['decision_reference'], $id]);
            if (! $row) {
                return $this->notFound();
            }
            AuditLogger::log($r, 'civil.event_rectification_'.$d['decision'], 'event_rectification', $id, null, ['reference' => $d['decision_reference']]);

            return ['data' => $row];
        });
    }

    /** Mention marginale : annotation en marge ; l'acte n'est jamais modifié. */
    public function addMention(Request $r)
    {
        $d = $r->validate(['act_kind' => 'required|in:BIRTH,MARRIAGE,DEATH,RECOGNITION', 'act_id' => 'required|uuid', 'text' => 'required|string|max:1000', 'decision_reference' => 'required|string|max:300']);
        $est = $r->user()->establishment_id;

        return $this->guard(function () use ($d, $est) {
            $row = DB::selectOne("select civil.add_mention(?, ?, decode(?, 'base64'), ?) as id", [$d['act_kind'], $d['act_id'], $this->vault->seal($est, $d['text']), $d['decision_reference']]);

            return response()->json(['data' => ['mention_id' => $row->id]], 201);
        });
    }
}
