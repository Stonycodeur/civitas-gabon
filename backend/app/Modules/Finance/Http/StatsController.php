<?php

namespace App\Modules\Finance\Http;

use App\Modules\Core\MapsDatabaseErrors;
use Illuminate\Http\Request;
use Illuminate\Routing\Controller;
use Illuminate\Support\Facades\DB;

/** Statistiques AGRÉGÉES (groupes de moins de k dossiers supprimés) et supervision multisite de la descendance. Jamais de donnée nominative. */
class StatsController extends Controller
{
    use MapsDatabaseErrors;

    public function births(Request $r)
    {
        $d = $r->validate(['from' => 'required|date_format:Y-m-d', 'to' => 'required|date_format:Y-m-d|after_or_equal:from']);

        return $this->guard(fn () => ['data' => DB::select('select * from stats.births_summary(?, ?)', [$d['from'], $d['to']]), 'min_group_size' => DB::selectOne('select stats.min_k() as k')->k]);
    }

    public function supervision()
    {
        return $this->guard(fn () => ['data' => DB::select('select * from stats.supervision()')]);
    }
}
