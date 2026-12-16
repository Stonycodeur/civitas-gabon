<?php

namespace App\Modules\Reports\Http;

use App\Modules\Audit\AuditLogger;
use App\Modules\Core\MapsDatabaseErrors;
use App\Modules\Crypto\IntakeCrypto;
use App\Modules\Geo\GeoLink;
use App\Modules\Storage\ObjectStorage;
use Illuminate\Database\QueryException;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;
use Illuminate\Support\Facades\DB;

/**
 * Traitement des signalements citoyens par la mairie. La localisation permet d'aller directement sur place (liens carte) ; l'identité du déclarant n'est JAMAIS affichée
 * (levée uniquement pour une demande judiciaire ou une enquête, par une habilitation dédiée). Les signalements d'abus visant un agent remontent au niveau parent (base).
 */
class ReportController extends Controller
{
    use MapsDatabaseErrors;

    private const ACTIONS = ['acknowledge' => 'ACKNOWLEDGED', 'request_info' => 'INCOMPLETE', 'assign' => 'ASSIGNED', 'start' => 'IN_PROGRESS', 'resolve' => 'RESOLVED', 'close' => 'CLOSED', 'reject' => 'REJECTED'];

    private const COLS = 'id, reference, category, confidential, status, latitude, longitude, accuracy_m, public_note, assigned_to, due_on, version, created_at, submitted_at, updated_at';

    public function __construct(private IntakeCrypto $intake) {}

    private function withLinks(object $row): object
    {
        if ($row->latitude !== null) {
            $row->navigation = ['osm' => GeoLink::osm((float) $row->latitude, (float) $row->longitude), 'directions' => GeoLink::directions((float) $row->latitude, (float) $row->longitude), 'geo' => GeoLink::geoUri((float) $row->latitude, (float) $row->longitude)];
        }

        return $row;
    }

    public function index(Request $r)
    {
        $r->validate(['status' => 'sometimes|in:RECEIVED,INCOMPLETE,ACKNOWLEDGED,ASSIGNED,IN_PROGRESS,RESOLVED,CLOSED,REJECTED', 'category' => 'sometimes|string|max:40']);
        $q = 'select '.self::COLS.' from mun.reports where true';
        $b = [];
        if ($r->filled('status')) {
            $q .= ' and status = ?';
            $b[] = $r->query('status');
        }
        if ($r->filled('category')) {
            $q .= ' and category = ?';
            $b[] = $r->query('category');
        }

        // sql-dynamique-ok: fragments figés choisis par le code ; filtres liés (?) ; limite constante
        return ['data' => array_map(fn ($x) => $this->withLinks($x), DB::select($q.' order by submitted_at desc nulls last limit 100', $b))];
    }

    public function show(string $id)
    {
        $x = DB::selectOne('select '.self::COLS.' from mun.reports where id = ?', [$id]);
        if (! $x) {
            return $this->notFound();
        }

        return ['data' => $this->withLinks($x), 'evidence' => DB::select('select id, mime, size_bytes, captured_at, latitude, longitude, av_status, uploaded_at from mun.report_evidence where report_id = ? order by uploaded_at', [$id]),
            'history' => DB::select('select from_status, to_status, actor, occurred_at from mun.report_history where report_id = ? order by occurred_at, id', [$id])];
    }

    public function read(Request $r, string $id)
    {
        $d = $r->validate(['motive' => 'required|string|max:50']);

        return $this->guard(function () use ($id, $d) {
            $row = DB::selectOne('select * from mun.read_report(?, ?)', [$id, $d['motive']]);

            return ['data' => ['description' => $this->intake->open($row->r_description)['text'], 'location_note' => $row->r_location_note ? $this->intake->open($row->r_location_note)['text'] : null]];
        });
    }

    public function transition(Request $r, string $id, string $action)
    {
        $d = $r->validate(['note' => 'nullable|string|max:300', 'assigned_to' => 'nullable|uuid', 'text' => 'nullable|string|max:5000']);
        $sets = ['status = ?'];
        $b = [self::ACTIONS[$action]];
        if (in_array($action, ['request_info', 'reject'], true)) {
            $sets[] = 'public_note = ?';
            $b[] = $d['note'] ?? null;
        }
        if ($action === 'assign') {
            $sets[] = 'assigned_to = ?';
            $b[] = $d['assigned_to'] ?? null;
        }
        if ($action === 'resolve') {
            $sets[] = "resolution_enc = decode(?, 'base64')";
            $b[] = base64_encode($this->intake->seal(['text' => (string) ($d['text'] ?? '')]));
        }
        $b[] = $id;

        return $this->guard(function () use ($r, $id, $action, $sets, $b) {
            // sql-dynamique-ok: colonnes figées dans le code ($sets) ; les valeurs sont liées (?), jamais concaténées
            $row = DB::selectOne('update mun.reports set '.implode(', ', $sets).' where id = ? returning id, reference, status, version', $b);
            if (! $row) {
                return $this->notFound();
            }
            AuditLogger::log($r, 'mun.report_'.$action, 'report', $id);

            return ['data' => $row];
        });
    }

    /** Téléchargement d'une preuve : motif obligatoire, analyse antivirus exigée par la base, accès journalisé. Jamais de type deviné : celui contrôlé à l'envoi. */
    public function evidence(Request $r, string $id, ObjectStorage $storage)
    {
        $d = $r->validate(['motive' => 'required|string|max:50']);
        try {
            $row = DB::selectOne('select * from mun.request_evidence(?, ?)', [$id, $d['motive']]);
        } catch (QueryException $e) {
            return $this->guard(fn () => throw $e);
        }

        return response()->streamDownload(fn () => print ($storage->get($row->r_storage_key)), 'preuve', ['Content-Type' => $row->r_mime, 'X-Content-Type-Options' => 'nosniff', 'Content-Disposition' => 'attachment; filename="preuve"', 'Cache-Control' => 'no-store']);
    }

    public function nearby(Request $r)
    {
        $d = $r->validate(['lat' => 'required|numeric|between:-5,3', 'lon' => 'required|numeric|between:8,15', 'radius_m' => 'sometimes|integer|between:10,2000', 'days' => 'sometimes|integer|between:1,90']);

        return $this->guard(fn () => ['data' => DB::select('select * from mun.nearby_reports(?, ?, ?, ?)', [$d['lat'], $d['lon'], $d['radius_m'] ?? 100, $d['days'] ?? 14])]);
    }

    public function reveal(Request $r, string $id)
    {
        $d = $r->validate(['motive' => 'required|in:demande_judiciaire,enquete_fraude']);

        return $this->guard(fn () => ['data' => ['contact' => $this->intake->open(DB::selectOne('select mun.reveal_reporter(?, ?) as p', [$id, $d['motive']])->p)['phone']]]);
    }
}
