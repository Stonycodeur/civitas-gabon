<?php
namespace App\Modules\Portal\Http;

use Closure;
use Illuminate\Http\Request;

/** En-têtes de sécurité du portail : aucune page nominative n'est mise en cache (cahier 9.1), CSP stricte (aucun script ni style en ligne). */
class PortalHeaders
{
    public function handle(Request $request, Closure $next)
    {
        $r = $next($request);
        $r->headers->set('Cache-Control', 'no-store, max-age=0'); $r->headers->set('Pragma', 'no-cache');
        $r->headers->set('Content-Security-Policy', "default-src 'self'; img-src 'self' data:; style-src 'self'; script-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'");
        $r->headers->set('X-Frame-Options', 'DENY'); $r->headers->set('X-Content-Type-Options', 'nosniff'); $r->headers->set('Referrer-Policy', 'no-referrer');
        $r->headers->set('Strict-Transport-Security', 'max-age=31536000; includeSubDomains');
        return $r;
    }
}
