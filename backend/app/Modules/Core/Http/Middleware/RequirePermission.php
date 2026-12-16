<?php

namespace App\Modules\Core\Http\Middleware;

use App\Modules\Audit\AuditLogger;
use Closure;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;

/** Vérification CÔTÉ SERVEUR (S-02). Les permissions légales exigent en plus une habilitation (calculé par la base). */
class RequirePermission
{
    public function handle(Request $request, Closure $next, string ...$codes)
    {
        $granted = array_map(fn ($r) => $r->p, DB::select('select p from iam.effective_permissions(?) as p', [$request->user()->id]));
        foreach ($codes as $c) {
            if (! in_array($c, $granted, true)) {
                AuditLogger::log($request, 'authz.denied', $request->path(), null, null, ['permission' => $c]);

                return response()->json(['code' => 'ACCES_REFUSE', 'message' => 'Vous n\'avez pas le droit d\'effectuer cette action.'], 403);
            }
        }

        return $next($request);
    }
}
