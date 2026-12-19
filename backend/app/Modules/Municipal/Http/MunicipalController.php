<?php

namespace App\Modules\Municipal\Http;

use App\Modules\Audit\AuditLogger;
use App\Modules\Core\MapsDatabaseErrors;
use App\Modules\Crypto\ContentVault;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;
use Illuminate\Support\Facades\DB;

/** Réclamations (workflow, historique, retards) et courriers entrants/sortants. Règles et séparation des tâches appliquées par la base. */
class MunicipalController extends Controller
{
    use MapsDatabaseErrors;

    private const C_ACTIONS = ['assign' => 'ASSIGNED', 'start' => 'IN_PROGRESS', 'resolve' => 'RESOLVED', 'close' => 'CLOSED', 'reject' => 'REJECTED'];

    private const M_ACTIONS = ['route' => 'ROUTED', 'answer' => 'ANSWERED', 'archive' => 'ARCHIVED'];

    public function __construct(private ContentVault $vault) {}

    public function complaints()
    {
        return ['data' => DB::select('select id, reference, category, status, due_on, assigned_to, version, created_at, updated_at from mun.complaints order by created_at desc limit 100')];
    }

    public function overdue()
    {
        return ['data' => DB::select('select * from mun.overdue_complaints()')];
    }

    public function complaintHistory(string $id)
    {
        return ['data' => DB::select('select from_status, to_status, actor, occurred_at from mun.complaint_history where complaint_id = ? order by occurred_at, id', [$id])];
    }

    public function storeComplaint(Request $r)
    {
        $d = $r->validate(['category' => 'required|in:VOIRIE,ASSAINISSEMENT,ECLAIRAGE,DECHETS,ETAT_CIVIL,AUTRE', 'body' => 'required|string|max:5000']);
        $est = $r->user()->establishment_id;

        return $this->guard(function () use ($r, $d, $est) {
            $row = DB::selectOne("insert into mun.complaints(establishment_id, category, status, body_enc) values (?, ?, 'RECEIVED', decode(?, 'base64')) returning id, reference, due_on", [$est, $d['category'], $this->vault->seal($est, $d['body'])]);
            AuditLogger::log($r, 'mun.complaint_created', 'complaint', $row->id);

            return response()->json(['data' => $row], 201);
        });
    }

    public function complaintAction(Request $r, string $id, string $action)
    {
        $d = $r->validate(['assigned_to' => 'required_if:action,assign|nullable|uuid', 'text' => 'required_if:action,resolve,reject|nullable|string|max:5000']);
        $est = $r->user()->establishment_id;
        $to = self::C_ACTIONS[$action];

        return $this->guard(function () use ($r, $id, $d, $to, $action, $est) {
            $sets = ['status = ?'];
            $b = [$to];
            if ($action === 'assign') {
                $sets[] = 'assigned_to = ?';
                $b[] = $d['assigned_to'] ?? null;
            }
            if (in_array($action, ['resolve', 'reject'], true)) {
                $sets[] = "resolution_enc = decode(?, 'base64')";
                $b[] = $this->vault->seal($est, (string) ($d['text'] ?? ''));
            }
            $b[] = $id;
            // sql-dynamique-ok: colonnes figées dans le code ($sets) ; les valeurs sont liées (?), jamais concaténées
            $row = DB::selectOne('update mun.complaints set '.implode(', ', $sets).' where id = ? returning id, reference, status, version', $b);
            if (! $row) {
                return $this->notFound();
            }
            AuditLogger::log($r, 'mun.complaint_'.$action, 'complaint', $id);

            return ['data' => $row];
        });
    }

    public function mail()
    {
        return ['data' => DB::select('select id, direction, reference, status, routed_to, version, created_at from mun.mail order by created_at desc limit 100')];
    }

    public function storeMail(Request $r)
    {
        $d = $r->validate(['direction' => 'required|in:IN,OUT', 'subject' => 'required|string|max:300', 'correspondent' => 'required|string|max:300']);
        $est = $r->user()->establishment_id;

        return $this->guard(function () use ($r, $d, $est) {
            $row = DB::selectOne("insert into mun.mail(direction, establishment_id, status, subject_enc, correspondent_enc) values (?, ?, 'REGISTERED', decode(?, 'base64'), decode(?, 'base64')) returning id, reference",
                [$d['direction'], $est, $this->vault->seal($est, $d['subject']), $this->vault->seal($est, $d['correspondent'])]);
            AuditLogger::log($r, 'mun.mail_registered', 'mail', $row->id);

            return response()->json(['data' => $row], 201);
        });
    }

    public function mailAction(Request $r, string $id, string $action)
    {
        $d = $r->validate(['routed_to' => 'required_if:action,route|nullable|string|max:100']);

        return $this->guard(function () use ($id, $d, $action) {
            // sql-dynamique-ok: fragment figé conditionnel (action connue) ; valeurs liées (?)
            $row = DB::selectOne('update mun.mail set status = ?'.($action === 'route' ? ', routed_to = ?' : '').' where id = ? returning id, reference, status', array_values(array_filter([self::M_ACTIONS[$action], $action === 'route' ? $d['routed_to'] : null, $id], fn ($x) => $x !== null)));
            if (! $row) {
                return $this->notFound();
            }

            return ['data' => $row];
        });
    }
}
