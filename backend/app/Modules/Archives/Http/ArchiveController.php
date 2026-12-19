<?php

namespace App\Modules\Archives\Http;

use App\Modules\Audit\AuditLogger;
use App\Modules\Core\MapsDatabaseErrors;
use App\Modules\Crypto\ContentVault;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;
use Illuminate\Support\Facades\DB;

/**
 * Archives numérisées : MÉTADONNÉES, antivirus, consultation motivée, élimination encadrée, suggestions OCR validées par un humain.
 * ⚠ NON FAIT : stockage objet chiffré (MinIO/S3), service ClamAV, liens signés à courte durée, génération PDF/A : ce contrôleur ne manipule que la base.
 */
class ArchiveController extends Controller
{
    use MapsDatabaseErrors;

    public function __construct(private ContentVault $vault) {}

    public function index(Request $r)
    {
        return ['data' => DB::select('select id, register_kind, register_year, title, mime, page_count, av_status, version, retention_until, uploaded_at, eliminated_at from arch.documents order by uploaded_at desc limit 100')];
    }

    public function store(Request $r)
    {
        $d = $r->validate(['register_kind' => 'required|in:BIRTH,MARRIAGE,DEATH,RECOGNITION,OTHER', 'register_year' => 'required|integer|between:1800,2200', 'title' => 'required|string|max:200',
            'storage_key' => ['required', 'regex:/^[a-z0-9\/_-]{10,200}$/'], 'file_sha256' => 'required|regex:/^[0-9a-f]{64}$/', 'size_bytes' => 'required|integer|min:1',
            'mime' => 'required|in:application/pdf,image/png,image/jpeg,image/tiff', 'page_count' => 'nullable|integer|min:1']);

        return $this->guard(function () use ($r, $d) {
            $row = DB::selectOne("insert into arch.documents(establishment_id, register_kind, register_year, title, storage_key, file_sha256, size_bytes, mime, page_count) values (?, ?, ?, ?, ?, decode(?, 'hex'), ?, ?, ?) returning id, av_status, retention_until",
                [$r->user()->establishment_id, $d['register_kind'], $d['register_year'], $d['title'], $d['storage_key'], $d['file_sha256'], $d['size_bytes'], $d['mime'], $d['page_count'] ?? null]);
            AuditLogger::log($r, 'arch.document_added', 'archive', $row->id);

            return response()->json(['data' => $row], 201);   // statut PENDING : aucun téléchargement tant que l'antivirus n'a pas conclu
        });
    }

    public function avResult(Request $r, string $id)
    {
        $d = $r->validate(['result' => 'required|in:CLEAN,INFECTED']);

        return $this->guard(function () use ($id, $d) {
            DB::selectOne('select arch.set_av_result(?, ?)', [$id, $d['result']]);

            return response()->noContent();
        });
    }

    public function download(Request $r, string $id)
    {
        $d = $r->validate(['motive' => 'required|string|max:50']);

        return $this->guard(fn () => ['data' => ['storage_key' => DB::selectOne('select arch.request_download(?, ?) as k', [$id, $d['motive']])->k, 'signed_url' => null]]);   // lien signé : non implémenté
    }

    public function eliminate(Request $r, string $id)
    {
        return $this->guard(function () use ($r, $id) {
            $key = DB::selectOne('select arch.eliminate(?) as k', [$id])->k;
            AuditLogger::log($r, 'arch.eliminated_api', 'archive', $id);

            return ['data' => ['storage_key_to_delete' => $key]];
        });
    }

    public function addSuggestion(Request $r, string $id)
    {
        $d = $r->validate(['page' => 'required|integer|min:1', 'text' => 'required|string|max:5000', 'proposed_act_number' => 'nullable|string|max:60', 'confidence' => 'nullable|numeric|between:0,1']);

        return $this->guard(function () use ($r, $id, $d) {
            $row = DB::selectOne("select arch.add_suggestion(?, ?, decode(?, 'base64'), ?, ?) as id", [$id, $d['page'], $this->vault->seal($r->user()->establishment_id, $d['text']), $d['proposed_act_number'] ?? null, $d['confidence'] ?? null]);

            return response()->json(['data' => ['suggestion_id' => $row->id]], 201);
        });
    }

    /** L'OCR ne SUGGÈRE jamais : seule la décision d'un humain crée une entrée d'index ; aucun acte n'est touché. */
    public function reviewSuggestion(Request $r, string $id)
    {
        $d = $r->validate(['accept' => 'required|boolean']);

        return $this->guard(function () use ($id, $d) {
            DB::selectOne('select arch.review_suggestion(?, ?)', [$id, $d['accept']]);

            return response()->noContent();
        });
    }
}
