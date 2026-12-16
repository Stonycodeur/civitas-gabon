<?php

namespace App\Modules\Payment;

/** Signature des retours du prestataire de paiement : HMAC-SHA256 sur « horodatage.corps », fenêtre de 5 minutes (anti-rejeu), comparaison en temps constant. */
final class WebhookSignature
{
    public static function sign(string $secret, string $timestamp, string $body): string
    {
        return hash_hmac('sha256', $timestamp.'.'.$body, $secret);
    }

    public static function verify(string $secret, string $timestamp, string $body, string $signature, ?int $now = null, int $tolerance = 300): bool
    {
        if ($secret === '' || $timestamp === '' || ! ctype_digit($timestamp) || $signature === '') {
            return false;
        }
        if (abs(($now ?? time()) - (int) $timestamp) > $tolerance) {
            return false;
        }

        return hash_equals(self::sign($secret, $timestamp, $body), $signature);
    }
}
