<?php

namespace App\Modules\Core\Http\Middleware;

use App\Modules\Core\Http\SecurityHeaders;
use Closure;
use Illuminate\Http\Request;

/** En-têtes de sécurité de l'API (cahier 10.8) sur TOUTES les réponses, y compris les erreurs. */
class ApiHeaders
{
    public function handle(Request $request, Closure $next)
    {
        $r = $next($request);
        foreach (SecurityHeaders::api() as $k => $v) {
            $r->headers->set($k, $v);
        }

        return $r;
    }
}
