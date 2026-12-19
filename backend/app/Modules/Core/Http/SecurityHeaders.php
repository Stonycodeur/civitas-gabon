<?php

namespace App\Modules\Core\Http;

/** Jeux d'en-têtes de sécurité (logique pure, testée seule). API : aucune ressource, aucun cadre, jamais de cache. Portail : même origine uniquement ; géolocalisation et caméra autorisées POUR LUI SEUL (formulaire de signalement). */
final class SecurityHeaders
{
    private const COMMON = ['X-Frame-Options' => 'DENY', 'X-Content-Type-Options' => 'nosniff', 'Referrer-Policy' => 'no-referrer', 'Strict-Transport-Security' => 'max-age=31536000; includeSubDomains',
        'Cache-Control' => 'no-store, max-age=0', 'Pragma' => 'no-cache', 'Cross-Origin-Resource-Policy' => 'same-origin'];

    public static function api(): array
    {
        return self::COMMON + ['Content-Security-Policy' => "default-src 'none'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'", 'Permissions-Policy' => 'geolocation=(), camera=(), microphone=(), payment=()'];
    }

    public static function portal(): array
    {
        return self::COMMON + ['Content-Security-Policy' => "default-src 'self'; img-src 'self' data:; style-src 'self'; script-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'",
            'Permissions-Policy' => 'geolocation=(self), camera=(self), microphone=(), payment=()'];
    }
}
