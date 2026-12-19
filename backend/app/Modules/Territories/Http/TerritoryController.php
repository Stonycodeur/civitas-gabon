<?php

namespace App\Modules\Territories\Http;

use App\Modules\Audit\AuditLogger;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;
use Illuminate\Support\Facades\DB;

class TerritoryController extends Controller
{
    public function tree()
    {
        return ['data' => DB::select('select id, parent_id, level, code, name, path::text as path, active from geo.territories order by path')];
    }

    /** Import du référentiel OFFICIEL (aucune liste figée dans le code). Les parents doivent précéder leurs enfants. */
    public function import(Request $r)
    {
        $d = $r->validate(['nodes' => 'required|array|min:1|max:5000', 'nodes.*.level' => 'required|in:COUNTRY,PROVINCE,DEPARTEMENT,COMMUNE,ARRONDISSEMENT,QUARTIER_VILLAGE',
            'nodes.*.code' => ['required', 'regex:/^[a-z][a-z0-9_]{0,62}$/'], 'nodes.*.name' => 'required|string|max:200', 'nodes.*.parent_path' => 'nullable|string|max:500']);
        foreach ($d['nodes'] as $n) {
            DB::insert('insert into geo.territories(parent_id, level, code, name) values ((select id from geo.territories where path = ?::ltree), ?, ?, ?)',
                [$n['parent_path'] ?? null, $n['level'], $n['code'], $n['name']]);
        }
        AuditLogger::log($r, 'territories.imported', 'geo.territories', null, null, ['count' => count($d['nodes'])]);

        return response()->json(['imported' => count($d['nodes'])], 201);
    }
}
