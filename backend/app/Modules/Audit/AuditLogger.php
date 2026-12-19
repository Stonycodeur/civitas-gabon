<?php

namespace App\Modules\Audit;

use App\Modules\Core\ContextSeal;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;

/**
 * Journal d'audit chaîné (ajout seul). Les entrées sont MISES EN FILE puis écrites APRÈS la fin de la transaction de la requête (flush) :
 * la chaîne verrouille une ligne (audit.chain_head) jusqu'au commit ; une écriture sur une seconde connexion pendant que la transaction principale tient déjà ce verrou
 * (consultations, vérifications d'identité, élimination d'archives, clôture de caisse avec écart…) bloquerait la requête indéfiniment (défaut trouvé par le banc d'essai).
 * Une requête refusée puis annulée est quand même journalisée (écriture après coup, sur une connexion séparée). Jamais de mot de passe, jeton ou code.
 */
class AuditLogger
{
    private static array $queue = [];

    public static function log(Request $r, string $action, ?string $resource = null, ?string $resourceId = null,
        ?string $motive = null, array $details = [], ?string $userId = null, ?string $path = null): void
    {
        $user = $r->user();
        self::$queue[] = ['path' => $path ?? ($user->establishment_path ?? ''), 'user' => $userId ?? ($user->id ?? null), 'action' => $action, 'resource' => $resource, 'resource_id' => $resourceId, 'motive' => $motive,
            'ip' => $r->ip(), 'device' => json_encode(['ua' => substr((string) $r->userAgent(), 0, 200)]), 'cid' => $r->headers->get('X-Request-Id') ?: $r->attributes->get('request_id'),
            'details' => json_encode($details, JSON_UNESCAPED_UNICODE)];
    }

    /** À appeler APRÈS commit/rollback de la requête (intergiciel) et en fin de requête pour les routes sans transaction (terminating). */
    public static function flush(): void
    {
        while (($e = array_shift(self::$queue)) !== null) {
            $done = false;
            for ($try = 1; $try <= 3 && ! $done; $try++) {
                try {
                    DB::connection('audit')->transaction(function ($c) use ($e) {
                        $c->statement("select set_config('app.est_path', ?, true)", [$e['path']]);
                        $c->statement("select set_config('app.ctx_sig', ?, true)", [ContextSeal::sign((string) config('civitas.ctx_secret'), (string) $e['path'], null, false)]);
                        $c->insert('insert into audit.logs(user_id, action, resource, resource_id, motive, ip, device, correlation_id, details) values (?, ?, ?, ?, ?, ?, ?::jsonb, ?, ?::jsonb)',
                            [$e['user'], $e['action'], $e['resource'], $e['resource_id'], $e['motive'], $e['ip'], $e['device'], $e['cid'], $e['details']]);
                    });
                    $done = true;
                } catch (\Throwable $ex) {
                    usleep(50000 * $try);
                }
            }
            if (! $done) {
                error_log('AUDIT NON ÉCRIT (à superviser, S-14) : '.$e['action'].' '.($e['resource'] ?? '').' '.($e['resource_id'] ?? ''));
            }   // jamais silencieux
        }
    }
}
