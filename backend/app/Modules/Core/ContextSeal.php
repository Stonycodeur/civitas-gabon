<?php

namespace App\Modules\Core;

/**
 * Sceau du contexte de base de données : HMAC-SHA256 sur « chemin|utilisateur|portée ». La base le revérifie à chaque lecture du contexte (012_context_seal.sql) ;
 * sans signature valide, aucun établissement ni utilisateur n'est reconnu (échec fermé). Le secret ne quitte jamais l'application et la base.
 */
final class ContextSeal
{
    public static function sign(string $secretHex, string $path, ?string $userId, bool $nominative): string
    {
        if (strlen($secretHex) < 64 || strlen($secretHex) % 2 !== 0 || ! ctype_xdigit($secretHex)) {
            throw new \InvalidArgumentException('Secret de contexte invalide : hexadécimal, 32 octets au minimum.');
        }
        $u = $userId ?? '';
        if (str_contains($path, '|') || str_contains($u, '|')) {
            throw new \InvalidArgumentException('Caractère interdit dans le contexte.');
        }

        return hash_hmac('sha256', $path.'|'.$u.'|'.($nominative ? 'descendants' : ''), (string) hex2bin($secretHex));
    }
}
