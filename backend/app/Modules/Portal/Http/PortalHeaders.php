<?php

namespace App\Modules\Portal\Http;

use App\Modules\Core\Http\SecurityHeaders;
use Closure;
use Illuminate\Http\Request;

/** En-têtes de sécurité du portail : aucune page nominative n'est mise en cache (cahier 9.1), CSP stricte (aucun script ni style en ligne). */
class PortalHeaders
{
    public function handle(Request $request, Closure $next)
    {
        $r = $next($request);
        foreach (SecurityHeaders::portal() as $k => $v) {
            $r->headers->set($k, $v);
        }

        return $r;
    }
}
