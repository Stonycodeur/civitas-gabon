<?php

namespace App\Modules\Portal;

/** Normalisation des numéros de téléphone (E.164). Le numéro n'est jamais stocké en clair : empreinte HMAC + chiffrement. */
final class Phone
{
    public static function normalize(string $raw, string $defaultCountryCode = '241'): ?string
    {
        $d = preg_replace('/\D+/', '', $raw) ?? '';
        if ($d === '') {
            return null;
        }
        if (str_starts_with($d, '00')) {
            $d = substr($d, 2);
        } elseif (str_starts_with($d, '0')) {
            $d = $defaultCountryCode.substr($d, 1);
        } elseif (! str_starts_with($d, $defaultCountryCode) && strlen($d) <= 9) {
            $d = $defaultCountryCode.$d;
        }

        return (strlen($d) >= 9 && strlen($d) <= 15 && $d[0] !== '0') ? '+'.$d : null;
    }

    /** Index aveugle du numéro (HMAC-SHA256, 32 octets) : limitation et recherche exacte sans stocker le numéro. */
    public static function hash(string $e164, string $secret): string
    {
        return hash_hmac('sha256', $e164, $secret, true);
    }
}
