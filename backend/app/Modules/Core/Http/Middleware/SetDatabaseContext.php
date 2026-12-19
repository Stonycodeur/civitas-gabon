<?php

namespace App\Modules\Core\Http\Middleware;

use App\Modules\Audit\AuditLogger;
use App\Modules\Core\ContextSeal;
use Closure;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;

/**
 * UNIQUE point où le contexte RLS est positionné (jamais dans le code métier). Une transaction par requête ;
 * set_config(..., true) = local à la transaction. Sans utilisateur authentifié : 401, aucune requête métier.
 */
class SetDatabaseContext
{
    public function handle(Request $request, Closure $next)
    {
        $user = $request->user();
        if (! $user) {
            return response()->json(['code' => 'NON_AUTHENTIFIE', 'message' => 'Veuillez vous connecter.'], 401);
        }
        if ($user->must_change_password && $request->route()?->getName() !== 'auth.password') {
            return response()->json(['code' => 'CHANGEMENT_MOT_DE_PASSE_REQUIS', 'message' => 'Vous devez d\'abord choisir un nouveau mot de passe.'], 403);
        }

        DB::beginTransaction();
        try {
            DB::select("select set_config('app.est_path', ?, true)", [$user->establishment_path]);
            DB::select("select set_config('app.user_id', ?, true)", [$user->id]);   // utilisé par les déclencheurs (droits, séparation des tâches)
            $seal = fn (bool $nominative) => DB::select("select set_config('app.ctx_sig', ?, true)", [ContextSeal::sign((string) config('civitas.ctx_secret'), (string) $user->establishment_path, (string) $user->id, $nominative)]);
            $seal(false);   // contexte scellé : sans cette signature, la base ne reconnaît ni l'établissement ni l'utilisateur

            // Accès nominatif transversal : permission explicite + motif d'une liste fermée + journalisation.
            if ($motive = $request->header('X-Access-Motive')) {
                if (! in_array($motive, config('civitas.access_motives'), true)) {
                    DB::rollBack();

                    return response()->json(['code' => 'MOTIF_INVALIDE', 'message' => 'Le motif d\'accès indiqué n\'est pas reconnu.'], 422);
                }
                $allowed = DB::selectOne("select count(*) c from iam.effective_permissions(?) p where p = 'access.nominative.cross'", [$user->id])->c > 0;
                if (! $allowed) {
                    DB::rollBack();
                    AuditLogger::log($request, 'authz.denied', 'nominative_scope', null, $motive);

                    return response()->json(['code' => 'ACCES_REFUSE', 'message' => 'Vous n\'avez pas le droit d\'effectuer cette action.'], 403);
                }
                DB::select("select set_config('app.nominative_scope', 'descendants', true)");
                $seal(true);   // la portée nominative fait partie du sceau : on resigne
                AuditLogger::log($request, 'access.nominative_cross', $request->path(), null, $motive);
            }

            $response = $next($request);
            $response->getStatusCode() >= 400 ? DB::rollBack() : DB::commit();

            return $response;
        } catch (\Throwable $e) {
            if (DB::transactionLevel() > 0) {
                DB::rollBack();
            }
            throw $e;
        } finally {
            AuditLogger::flush();   // après commit/rollback : jamais pendant que la transaction principale tient le verrou de la chaîne
        }
    }
}
