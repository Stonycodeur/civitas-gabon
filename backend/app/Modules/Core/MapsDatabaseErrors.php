<?php

namespace App\Modules\Core;

use Illuminate\Database\QueryException;

/** Traduit les erreurs des déclencheurs (codes CV00x, messages en français déjà adaptés au citoyen) en réponses HTTP. */
trait MapsDatabaseErrors
{
    private function guard(callable $f)
    {
        try {
            return $f();
        } catch (QueryException $e) {
            $state = (string) ($e->errorInfo[0] ?? '');
            $msg = preg_match('/ERROR:\s+(.+?)(\n|$)/', (string) ($e->errorInfo[2] ?? ''), $m) ? $m[1] : 'Opération impossible.';
            $map = ['CV001' => [422, 'ETAT_INVALIDE'], 'CV002' => [403, 'ACCES_REFUSE'], 'CV003' => [403, 'SEPARATION_DES_TACHES'],
                'CV004' => [422, 'INFORMATION_REQUISE'], 'CV005' => [409, 'DOSSIER_CLOS'], '23514' => [422, 'DONNEES_INVALIDES']];
            if (isset($map[$state])) {
                return response()->json(['code' => $map[$state][1], 'message' => $msg], $map[$state][0]);
            }
            if ($state === '42501' && ! str_contains($msg, 'permission denied')) {
                return response()->json(['code' => 'INTROUVABLE', 'message' => 'Élément introuvable.'], 404);
            }
            throw $e;   // erreur inattendue (y compris « permission denied » = bug) : jamais masquée
        }
    }

    private function notFound()
    {
        return response()->json(['code' => 'INTROUVABLE', 'message' => 'Élément introuvable.'], 404);
    }
}
