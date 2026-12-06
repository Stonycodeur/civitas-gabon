<?php
namespace App\Modules\Audit;

use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;

/** Journal d'audit chaîné (ajout seul). Aucune donnée personnelle superflue : jamais de mot de passe, jeton ou code. */
class AuditLogger
{
    public static function log(Request $r, string $action, ?string $resource = null, ?string $resourceId = null,
                               ?string $motive = null, array $details = [], ?string $userId = null, ?string $path = null): void
    {
        $user = $r->user();
        DB::connection('audit')->transaction(function ($c) use ($r, $action, $resource, $resourceId, $motive, $details, $user, $userId, $path) {
            $c->statement("select set_config('app.est_path', ?, true)", [$path ?? ($user->establishment_path ?? '')]);
            $c->insert('insert into audit.logs(user_id, action, resource, resource_id, motive, ip, device, correlation_id, details)
                        values (?, ?, ?, ?, ?, ?, ?::jsonb, ?, ?::jsonb)', [
                $userId ?? ($user->id ?? null), $action, $resource, $resourceId, $motive, $r->ip(),
                json_encode(['ua' => substr((string) $r->userAgent(), 0, 200)]),
                $r->headers->get('X-Request-Id') ?: $r->attributes->get('request_id'),
                json_encode($details, JSON_UNESCAPED_UNICODE),
            ]);
        });
    }
}
