<?php

namespace App\Modules\Citizens\Http;

use App\Modules\Audit\AuditLogger;
use App\Modules\Core\MapsDatabaseErrors;
use App\Modules\Crypto\ContentVault;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Str;

/** Dossier citoyen à finalité limitée : recherche exacte par empreinte, motif obligatoire et journalisé ; jamais de liste ni d'export par ce module. */
class CitizenController extends Controller
{
    use MapsDatabaseErrors;

    public function __construct(private ContentVault $vault) {}

    private function nameKey(string $est, string $last, string $first, ?string $birth): string
    {
        return $this->vault->blind($est, "$last|$first|".($birth ?? ''));
    }

    public function store(Request $r)
    {
        $d = $r->validate(['last_name' => 'required|string|max:100', 'first_name' => 'required|string|max:100', 'birth_date' => 'nullable|date_format:Y-m-d', 'national_id' => 'nullable|string|max:50',
            'address' => 'nullable|string|max:300', 'phone' => 'nullable|string|max:30']);
        $est = $r->user()->establishment_id;
        $content = array_diff_key($d, ['birth_date' => 1]);

        return $this->guard(function () use ($r, $d, $est, $content) {
            $row = DB::selectOne("insert into civil.citizens(id, establishment_id, name_hash, national_id_hash, birth_date, content_encrypted, content_sha256) values (?, ?, decode(?, 'hex'), decode(?, 'hex'), ?, decode(?, 'base64'), decode(?, 'hex')) returning id, version",
                [(string) Str::uuid(), $est, $this->nameKey($est, $d['last_name'], $d['first_name'], $d['birth_date'] ?? null),
                    isset($d['national_id']) ? $this->vault->blind($est, $d['national_id']) : null, $d['birth_date'] ?? null, $this->vault->seal($est, $content), ContentVault::sha256($content)]);
            AuditLogger::log($r, 'citizens.created', 'citizen', $row->id);

            return response()->json(['data' => $row], 201);
        });
    }

    /** Recherche exacte : nom + prénom + date de naissance, OU numéro national. Aucun contenu renvoyé : seulement des identifiants. */
    public function search(Request $r)
    {
        $d = $r->validate(['last_name' => 'required_without:national_id|string|max:100', 'first_name' => 'required_without:national_id|string|max:100', 'birth_date' => 'nullable|date_format:Y-m-d',
            'national_id' => 'nullable|string|max:50', 'motive' => 'required|string|max:50']);
        $est = $r->user()->establishment_id;
        $name = isset($d['last_name']) ? $this->nameKey($est, $d['last_name'], $d['first_name'], $d['birth_date'] ?? null) : null;
        $nid = isset($d['national_id']) ? $this->vault->blind($est, $d['national_id']) : null;

        return $this->guard(fn () => ['data' => DB::select("select * from civil.find_citizen(decode(?, 'hex'), decode(?, 'hex'), ?)", [$name, $nid, $d['motive']])]);
    }

    public function content(Request $r, string $id)
    {
        $d = $r->validate(['motive' => 'required|string|max:50']);
        $cur = DB::selectOne('select establishment_id from civil.citizens where id = ?', [$id]);
        if (! $cur) {
            return $this->notFound();
        }

        return $this->guard(fn () => ['data' => $this->vault->open($cur->establishment_id, DB::selectOne('select civil.read_citizen_content(?, ?) as c', [$id, $d['motive']])->c)]);
    }
}
