<?php

namespace App\Modules\Core;

/** Clés de limitation de débit (logique pure, testée seule). Jamais d'adresse électronique ni de numéro en clair dans une clé (S-30) ; casse et espaces ignorés. */
final class RateLimitKeys
{
    public static function login(string $ip, string $email): string
    {
        return 'login|'.$ip.'|'.hash('sha256', strtolower(trim($email)));
    }

    public static function loginIp(string $ip): string
    {
        return 'login-ip|'.$ip;
    }

    public static function api(?string $userId, string $ip): string
    {
        return 'api|'.($userId ?? 'anon').'|'.$ip;
    }

    public static function apiIp(string $ip): string
    {
        return 'api-ip|'.$ip;
    }
}
