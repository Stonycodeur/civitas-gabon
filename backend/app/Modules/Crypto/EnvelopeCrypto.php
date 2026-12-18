<?php

namespace App\Modules\Crypto;

/**
 * Chiffrement par enveloppe (cahier 7.3) : AES-256-GCM avec une clé de données par établissement.
 * Format : 0x01 | version de clé (4 octets) | IV (12) | étiquette GCM (16) | texte chiffré.
 * L'AAD lie le texte chiffré à son contexte (ici l'établissement) : un blob déplacé ailleurs ne se déchiffre pas.
 */
final class EnvelopeCrypto
{
    public static function newDek(): string
    {
        return random_bytes(32);
    }

    public static function encrypt(string $plaintext, string $aad, string $dek, int $keyVersion): string
    {
        $iv = random_bytes(12);                                   // IV unique à chaque chiffrement
        $ct = openssl_encrypt($plaintext, 'aes-256-gcm', $dek, OPENSSL_RAW_DATA, $iv, $tag, $aad, 16);
        if ($ct === false) {
            throw new \RuntimeException('Échec du chiffrement.');
        }

        return "\x01".pack('N', $keyVersion).$iv.$tag.$ct;
    }

    /** @param callable(int): string $dekForVersion renvoie la clé de données (déchiffrée) d'une version */
    public static function decrypt(string $blob, string $aad, callable $dekForVersion): string
    {
        if (strlen($blob) < 33 || $blob[0] !== "\x01") {
            throw new \RuntimeException('Données chiffrées invalides.');
        }
        $version = unpack('N', substr($blob, 1, 4))[1];
        $pt = openssl_decrypt(substr($blob, 33), 'aes-256-gcm', $dekForVersion($version), OPENSSL_RAW_DATA, substr($blob, 5, 12), substr($blob, 17, 16), $aad);
        if ($pt === false) {
            throw new \RuntimeException('Données altérées ou contexte incorrect.');
        }

        return $pt;
    }

    /** Index aveugle : égalité exacte sans déchiffrement (HMAC-SHA256), clé dérivée par HKDF et séparée par contexte. */
    public static function blindIndex(string $value, string $context, string $secret): string
    {
        $norm = trim(preg_replace('/\s+/u', ' ', mb_strtolower($value, 'UTF-8')));

        return hash_hmac('sha256', $norm, hash_hkdf('sha256', $secret, 32, 'blind-index:'.$context), true);
    }

    /** JSON canonique (clés triées) : même contenu => même empreinte. */
    public static function canonicalJson(array $data): string
    {
        $sort = function ($v) use (&$sort) {
            if (is_array($v)) {
                $a = array_is_list($v);
                $v = array_map($sort, $v);
                if (! $a) {
                    ksort($v);
                }
            }

            return $v;
        };

        return json_encode($sort($data), JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES | JSON_THROW_ON_ERROR);
    }
}
